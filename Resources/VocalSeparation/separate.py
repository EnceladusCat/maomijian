"""Render aligned vocal and accompaniment stems using Spleeter ONNX masks."""

import argparse
import os
import struct
from pathlib import Path

import numpy as np
import onnxruntime as ort


RATE = 44100
CHANNELS = 2
WINDOW = 4096
HOP = 1024
MODEL_FRAMES = 512
MODEL_BINS = 1024
CONTEXT = 16
CORE = (MODEL_FRAMES - 2 * CONTEXT) * HOP
OVERLAP = 2048
INPUT_SAMPLES = (MODEL_FRAMES - 1) * HOP + WINDOW
BYTES_PER_SAMPLE = CHANNELS * 4
HANN = np.hanning(WINDOW + 1)[:-1].astype(np.float32)
HANN_SQUARED = HANN * HANN
WEIGHTS = np.zeros(INPUT_SAMPLES, dtype=np.float32)
for i in range(MODEL_FRAMES):
    WEIGHTS[i * HOP:i * HOP + WINDOW] += HANN_SQUARED


def model_session(path):
    options = ort.SessionOptions()
    options.intra_op_num_threads = min(4, os.cpu_count() or 1)
    options.inter_op_num_threads = 1
    options.log_severity_level = 3
    from maomi_weights import model_file
    with model_file(path) as source_path:
        return ort.InferenceSession(source_path, sess_options=options, providers=["CPUExecutionProvider"])


def caf_header(samples):
    # Linear PCM, float32, little-endian stereo, one frame per packet.
    return (
        struct.pack(">4sHH4sq", b"caff", 1, 0, b"desc", 32)
        + struct.pack(">d4sIIIII", RATE, b"lpcm", 3, BYTES_PER_SAMPLE, 1, CHANNELS, 32)
        + struct.pack(">4sqI", b"data", samples * BYTES_PER_SAMPLE + 4, 0)
    )


def input_pcm(source):
    if source.read(8) != b"caff\x00\x01\x00\x00":
        raise ValueError("Expected a CAF input")
    description = None
    while header := source.read(12):
        kind, size = struct.unpack(">4sq", header)
        if size < 0:
            raise ValueError("Expected a fixed-length CAF chunk")
        if kind == b"desc" and size == 32:
            description = struct.unpack(">d4sIIIII", source.read(size))
        elif kind == b"data" and size > 4:
            if description != (RATE, b"lpcm", 2, 4, 1, CHANNELS, 16) or (size - 4) % 4:
                raise ValueError("Expected stereo 16-bit PCM at 44.1 kHz")
            return source.tell() + 4, (size - 4) // 4
        else:
            source.seek(size, os.SEEK_CUR)
    raise ValueError("CAF audio data not found")


def read_block(source, data_offset, total, origin):
    start = max(0, origin)
    end = min(total, origin + INPUT_SAMPLES)
    count = end - start
    source.seek(data_offset + start * 4)
    data = source.read(count * 4)
    if len(data) != count * 4:
        raise ValueError("Input PCM is incomplete")
    block = np.zeros((INPUT_SAMPLES, CHANNELS), dtype=np.float32)
    block[start - origin:end - origin] = np.frombuffer(data, "<i2").reshape(count, CHANNELS) / np.float32(32768)
    return block


def vocals_for_block(block, vocals, accompaniment):
    frames = np.lib.stride_tricks.sliding_window_view(block.T, WINDOW, axis=-1)
    spectrum = np.fft.rfft(frames[:, ::HOP] * HANN, axis=-1)
    batch = np.ascontiguousarray(np.abs(spectrum[:, :, :MODEL_BINS])[:, None, :, :])
    voice = vocals.run(None, {"x": batch})[0][:, 0] ** 2
    rest = accompaniment.run(None, {"x": batch})[0][:, 0] ** 2
    mask = voice / np.maximum(voice + rest, 1e-10)
    spectrum[:, :, :MODEL_BINS] *= mask
    spectrum[:, :, MODEL_BINS:] = 0
    inverse = np.fft.irfft(spectrum, n=WINDOW, axis=-1) * HANN
    output = np.zeros((CHANNELS, INPUT_SAMPLES), dtype=np.float32)
    for i in range(MODEL_FRAMES):
        output[:, i * HOP:i * HOP + WINDOW] += inverse[:, i]
    np.divide(output, WEIGHTS, out=output, where=WEIGHTS > 1e-6)
    if not np.isfinite(output).all():
        raise ValueError("Model returned non-finite audio")
    return output.T


def separate(input_path, voice_path, accompaniment_path, weights, progress):
    vocals = model_session(weights / "vocals.fp16.onnx")
    accompaniment = model_session(weights / "accompaniment.fp16.onnx")
    previous_tail = None
    owner = os.getppid()
    with input_path.open("rb") as source, voice_path.open("wb") as voice_file, \
            accompaniment_path.open("wb") as music_file:
        data_offset, samples = input_pcm(source)
        header = caf_header(samples)
        voice_file.write(header)
        music_file.write(header)
        for offset in range(0, samples, CORE):
            if os.getppid() != owner:
                raise InterruptedError("Editor closed")
            block = read_block(source, data_offset, samples, offset - CONTEXT * HOP)
            count = min(CORE, samples - offset)
            extra = min(OVERLAP, samples - offset - count)
            begin = CONTEXT * HOP
            voice = vocals_for_block(block, vocals, accompaniment)[begin:begin + count + extra]
            if previous_tail is not None:
                overlap = min(count, len(previous_tail))
                blend = np.linspace(0, 1, overlap, dtype=np.float32)[:, None]
                voice[:overlap] = previous_tail[:overlap] * (1 - blend) + voice[:overlap] * blend
            previous_tail = voice[count:].copy() if extra else None
            music = block[begin:begin + count] - voice[:count]
            voice_file.write(voice[:count].astype("<f4", copy=False).tobytes())
            music_file.write(music.astype("<f4", copy=False).tobytes())
            progress.write_text(f"{offset + count}/{samples}", encoding="ascii")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("input", type=Path)
    parser.add_argument("vocals", type=Path)
    parser.add_argument("accompaniment", type=Path)
    parser.add_argument("weights", type=Path)
    parser.add_argument("progress", type=Path)
    args = parser.parse_args()
    separate(args.input, args.vocals, args.accompaniment, args.weights, args.progress)


if __name__ == "__main__":
    main()
