#!/usr/bin/env bash
# Render the PNG set and the Windows ICO from tobii-hub.svg.
#
# Requires ImageMagick 7 (`magick`) on PATH. The SVG is the master; do not
# edit the rasters by hand.
set -euo pipefail

cd "$(dirname "$0")"

if ! command -v magick >/dev/null 2>&1; then
  echo "build.sh requires ImageMagick 7 (magick) on PATH" >&2
  exit 1
fi

for size in 16 24 32 48 64 128 256 512 1024; do
  magick -background none tobii-hub.svg -resize "${size}x${size}" "tobii-hub-${size}.png"
done

magick tobii-hub-16.png tobii-hub-24.png tobii-hub-32.png tobii-hub-48.png \
  tobii-hub-64.png tobii-hub-128.png tobii-hub-256.png tobii-hub.ico
