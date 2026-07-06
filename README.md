# Mux ingest ignores MP4 video edit lists that don't start on a sync sample

Minimal, confirmed reproduction for a Mux Video ingest bug: when an uploaded
MP4 has a video track with an edit list (`elst` with `media_time > 0`) whose
trim point does **not** land exactly on a video sync sample (keyframe), Mux
silently drops the edit list. The video frames the edit list trims from the
start of the track are included in the output asset, so the entire asset
plays with a constant A/V desync (audio ahead of video) equal to the trimmed
duration. The same offset appears in HLS playback and in the master-access
MP4. Edit lists that start exactly on a keyframe are honored correctly.

Files like this are produced by common macOS recording tools (QuickTime and
other AVFoundation-based screen recorders): when video capture starts before
audio, the tool aligns the tracks with a video edit list instead of
physically trimming frames — and the trim point virtually never lands on a
keyframe. These files play correctly in QuickTime, Chrome, Safari, VLC, and
ffmpeg; only the Mux-processed output is desynced.

## Confirmed results

We uploaded three synthetic test files (direct upload, `video_quality:
basic`, `master_access: temporary`, signed playback, non-test assets). All
three are 30s of in-sync content once the edit list is applied; the only
variable is where the video trim point falls:

| Upload | Trim point | Mux asset | Result |
| --- | --- | --- | --- |
| trim ON keyframe (2.0s, keyframes every 2.0s) | sync sample | `D02YBjc3iHecPaTd01tsw8iX02PCiCZ8yL0200BiYcenc3Ok` | ✅ honored — 30.02s asset, A/V offset ≤0.02s |
| trim mid-GOP, frame-aligned (2.0s, keyframes every 2.4s) | not a sync sample | `k02PUHp8Y9gZFO01K9ocrid7eaVh1RHZLJbIDF102Nw9Z8` | ❌ ignored — 32.00s asset, video 1.98s late vs audio |
| trim mid-GOP, unaligned (1.8429s, keyframes every 2.4s) | not a sync sample | `P01HVSbKwKAXFr9F5VPgBjBiXSDGbvigEUdDwwH4EnS4` | ❌ ignored — 32.04s asset, video 1.82s late vs audio |

In the failing cases the master-access MP4 shows a video stream ~1.8–2.0s
longer than the audio stream and the edit list replaced with `media_time: 0`;
measured flash-vs-beep offsets in the decoded output match the trimmed
duration exactly. The mid-GOP trim is what triggers the bug — frame alignment
doesn't matter. Mux neither decodes from the preceding keyframe to honor the
edit precisely nor rounds to the nearest keyframe; it discards the edit
entirely.

## The repro files

Both files are fully synthetic — built from ffmpeg's `avsynctest` test source
(a beep + flash every 3 seconds), so there is no real-world content in them.
Both are H.264 Baseline + AAC-LC, 640×360, 25fps constant frame rate
("standard input" by Mux's definition), and play in sync (30s duration) in
every compliant player.

- [`mux-editlist-repro.mp4`](mux-editlist-repro.mp4) — **triggers the bug.**
  Video track: 32s of media, `elst media_time = 55287` at timescale 30000
  (a 1.8429s trim), keyframes every 2.4s → the trim point is mid-GOP. The
  edit-list parameters mirror a real QuickTime screen recording.
- [`control-keyframe-aligned.mp4`](control-keyframe-aligned.mp4) — **handled
  correctly.** Identical construction, but the trim (2.0s, `media_time =
  25600` at timescale 12800) lands exactly on a keyframe.

## Steps to reproduce

1. Play `mux-editlist-repro.mp4` locally (QuickTime, Chrome, `ffplay`): beep
   and flash are in sync; duration reads 30s.
2. Upload it as a Mux asset.
3. Play the resulting asset.

**Expected:** ingest honors the video edit list — a 30s asset, A/V in sync.

**Actual:** a 32s asset in which every flash is ~1.8 seconds late relative
to its beep. Uploading `control-keyframe-aligned.mp4` the same way produces
a correct 30s asset, isolating the trigger to the mid-GOP trim point.

You can simulate the failure locally without uploading anything:

```sh
ffplay mux-editlist-repro.mp4                     # edit list honored: in sync
ffplay -ignore_editlist 1 mux-editlist-repro.mp4  # what Mux does: flash ~1.8s late
```

## Regenerating the repro

```sh
./make_repro.sh
```

Requires ffmpeg and Python 3 (stdlib only). The script generates the in-sync
test pattern, offsets the audio track, and uses
[`patch_elst.py`](patch_elst.py) to write the video edit list that puts
compliant playback back in sync — mimicking exactly what AVFoundation-based
recorders produce.

## Real-world case

An instructor screen recording uploaded to our platform came out of Mux with
a constant ~1.8s desync:

- Input: QuickTime-authored MP4 (`Core Media` handler), video
  `elst media_time = 55287` at timescale 30000 (a 1.843s trim), 97,322 frames
  at exactly 25fps, keyframes every 2.4s — trim point mid-GOP. Plays in sync
  in every player we tried.
- Mux output (master-access MP4): the **same 97,322 frames** with the edit
  list dropped (`media_time = 0`) — video stream 3892.84s vs audio 3891.01s.
  Audio leads video by ~1.84s throughout.

The identical frame count between input and output indicates the video track
was passed through while its edit list was discarded.
