#!/bin/bash
set -euo pipefail

destination="$1"
mkdir -p "$destination"
work="$(mktemp -d "${TMPDIR:-/tmp}/maomijian-spleeter.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
base="https://huggingface.co/csukuangfj/sherpa-onnx-spleeter-2stems-fp16/resolve/93ba771"

fetch() {
  local name="$1" url="$2"
  if [[ -n "${MAOMIJIAN_VOCAL_MODEL_DIR:-}" && -f "$MAOMIJIAN_VOCAL_MODEL_DIR/$name" ]]; then
    cp "$MAOMIJIAN_VOCAL_MODEL_DIR/$name" "$work/$name"
  else
    curl --connect-timeout 15 --max-time 180 --retry 3 -fLsS "$url" -o "$work/$name"
  fi
}

fetch vocals.fp16.onnx "$base/vocals.fp16.onnx"
fetch accompaniment.fp16.onnx "$base/accompaniment.fp16.onnx"
(
  cd "$work"
  printf '%s\n' \
    '24cef84aedcd1fe87c0b743ef3370ad34dc1fabf6c9014d6128a75a538c7b668  vocals.fp16.onnx' \
    'd14cea55793cc531a5875f5f4da08207d1c5ab9292e8e0099a104eecb014fcc0  accompaniment.fp16.onnx' \
    | shasum -a 256 -c -
)
fetch LICENSE https://raw.githubusercontent.com/deezer/spleeter/master/LICENSE
cp "$work/vocals.fp16.onnx" "$work/accompaniment.fp16.onnx" "$destination/"
cp "$work/LICENSE" "$destination/LICENSE.spleeter"
