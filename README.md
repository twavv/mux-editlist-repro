# Mux ingest ignores MP4 video edit lists, causing constant A/V desync

Minimal reproduction for a Mux Video ingest bug: when an uploaded MP4 has a
video track with an edit list (`elst` with `media_time > 0`), Mux ignores it.
The video frames the edit list trims from the start of the track are included
in the output asset, so the entire asset plays with a constant A/V desync
(audio ahead of video) equal to the trimmed duration. The same offset appears
in HLS playback and in the master-access MP4.

Files like this are produced by common macOS recording tools (QuickTime and
other AVFoundation-based screen recorders): when video capture starts before
audio, the tool aligns the tracks with a video edit list instead of physically
trimming frames. These files play correctly in QuickTime, Chrome, Safari, VLC,
and ffmpeg — only the Mux-processed output is desynced.

## The repro file

[`mux-editlist-repro.mp4`](mux-editlist-repro.mp4) is fully synthetic — built
from ffmpeg's `avsynctest` test source (a beep + flash every 3 seconds), so
there is no real-world content in it. Characteristics:

- H.264 Baseline + AAC-LC, 640×360, 25fps constant frame rate ("standard
  input" by Mux's definition)
- Video track: 32s of media with `elst media_time = 25600` (2.0s at timescale
  12800) — the first 2 seconds of video media must be trimmed on playback
- Audio track: 30s, only the usual AAC priming trim

Played correctly, beep and flash are simultaneous and the duration is 30s.

## Steps to reproduce

1. Play `mux-editlist-repro.mp4` locally (QuickTime, Chrome, `ffplay`): beep
   and flash are in sync; duration reads 30s.
2. Upload it as a Mux asset. (We used a direct upload with
   `video_quality: basic`, `master_access: temporary`, signed playback.)
3. Play the resulting asset.

**Expected:** ingest honors the video edit list — a 30s asset, A/V in sync.

**Actual:** a 32s asset in which every flash is 2 seconds late relative to
its beep.

You can simulate the failure locally without uploading anything:

```sh
ffplay mux-editlist-repro.mp4                     # edit list honored: in sync
ffplay -ignore_editlist 1 mux-editlist-repro.mp4  # what Mux does: flash 2s late
```

## Regenerating the repro

```sh
./make_repro.sh
```

Requires ffmpeg and Python 3 (stdlib only). The script generates the in-sync
test pattern, offsets the audio track by 2s, and uses
[`patch_elst.py`](patch_elst.py) to write the video edit list that puts
compliant playback back in sync — mimicking exactly what AVFoundation-based
recorders produce.

## Real-world case

An instructor screen recording uploaded to our platform came out of Mux with
a constant ~1.8s desync:

- Input: QuickTime-authored MP4 (`Core Media` handler), video
  `elst media_time = 55287` at timescale 30000 (a 1.843s trim), 97,322 frames
  at exactly 25fps. Plays in sync in every player we tried.
- Mux output (master-access MP4): the **same 97,322 frames** with the edit
  list dropped (`media_time = 0`) — video stream 3892.84s vs audio 3891.01s.
  Audio leads video by ~1.84s throughout.

The identical frame count between input and output indicates the video track
was passed through while its edit list was discarded.

<!-- Affected Mux asset ID (from our account): FILL IN BEFORE FILING -->
