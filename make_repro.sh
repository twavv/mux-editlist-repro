#!/bin/bash
# Builds mux-editlist-repro.mp4 entirely from ffmpeg test sources (no real content).
#
# The file mimics what AVFoundation-based recorders (QuickTime screen recording,
# etc.) produce when video capture starts before audio: the video track contains
# 2 extra seconds of media at the start, trimmed off via an MP4 edit list (elst
# with media_time > 0). Compliant players (QuickTime, Chrome, Safari, VLC,
# ffmpeg) honor the edit list and play A/V in sync. A pipeline that ignores the
# edit list plays the extra 2s of video and desyncs A/V by a constant 2s.
#
# The content is an A/V sync test pattern: a beep + flash every 3 seconds.
# In-sync playback shows flash and beep together; if the edit list is ignored,
# every flash is 2 seconds late relative to its beep.
set -euo pipefail

# 32s of in-sync beep+flash test pattern, H.264 Baseline + AAC (matches the
# characteristics of the real-world files that trigger the bug)
ffmpeg -y -f lavfi \
  -i "avsynctest=duration=32:size=640x360:framerate=25:samplerate=48000:period=3[out1][out0]" \
  -map 0:v -map 0:a \
  -c:v libx264 -profile:v baseline -pix_fmt yuv420p -g 50 \
  -c:a aac -b:a 96k base32.mp4

# Full 32s video track + audio track starting 2s into the content (30s).
# Played flat, this file is OUT of sync by 2s.
ffmpeg -y -i base32.mp4 -ss 2 -i base32.mp4 -map 0:v -map 1:a \
  -c:v copy -c:a aac repro_unpatched.mp4

# Add the edit list: trim the first 2s of video media so compliant playback
# is back IN sync. This is the file to upload to Mux.
python3 patch_elst.py repro_unpatched.mp4 mux-editlist-repro.mp4 2

# Demonstrate both behaviors locally with ffmpeg:
#   honored:  ffplay mux-editlist-repro.mp4                      -> in sync
#   ignored:  ffplay -ignore_editlist 1 mux-editlist-repro.mp4   -> flash 2s late
