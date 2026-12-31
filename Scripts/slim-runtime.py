"""Run on a disposable app staging directory with its own bundled python -IB."""
import hashlib
import io
from pathlib import Path
import shutil
import sys
import zipfile

import onnx

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
from maomi_weights import restore


def pack_model(path):
    # Keep protobuf bytes verbatim, transposing only known FP16/FP32 payloads.
    data = path.read_bytes()
    spans = []
    for t in onnx.load_model_from_string(data).graph.initializer:
        width = {onnx.TensorProto.FLOAT: 4, onnx.TensorProto.FLOAT16: 2}.get(t.data_type)
        if width and len(t.raw_data) >= 4096:
            offset = data.find(t.raw_data)
            if offset >= 0:
                spans.append((offset, len(t.raw_data), width))
    archive = Path(str(path) + ".zip")
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        def write(lo, hi, width):
            for start in range(lo, hi, 1024 * 1024):
                block = data[start:min(hi, start + 1024 * 1024)]
                z.writestr(f"{start}-{width}", b"".join(block[i::width] for i in range(width)))
        pos = 0
        for offset, length, width in sorted(spans):
            if offset >= pos:
                write(pos, offset, 1)
                write(offset, offset + length, width)
                pos = offset + length
        write(pos, len(data), 1)
        z.comment = hashlib.sha256(data).hexdigest().encode("ascii")
    check = io.BytesIO()
    restore(archive, check)
    if check.getvalue() != data:
        raise ValueError(path)
    print(path.name, len(data), archive.stat().st_size)
    path.unlink()


def compact_python(root):
    # Python automatically searches python312.zip. Keep startup modules,
    # native extensions and packages relying on adjacent data files on disk.
    lib = root / "lib/python3.12"
    for pattern in ("include", "lib/pkgconfig", "lib/tcl*", "lib/tk9*", "lib/itcl*",
                    "lib/thread3*", "lib/libtcl*.dylib", "bin/idle*", "bin/*-config",
                    "bin/2to3*", "lib/python3.12/config-3.12-darwin", "lib/python3.12/idlelib",
                    "lib/python3.12/tkinter", "lib/python3.12/turtledemo", "lib/python3.12/turtle.py",
                    "lib/python3.12/pydoc_data", "lib/python3.12/lib2to3", "lib/python3.12/lib-dynload/_tkinter*.so"):
        for item in root.glob(pattern):
            if item.is_symlink() or item.is_file():
                item.unlink()
            else:
                shutil.rmtree(item)
    # No training, graph conversion, CUDA tooling or C/C++ build in these
    # workers. Keep runtime modules, shared libraries, metadata and notices.
    site = lib / "site-packages"
    for name in ("onnx/test", "onnxruntime/transformers", "onnxruntime/quantization"):
        tooling = site / name
        if tooling.is_dir():
            shutil.rmtree(tooling)
    for pkg in ("onnx", "numpy"):
        for item in (site / pkg).rglob("*"):
            if item.suffix in (".cc", ".h", ".pyi") and item.is_file():
                item.unlink()
    archive = root / "lib/python312.zip"
    if not archive.exists():
        files = [p for p in sorted(lib.rglob("*.py"))
                 if p.relative_to(lib).parts[0] not in ("encodings", "site-packages", "lib-dynload",
                                                      "os.py", "site.py", "importlib", "sysconfig.py", "venv")]
        with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for p in files:
                z.write(p, str(p.relative_to(lib)))
        with zipfile.ZipFile(archive) as z:
            if z.testzip() is not None:
                raise ValueError(archive)
        for p in files:
            p.unlink()


if __name__ == "__main__":
    resources = Path(sys.argv[1]).resolve()
    python = resources / "Audio8/python"
    if python != Path(sys.prefix).resolve() or resources.parent.name != "Contents":
        raise ValueError("Expected the staged app interpreter")
    for folder in ("RealPLKSR", "VocalSeparation"):
        for model in (resources / folder).glob("*.onnx"):
            pack_model(model)
    shutil.copyfile(Path(__file__).resolve().parents[1] / "Resources/maomi_weights.py",
                    python / "lib/python3.12/site-packages/maomi_weights.py")
    compact_python(python)
