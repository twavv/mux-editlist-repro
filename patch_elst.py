"""
Patch an MP4 so its video track has an edit list (elst) that trims the first
TRIM_SECONDS of video media, mirroring what AVFoundation-based recorders
(QuickTime screen recording etc.) produce when video capture starts before
audio. Compliant players trim the video; pipelines that ignore edit lists
play the extra video frames and desync A/V.

Usage: python3 patch_elst.py in.mp4 out.mp4 trim_seconds
"""

import struct
import sys


def boxes(data, start, end):
    off = start
    while off < end:
        size, typ = struct.unpack(">I4s", data[off : off + 8])
        assert size >= 8, f"unsupported box size {size} at {off}"
        yield off, size, typ
        off += size


def find_box(data, start, end, name):
    for off, size, typ in boxes(data, start, end):
        if typ == name:
            return off, size
    raise KeyError(f"{name} not found in [{start}, {end})")


def main(src, dst, trim_seconds):
    data = bytearray(open(src, "rb").read())

    moov_off, moov_size = find_box(data, 0, len(data), b"moov")
    moov_end = moov_off + moov_size

    # Movie timescale + duration from mvhd (version 0 assumed; ffmpeg writes v0)
    mvhd_off, _ = find_box(data, moov_off + 8, moov_end, b"mvhd")
    assert data[mvhd_off + 8] == 0, "mvhd version 1 not supported"
    movie_timescale = struct.unpack_from(">I", data, mvhd_off + 20)[0]

    for trak_off, trak_size, typ in boxes(data, moov_off + 8, moov_end):
        if typ != b"trak":
            continue
        trak_end = trak_off + trak_size
        mdia_off, mdia_size = find_box(data, trak_off + 8, trak_end, b"mdia")
        mdia_end = mdia_off + mdia_size

        hdlr_off, _ = find_box(data, mdia_off + 8, mdia_end, b"hdlr")
        handler = bytes(data[hdlr_off + 16 : hdlr_off + 20])
        if handler != b"vide":
            continue

        mdhd_off, _ = find_box(data, mdia_off + 8, mdia_end, b"mdhd")
        assert data[mdhd_off + 8] == 0, "mdhd version 1 not supported"
        media_timescale, media_duration = struct.unpack_from(
            ">II", data, mdhd_off + 20
        )

        edts_off, edts_size = find_box(data, trak_off + 8, trak_end, b"edts")
        elst_off, _ = find_box(data, edts_off + 8, edts_off + edts_size, b"elst")
        assert data[elst_off + 8] == 0, "elst version 1 not supported"
        entry_count = struct.unpack_from(">I", data, elst_off + 12)[0]
        assert entry_count == 1, f"expected 1 elst entry, got {entry_count}"

        old_duration, old_media_time = struct.unpack_from(">Ii", data, elst_off + 16)
        media_time = round(trim_seconds * media_timescale)
        presented_media = media_duration - media_time
        # ffmpeg writes elst segment_duration in media timescale (spec says
        # movie timescale); follow whichever convention the file already uses.
        if abs(old_duration - media_duration) <= media_timescale:
            new_duration = presented_media
        else:
            new_duration = int(presented_media * movie_timescale / media_timescale)
        struct.pack_into(">Ii", data, elst_off + 16, new_duration, media_time)

        # tkhd duration is in movie timescale (v0 assumed)
        tkhd_off, _ = find_box(data, trak_off + 8, trak_end, b"tkhd")
        assert data[tkhd_off + 8] == 0, "tkhd version 1 not supported"
        tkhd_duration = int(presented_media * movie_timescale / media_timescale)
        struct.pack_into(">I", data, tkhd_off + 28, tkhd_duration)

        print(
            f"patched video trak: media_timescale={media_timescale} "
            f"media_time={media_time} ({trim_seconds}s) "
            f"elst_duration {old_duration} -> {new_duration} "
            f"tkhd_duration -> {tkhd_duration}"
        )
        break
    else:
        raise SystemExit("no video trak found")

    open(dst, "wb").write(data)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], float(sys.argv[3]))
