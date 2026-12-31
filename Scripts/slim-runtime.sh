#!/bin/bash
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"
resources="$(cd "$1" && pwd)"
python="$resources/Audio8/python/bin/python3"
"$python" -IB "$scripts/slim-runtime.py" "$resources"
"$python" -IB -c 'import numpy, onnx, onnxruntime, maomi_weights; from tokenizers import Tokenizer; from PIL import Image; assert "CPUExecutionProvider" in onnxruntime.get_available_providers()'
