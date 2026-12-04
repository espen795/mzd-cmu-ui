#!/bin/sh
# make-ivf-stub.sh <out.ivf> [size] - write a synthetic IVF/VP8 stub with a valid
# 32-byte header (DKIF, VP80, 800x480, 24 fps like the factory files) padded to <size>
# bytes. Used by the bb119 test harness so no factory video files are needed.
# Usage: sh guard/tools/make-ivf-stub.sh out.ivf 1240681
set -u
OUT=${1:?usage: make-ivf-stub.sh <out.ivf> [size]}
SIZE=${2:-1240681}
{
  # bytes 0-3 "DKIF", 4-5 version 0, 6-7 header len 32
  printf 'DKIF\000\000\040\000'
  # bytes 8-11 "VP80", 12-13 codec fourcc, 14-15 width LE 800 = 0x0320, 16-17 height LE 480 = 0x01e0
  printf 'VP80\040\003\340\001'
  # bytes 18-21 framerate 24, 22-25 timescale 90000, 26-29 nframes, 30-31 unused
  printf '\030\000\000\000\000\136\002\000\170\000\000\000\000\000\200'
  # pad to SIZE
  n=$((SIZE - 32))
  [ "$n" -gt 0 ] && dd if=/dev/zero bs=1 count=$n 2>/dev/null
} > "$OUT"
exit 0
