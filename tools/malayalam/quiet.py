"""Time only Silero's 512-sample inference loop on synthetic quiet room noise."""

import time
import numpy as np
import onnxruntime as ort

opts = ort.SessionOptions()
opts.intra_op_num_threads = opts.inter_op_num_threads = 1
session = ort.InferenceSession(
    "dist/Murmur-Android/silero_vad.onnx", opts, providers=["CPUExecutionProvider"]
)
sr = np.array(16000, np.int64)
rng = np.random.default_rng(89)
start = time.process_time()
frames = 0
passed = 0
for i in range(12):
    # Quantized, non-flat noise, RMS 24/32768. Always below SpeechWindow's floor.
    x = rng.normal(0, 24, 480000).round().astype(np.float32) / 32768
    padded = np.pad(x, (64, 256))
    state = np.zeros((2, 1, 128), np.float32)
    for pos in range(0, len(x), 512):
        frame = padded[None, pos : pos + 576]
        score, state = session.run(None, {"input": frame, "state": state, "sr": sr})
        frames += 1
        if score.item() >= 0.5:
            passed += 1
            break
cpu = time.process_time() - start
print(
    f"{frames} Silero frames, {passed}/12 reached ASR, {cpu:.3f} CPU seconds for 6 simulated minutes"
)
