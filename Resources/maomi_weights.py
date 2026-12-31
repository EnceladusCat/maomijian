"""Reconstruct original ONNX byte streams in bounded blocks, only during session creation."""
from contextlib import contextmanager
import hashlib
from pathlib import Path
import tempfile
import zipfile

import numpy as np


def restore(archive, output):
    digest = hashlib.sha256()
    with zipfile.ZipFile(archive) as z:
        for part in z.infolist():
            width = int(part.filename.split("-")[-1])
            if width not in (1, 2, 4) or part.file_size > 1024 * 1024:
                raise ValueError("Invalid model block")
            block = z.read(part)
            if width > 1:
                block = np.frombuffer(block, np.uint8).reshape(width, -1).T.tobytes()
            digest.update(block)
            output.write(block)
        if digest.hexdigest().encode("ascii") != z.comment:
            raise ValueError("Model checksum mismatch")


@contextmanager
def model_file(path):
    archive = Path(str(path) + ".zip")
    if not archive.is_file():
        yield str(path)
        return
    # The descriptor stays open until ORT has loaded the graph. No persistent
    # cache, including when the worker is killed during cancellation.
    with tempfile.TemporaryFile() as output:
        restore(archive, output)
        output.seek(0)
        yield f"/dev/fd/{output.fileno()}"
