#!/usr/bin/env python3
"""Regenerate the packed decoder using the pinned macOS arm64 Audio8 runtime.

Use the bundled Python and pass the pinned model directory. Only the graph is
packaged. Its weights reference bytes in the original model download.
"""

import argparse
import gzip
import hashlib
from pathlib import Path
import tempfile

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
import onnxruntime as ort


def external_tensor(tensor, folder):
    if tensor.data_location != TensorProto.EXTERNAL:
        return numpy_helper.to_array(tensor)
    spec = {entry.key: entry.value for entry in tensor.external_data}
    dtype = helper.tensor_dtype_to_np_dtype(tensor.data_type)
    return np.memmap(folder / spec["location"], mode="r", dtype=dtype,
                     offset=int(spec["offset"]), shape=tuple(tensor.dims))


def pack(source, compiled, destination):
    original = {tensor.name: tensor for tensor in onnx.load(source, load_external_data=False).graph.initializer}
    model = onnx.load(compiled, load_external_data=False)
    casts = []
    for tensor in model.graph.initializer:
        if tensor.data_location != TensorProto.EXTERNAL:
            continue
        name, dtype = tensor.name, tensor.data_type
        reference = original[name.removeprefix("FusedBack_")]
        raw = external_tensor(reference, source.parent)
        converted = raw.astype(helper.tensor_dtype_to_np_dtype(dtype), copy=False)
        optimized = external_tensor(tensor, compiled.parent)
        if converted.shape != optimized.shape or not np.array_equal(
            converted.view(np.uint8), optimized.view(np.uint8)
        ):
            raise ValueError(f"{name} cannot be reconstructed from the original weights")
        tensor.CopyFrom(reference)
        tensor.name = name
        if reference.data_type != dtype:
            tensor.name = f"{name}_original"
            casts.append(helper.make_node("Cast", [tensor.name], [name], to=dtype))

    nodes = list(model.graph.node)
    del model.graph.node[:]
    model.graph.node.extend(casts + nodes)
    with source.open("rb") as file:
        source_sha256 = hashlib.file_digest(file, "sha256").hexdigest()
    helper.set_model_props(model, {"source_sha256": source_sha256, "onnxruntime": ort.__version__})
    destination.write_bytes(gzip.compress(model.SerializeToString(deterministic=True), mtime=0))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--resources", type=Path, required=True,
                        help="Directory holding the app's Audio8 runtime")
    args = parser.parse_args()
    import sys
    sys.path.insert(0, str(args.resources))
    from accelerated_decoder import DOMAIN, _replace_convolutions

    source = args.model / "codec_decoder_fp16.onnx"
    with tempfile.TemporaryDirectory() as directory:
        compiled = Path(directory) / "decoder.onnx"
        options = ort.SessionOptions()
        options.intra_op_num_threads = 1
        options.inter_op_num_threads = 1
        options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        options.log_severity_level = 3
        options.add_session_config_entry("session.intra_op.allow_spinning", "0")
        options.optimized_model_filepath = str(compiled)
        options.add_session_config_entry("session.optimized_model_external_initializers_file_name", "decoder.weights")
        options.add_session_config_entry("session.optimized_model_external_initializers_min_size_in_bytes", "1024")
        ort.InferenceSession(str(source), sess_options=options, providers=["CPUExecutionProvider"])
        model = onnx.load(compiled, load_external_data=False)
        if not _replace_convolutions(model.graph, onnx):
            raise ValueError("The decoder did not contain eligible convolutions")
        model.opset_import.append(helper.make_opsetid(DOMAIN, 1))
        onnx.save(model, compiled)
        pack(source, compiled, args.destination)


if __name__ == "__main__":
    main()
