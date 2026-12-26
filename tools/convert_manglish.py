"""Convert a pinned Malayalam Whisper Small checkpoint without remote code.

Usage: python tools/convert_manglish.py build/manglish060 build/manglish-f16.bin
Then run whisper.cpp's quantize on the output with q5_1. Requires numpy and
safetensors. The pinned whisper.cpp submodule supplies Whisper's mel filters
and its tensor name mapping (MIT). See MODEL-LICENSES.txt for sources.
The optional R-MFT benchmark checkpoint is BF16 and requires PyTorch.
"""
import ast
import hashlib
import json
from pathlib import Path
import struct
import sys

from safetensors import safe_open


def main(folder, output):
    source = folder / "model.safetensors"
    with source.open("rb") as f:
        digest = hashlib.file_digest(f, "sha256").hexdigest()
    # adalat-ai/whisper-small-ml-rmft, revision c397b8070ffc8ec3ceec17b7b2e4cfcc84f4b462.
    bf16 = digest == "265adda0896e3410452e16363c13c846d387967d2b7d02a6a8faac490e6a390c"
    if not bf16 and digest != "4bb0d5be7534f72d09866f798f9bfd4d51085954b41be70badde98458e966de8":
        raise ValueError("Unexpected source checkpoint")
    models = Path(__file__).resolve().parents[1] / "native/whisper_cpp/models"
    template = (models / "for-tests-ggml-small.bin").read_bytes()
    if struct.unpack_from("<14i", template) != (
        0x67676d6c, 51865, 1500, 768, 12, 12, 448, 768, 12, 12, 80, 1, 80, 201
    ):
        raise ValueError("Expected the Whisper Small multilingual header")
    script = ast.parse((models / "convert-h5-to-ggml.py").read_text(encoding="utf-8"))
    mapping = next(ast.literal_eval(node.value) for node in script.body
                   if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "conv_map")
    mapping["encoder_attn.k_proj"] = "cross_attn.key"
    # The fine-tune uses Whisper's standard byte-level BPE vocabulary.
    vocab = json.loads((folder / "tokenizer.json").read_text(encoding="utf-8"))["model"]["vocab"]
    chars = [*range(33, 127), *range(161, 173), *range(174, 256)]
    decoder = {chr(b): b for b in chars}
    for i, byte in enumerate(b for b in range(256) if b not in chars):
        decoder[chr(256+i)] = byte
    tokens = [word for word, idx in sorted(vocab.items(), key=lambda p: p[1]) if idx < 50257]
    if len(tokens) != 50257:
        raise ValueError("Unexpected vocabulary")
    with safe_open(source, framework="pt" if bf16 else "np") as tensors, output.open("wb") as out:
        out.write(template[:56 + 80 * 201 * 4])
        out.write(struct.pack("<i", len(tokens)))
        for word in tokens:
            raw = bytes(decoder[c] for c in word)
            out.write(struct.pack("<i", len(raw)))
            out.write(raw)
        for key in tensors.keys():
            parts = key.removeprefix("model.").split(".")
            if parts[1] == "layers":
                name = ".".join([parts[0], "blocks", parts[2],
                                 mapping[".".join(parts[3:-1])], parts[-1]])
            else:
                name = ".".join(parts)
                name = mapping.get(name, name)
            data = tensors.get_tensor(key)
            if bf16:
                data = data.float().numpy()
            half = data.ndim >= 2 and not name.endswith("positional_embedding")
            if name in ("encoder.conv1.bias", "encoder.conv2.bias"):
                data = data.reshape(-1, 1)
            out.write(struct.pack("<iii", data.ndim, len(name), int(half)))
            out.write(struct.pack("<" + "i"*data.ndim, *reversed(data.shape)))
            out.write(name.encode("ascii"))
            data.astype("<f2" if half else "<f4").tofile(out)


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
