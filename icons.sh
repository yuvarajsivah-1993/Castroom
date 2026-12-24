#!/bin/bash
set -eu
dir=build/Castroom.iconset
mkdir -p "$dir"
for n in 16 32 128 256 512; do
  for scale in 1 2; do
    tag=""
    if [[ $scale == 2 ]]; then tag=@2x; fi
    sips -z $((n*scale)) $((n*scale)) assets/Castroom.png --out "$dir/icon_${n}x${n}${tag}.png" >/dev/null
  done
done
iconutil -c icns "$dir" -o build/Castroom.icns
cp "$dir/icon_256x256.png" tv/res/drawable/castroom.png
