"""Load a transformed Audio8 graph against the original model weight file."""

import hashlib


def load_external_graph(graph, source, options, providers):
    import numpy as np
    import onnx
    import onnxruntime as ort

    # ORT copies external initializers when it builds the session.
    weights_name = source.name + ".data"
    weights = np.memmap(source.with_name(weights_name), dtype=np.uint8, mode="r")
    values = {}
    for tensor in graph.graph.initializer:
        if tensor.data_location != onnx.TensorProto.EXTERNAL:
            continue
        spec = {entry.key: entry.value for entry in tensor.external_data}
        if spec["location"] != weights_name:
            raise ValueError(f"Unexpected Audio8 weights for {tensor.name}")
        array = np.ndarray(tuple(tensor.dims), dtype=onnx.helper.tensor_dtype_to_np_dtype(tensor.data_type),
                           buffer=weights, offset=int(spec["offset"]))
        values[tensor.name] = ort.OrtValue.ortvalue_from_numpy(array)
    options.add_external_initializers(list(values), list(values.values()))
    return ort.InferenceSession(graph.SerializeToString(), sess_options=options, providers=providers)


def compact_attention_session(source, options, providers):
    import onnx

    data = source.read_bytes()
    # This export slices each updated key/value tensor at the current position
    # before attention. Changing its storage capacity does not change attention.
    pinned_hash = "5aa5263d5c7e94cc58c81c969710045d313b4de87deae847f5388c126722bd3a"
    if hashlib.sha256(data).hexdigest() != pinned_hash:
        return None
    graph = onnx.load_model_from_string(data)
    for value in graph.graph.input:
        if value.name in ("cache_keys", "cache_values"):
            value.type.tensor_type.shape.dim[3].dim_param = "attention_capacity"
    # Shape hints in this export were inferred from the original fixed inputs.
    del graph.graph.value_info[:]
    return load_external_graph(graph, source, options, providers)
