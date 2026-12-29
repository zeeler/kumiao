#!/bin/bash
set -eu
name=$(plutil -extract CFBundleIconFile raw "$1/Contents/Info.plist")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
iconutil -c iconset "$1/Contents/Resources/$name" -o "$tmp/check.iconset"
for points in 16 32 128 256 512; do
 for scale in 1 2; do
  suffix=""
  if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
  file="$tmp/check.iconset/icon_${points}x${points}${suffix}.png"
  size=$((points*scale))
  sips -g pixelWidth -g pixelHeight "$file" | grep -q "pixelWidth: $size$"
  sips -g pixelHeight "$file" | grep -q "pixelHeight: $size$"
 done
done
cmp "$1/Contents/Resources/DockLeaf.png" build/Kumio.iconset/icon_512x512.png
echo "Icon verified: 10 representations"
