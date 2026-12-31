#!/bin/bash
set -euo pipefail

app="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
output="$2"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$(xcrun lipo -archs "$app/Contents/MacOS/MaoMiJian")" == arm64 ]]
codesign --verify --deep --strict "$app"

work="$(mktemp -d "$output/.maomijian-package.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
bundle="$work/$(basename "$app")"
ditto "$app" "$bundle"
resources="$bundle/Contents/Resources"
python="$resources/Audio8/python"
stdlib="$python/lib/python3.12"

# Only these model weights move to first use. Keep the inference scripts,
# ONNX runtime and third-party notices sealed inside the compact app.
for model in "$resources/RealPLKSR/model_x4.onnx" \
  "$resources/VocalSeparation/vocals.fp16.onnx" \
  "$resources/VocalSeparation/accompaniment.fp16.onnx"; do
  rm -f "$model" "$model.zip"
done

# The app's Python workers run without a Python GUI or development tools.
rm -rf "$python/include" "$python/lib/pkgconfig" \
  "$python/lib"/tcl9* "$python/lib"/tk9* "$python/lib"/itcl* "$python/lib"/thread3* \
  "$python/lib"/libtcl*.dylib "$python/bin"/idle* "$python/bin"/*-config \
  "$stdlib"/idlelib "$stdlib"/tkinter "$stdlib"/turtledemo "$stdlib"/turtle.py \
  "$stdlib"/pydoc_data "$stdlib"/lib2to3 "$stdlib"/lib-dynload/_tkinter*.so

# Make the exact corresponding media-helper source available alongside the ZIP.
source="$work/FFmpeg-source"
mkdir -p "$source"
ditto "$resources/AudioExport" "$source"
rm "$resources/AudioExport"/*.tar.xz
ditto -c -k --keepParent "$source" "$work/source.zip"

"$python/bin/python3" -IB -c 'import numpy, onnx, onnxruntime; from tokenizers import Tokenizer; from PIL import Image; assert "CPUExecutionProvider" in onnxruntime.get_available_providers()'
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
ditto -c -k --sequesterRsrc --keepParent "$bundle" "$work/compact.zip"
ditto -x -k "$work/compact.zip" "$work/unpacked"
codesign --verify --deep --strict "$work/unpacked/$(basename "$app")"
mv "$work/source.zip" "$output/MaoMiJian-$version-FFmpeg-source.zip"
mv "$work/compact.zip" "$output/MaoMiJian-$version-macos-arm64-compact.zip"
