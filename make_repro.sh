#!/bin/bash
# Builds the repro and control files entirely from ffmpeg test sources
# (no real content).
#
# Both files mimic what AVFoundation-based recorders (QuickTime screen
# recording, etc.) produce when video capture starts before audio: the video
# track contains extra leading media, trimmed off via an MP4 edit list (elst
# with media_time > 0). Compliant players (QuickTime, Chrome, Safari, VLC,
# ffmpeg) honor the edit list and play A/V in sync.
#
# The two files differ only in where the trim point falls relative to video
# keyframes — which is what determines whether Mux honors the edit list:
#
#   control-keyframe-aligned.mp4  trim at 2.0s, keyframes every 2.0s
#                                 -> trim is ON a sync sample -> Mux honors it
#   mux-editlist-repro.mp4        trim at 1.8429s, keyframes every 2.4s
#                                 -> trim is mid-GOP -> Mux IGNORES it
#
# The content is an A/V sync test pattern: a beep + flash every 3 seconds.
# In-sync playback shows flash and beep together; when the edit list is
# ignored, every flash is ~1.8s late relative to its beep.
set -euo pipefail

# Control: keyframe-aligned trim (Mux handles this correctly).
ffmpeg -y -f lavfi \
  -i "avsynctest=duration=32:size=640x360:framerate=25:samplerate=48000:period=3[out1][out0]" \
  -map 0:v -map 0:a \
  -c:v libx264 -profile:v baseline -pix_fmt yuv420p -g 50 \
  -c:a aac -b:a 96k base-control.mp4
ffmpeg -y -i base-control.mp4 -ss 2 -i base-control.mp4 -map 0:v -map 1:a \
  -c:v copy -c:a aac unpatched-control.mp4
python3 patch_elst.py unpatched-control.mp4 control-keyframe-aligned.mp4 2

# Repro: mid-GOP trim (Mux drops the edit list). Parameters mirror a real
# QuickTime screen recording that triggered the bug: video timescale 30000,
# elst media_time 55287 (1.8429s), keyframe interval > trim offset.
ffmpeg -y -f lavfi \
  -i "avsynctest=duration=32:size=640x360:framerate=25:samplerate=48000:period=3[out1][out0]" \
  -map 0:v -map 0:a \
  -c:v libx264 -profile:v baseline -pix_fmt yuv420p -g 60 -video_track_timescale 30000 \
  -c:a aac -b:a 96k base-repro.mp4
ffmpeg -y -i base-repro.mp4 -ss 1.8429 -i base-repro.mp4 -map 0:v -map 1:a \
  -c:v copy -c:a aac unpatched-repro.mp4
python3 patch_elst.py unpatched-repro.mp4 mux-editlist-repro.mp4 1.8429

rm -f base-control.mp4 unpatched-control.mp4 base-repro.mp4 unpatched-repro.mp4

# Demonstrate both behaviors locally with ffmpeg:
#   honored:  ffplay mux-editlist-repro.mp4                      -> in sync
#   ignored:  ffplay -ignore_editlist 1 mux-editlist-repro.mp4   -> flash ~1.8s late
