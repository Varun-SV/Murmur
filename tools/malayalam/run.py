"""Offline Malayalam–English comparison. Run from the Murmur root; see README.md."""

import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import os
import re
import subprocess
import sys
from time import perf_counter

WORK = Path("build/mlstudy")
RELEASE = Path("dist/Murmur-Android")
sys.path[:0] = [str(WORK / "runtime"), "build/voices060"]
os.environ["OPENBLAS_NUM_THREADS"] = "1"

import numpy as np  # noqa: E402 - set thread limits before importing NumPy
import psutil  # noqa: E402

# English phoneme spans are in brackets. Other English loanwords use their
# Malayalam spelling. No speech is spliced and no change of voice at the switch.
# ID, expected action/object, tomorrow's hour (24h), sentence
CASES = [
    ("report", "send report", 9, "ഞാൻ നാളെ രാവിലെ ഒമ്പത് മണിക്ക് [report] അയക്കാം"),
    ("doctor", "call doctor", 10, "നാളെ രാവിലെ പത്ത് മണിക്ക് ഡോക്ടറെ [call] ചെയ്യണം"),
    ("invoice", "email invoice", 17, "ഞാൻ നാളെ വൈകിട്ട് അഞ്ച് മണിക്ക് [invoice mail] ചെയ്യാം"),
    ("ticket", "book ticket", 8, "നാളെ രാവിലെ എട്ട് മണിക്ക് ടിക്കറ്റ് ബുക്ക് ചെയ്യണം"),
    ("bill", "pay bill", 18, "നാളെ വൈകുന്നേരം ആറ് മണിക്ക് ബിൽ പേ ചെയ്യണം"),
    ("medicine", "buy medicine", 19, "ഞാൻ നാളെ വൈകിട്ട് ഏഴ് മണിക്ക് [medicine] വാങ്ങാം"),
    ("file", "upload file", 11, "ഞാൻ നാളെ രാവിലെ പതിനൊന്ന് മണിക്ക് ഫയൽ അപ്‌ലോഡ് ചെയ്യാം"),
    ("meeting", "join meeting", 14, "നാളെ ഉച്ചയ്ക്ക് രണ്ട് മണിക്ക് മീറ്റിംഗ് ജോയിൻ ചെയ്യണം"),
    ("milk", "buy milk", 7, "ഞാൻ നാളെ രാവിലെ ഏഴ് മണിക്ക് [milk] വാങ്ങാം"),
    ("slides", "share slides", 16, "ഞാൻ നാളെ [four P M] സ്ലൈഡ്സ് ഷെയർ ചെയ്യാം"),
    ("client", "call client", 9, "നാളെ [nine A M] ക്ലയന്റിനെ വിളിക്കണം"),
    ("parcel", "collect parcel", 18, "ഞാൻ നാളെ [six P M] പാർസൽ കളക്ട് ചെയ്യാം"),
    ("past", "", None, "ഞാൻ ഇന്നലെ വൈകിട്ട് അഞ്ച് മണിക്ക് [report] അയച്ചു"),
    ("negative", "", None, "നാളെ രാവിലെ പത്ത് മണിക്ക് ഡോക്ടറെ വിളിക്കേണ്ട"),
    ("other", "", None, "അവൻ നാളെ രാവിലെ എട്ട് മണിക്ക് ടിക്കറ്റ് ബുക്ക് ചെയ്യും"),
    ("question", "", None, "നിനക്ക് എന്റെ [invoice] കിട്ടിയോ"),
]
# Separate set with different objects, syntax and times, including three
# English time phrases. Keep these out of the screening set.
CHECK = [
    ("photo", "send photo", 8, "ഞാൻ നാളെ രാവിലെ എട്ട് മണിക്ക് ഫോട്ടോ അയക്കാം"),
    ("bank", "call bank", 11, "നാളെ രാവിലെ പതിനൊന്ന് മണിക്ക് ബാങ്കിൽ കോൾ ചെയ്യണം"),
    ("hotel", "book hotel", 16, "ഞാൻ ഹോട്ടൽ നാളെ വൈകുന്നേരം നാല് മണിക്ക് ബുക്ക് ചെയ്യാം"),
    ("coffee", "buy coffee", 17, "നാളെ വൈകിട്ട് അഞ്ച് മണിക്ക് കോഫി വാങ്ങണം"),
    ("class", "join class", 10, "ഞാൻ നാളെ രാവിലെ പത്ത് മണിക്ക് ഓൺലൈൻ ക്ലാസ് ജോയിൻ ചെയ്യാം"),
    ("rent", "pay rent", 9, "ഞാൻ നാളെ രാവിലെ ഒമ്പത് മണിക്ക് റെന്റ് പേ ചെയ്യാം"),
    ("mail", "check email", 18, "നാളെ വൈകിട്ട് ആറ് മണിക്ക് [email] ചെക്ക് ചെയ്യണം"),
    ("laptop", "collect laptop", 19, "ഞാൻ നാളെ [seven P M] ലാപ്ടോപ്പ് കളക്ട് ചെയ്യാം"),
    ("pdf", "send pdf", 10, "ഞാൻ നാളെ [ten A M] പി ഡി എഫ് അയക്കാം"),
    ("cab", "book cab", 8, "നാളെ [eight A M] കാബ് ബുക്ക് ചെയ്യണം"),
    ("done", "", None, "ഞാൻ ഇന്നലെ രാവിലെ പത്ത് മണിക്ക് ഫോട്ടോ അയച്ചു"),
    ("decline", "", None, "നാളെ വൈകിട്ട് ഏഴ് മണിക്ക് കാബ് ബുക്ക് ചെയ്യേണ്ട"),
    ("someone", "", None, "അവൾ നാളെ വൈകിട്ട് ആറു മണിക്ക് ക്ലാസ് ജോയിൻ ചെയ്യും"),
    ("if", "", None, "സമയം ഉണ്ടെങ്കിൽ ഞാൻ നാളെ രാവിലെ എട്ട് മണിക്ക് ഫോട്ടോ അയക്കാം"),
]
# Change only the clock wording within each pair. Give the English terms
# a Malayalam pronunciation to model the accent of the surrounding phrase.
PAIRS = [
    ("report", "send report", 9, "രാവിലെ ഒമ്പത് മണിക്ക്", "നയൻ എ എം", "റിപ്പോർട്ട് അയക്കാം"),
    ("ticket", "book ticket", 6, "രാവിലെ ആറ് മണിക്ക്", "സിക്സ് എ എം", "ടിക്കറ്റ് ബുക്ക് ചെയ്യാം"),
    ("photo", "send photo", 15, "ഉച്ചയ്ക്ക് മൂന്ന് മണിക്ക്", "ത്രീ പി എം", "ഫോട്ടോ അയക്കാം"),
    ("hotel", "book hotel", 20, "രാത്രി എട്ട് മണിക്ക്", "എയ്റ്റ് പി എം", "ഹോട്ടൽ ബുക്ക് ചെയ്യാം"),
    ("coffee", "buy coffee", 17, "വൈകിട്ട് അഞ്ച് മണിക്ക്", "ഫൈവ് പി എം", "കോഫി വാങ്ങാം"),
    ("file", "upload file", 10, "രാവിലെ പത്ത് മണിക്ക്", "ടെൻ എ എം", "ഫയൽ അപ്ലോഡ് ചെയ്യാം"),
]
PAIRED = [
    (case + "_" + lang, task, hour, f"ഞാൻ നാളെ {part} {action}")
    for case, task, hour, ml, en, action in PAIRS
    for lang, part in [("ml", ml), ("en", en)]
]
# Post-study sensitivity check. Same six English clock phrases as the _en
# cases above, but ask eSpeak for Indian English rather than Malayalam sounds.
SPOKEN = [
    (case + "_spoken", task, hour, f"ഞാൻ നാളെ [{words}] {action}")
    for (case, task, hour, _, _, action), words in zip(
        PAIRS,
        ("nine A M", "six A M", "three P M", "eight P M", "five P M", "ten A M"),
        strict=True,
    )
]
# Final check after freezing the clock and task patterns. Do not tune on it.
HOLDOUT = [
    ("report", "send report", 11, "നാളെ രാവിലെ പതിനൊന്ന് മണിക്ക് ഞാൻ റിപ്പോർട്ട് അയക്കാം"),
    ("doctor", "call doctor", 16, "ഞാൻ നാളെ വൈകിട്ട് നാല് മണിക്ക് ഡോക്ടറെ വിളിക്കാം"),
    ("ticket", "book ticket", 20, "നാളെ രാത്രി എട്ടു മണിക്ക് ടിക്കറ്റ് ബുക്ക് ചെയ്യണം"),
    ("meeting", "join meeting", 15, "ഞാൻ നാളെ ഉച്ചയ്ക്ക് മൂന്ന് മണിക്ക് [meeting] ജോയിൻ ചെയ്യാം"),
    ("coffee", "buy coffee", 10, "ഞാൻ നാളെ രാവിലെ പത്ത് മണിക്ക് കോഫി വാങ്ങാം"),
    ("file", "upload file", 18, "നാളെ സിക്സ് പി എം ഫയൽ അപ്ലോഡ് ചെയ്യണം"),
    ("bill", "pay bill", 9, "ഞാൻ നാളെ രാവിലെ ഒമ്പത് മണിക്ക് ബിൽ പേ ചെയ്യാം"),
    ("photo", "send photo", 17, "ഞാൻ നാളെ ഫൈവ് പി എം ഫോട്ടോ അയക്കാം"),
    ("hotel", "book hotel", 14, "നാളെ ഉച്ചയ്ക്ക് രണ്ട് മണിക്ക് ഹോട്ടൽ ബുക്ക് ചെയ്യണം"),
    ("class", "join class", 19, "ഞാൻ നാളെ വൈകുന്നേരം ഏഴ് മണിക്ക് ഓൺലൈൻ ക്ലാസ് ജോയിൻ ചെയ്യാം"),
    ("bank", "call bank", 10, "നാളെ [ten A M] ബാങ്കിൽ കോൾ ചെയ്യണം"),
    ("milk", "buy milk", 8, "ഞാൻ നാളെ എയ്റ്റ് എ എം മിൽക്ക് വാങ്ങാം"),
    ("done", "", None, "ഞാൻ ഇന്നലെ വൈകിട്ട് ആറു മണിക്ക് ബിൽ പേ ചെയ്തു"),
    ("decline", "", None, "നാളെ രാവിലെ ഒമ്പത് മണിക്ക് ബാങ്കിൽ വിളിക്കേണ്ട"),
    ("other", "", None, "അവൻ നാളെ വൈകിട്ട് അഞ്ച് മണിക്ക് ഫോട്ടോ അയക്കും"),
    ("if", "", None, "സമയം ഉണ്ടെങ്കിൽ ഞാൻ നാളെ ഉച്ചയ്ക്ക് മൂന്ന് മണിക്ക് ഹോട്ടൽ ബുക്ക് ചെയ്യാം"),
]
VOICES = {
    "meera": Path("build/voices060"),
    "arjun": WORK / "piper",
    "google": WORK / "piper",
}
BASE = RELEASE / "ggml-base-q5_1.bin"
MANG = RELEASE / "ggml-manglish-small-q5_1.bin"
WHISPER = {
    "tiny": (WORK / "ggml-tiny-q5_1.bin", "ml-en"),
    "base": (BASE, "ml-en"),
    "small": (Path("build/ggml-small-q5_1.bin"), "ml-en"),
    "manglish": (MANG, "ml-en"),
    "rmft": (WORK / "rmft-q5_1.bin", "ml-en"),
    "mixed": (
        BASE,
        "mixed",
        f"ml-en={MANG}",
        f"hi-en={RELEASE / 'ggml-hinglish-swift-q5_1.bin'}",
    ),
}
INDIC = WORK / "indic/model.int8.onnx"


def synthesize(voices, cases):
    import onnxruntime as ort
    from piper import PiperVoice
    from piper.phonemize_espeak import EspeakPhonemizer, ESPEAK_DATA_DIR
    from scipy.signal import resample_poly

    ort.set_seed(22)
    ipa = EspeakPhonemizer(ESPEAK_DATA_DIR)
    rows = []
    for speaker in voices:
        path = next(VOICES[speaker].rglob(f"ml_IN-{speaker}-medium.onnx"))
        voice = PiperVoice.load(path)
        for name, task, hour, phrase in cases:
            sounds = []
            for i, piece in enumerate(re.split(r"\[([^]]+)\]", phrase)):
                if not piece.strip():
                    continue
                lang = "en-in" if i % 2 else voice.config.espeak_voice
                if sounds:
                    sounds.append(" ")
                for part in ipa.phonemize(lang, piece.strip()):
                    sounds.extend(part)
            sounds.append("?" if name == "question" else ".")
            wave = voice.phoneme_ids_to_audio(voice.phonemes_to_ids(sounds))
            x = resample_poly(wave, 16000, voice.config.sample_rate)
            x = x * (0.78 / max(0.001, np.max(abs(x))))
            nonquiet = np.flatnonzero(abs(x) > 0.012)
            x = x[nonquiet[0] : nonquiet[-1] + 1]
            # SpeechWindow normally keeps 500 ms pre-roll and 333 ms tail.
            pcm = (np.pad(x, (8000, 16000 // 3)) * 32767).astype("<i2")
            rows.append(
                (
                    dict(
                        id=name,
                        voice=speaker,
                        task=task,
                        hour=hour,
                        input=phrase,
                        seconds=len(x) / 16000,
                        sha256=hashlib.sha256(pcm).hexdigest(),
                    ),
                    pcm,
                )
            )
        del voice
    return rows


def worker_line(child):
    while True:
        line = child.stdout.readline()
        if not line:
            raise RuntimeError("Worker exited unexpectedly. Check model log.")
        if line.startswith(b"@"):
            return line[1:].decode().strip()


def ctc_worker(threads):
    import sherpa_onnx

    rec = sherpa_onnx.OfflineRecognizer.from_nemo_ctc(
        model=str(INDIC), tokens=str(INDIC.with_name("tokens.txt")), num_threads=threads
    )
    print("@ready", flush=True)
    for b64 in sys.stdin.buffer:
        x = np.frombuffer(base64.b64decode(b64), dtype="<i2").astype(np.float32) / 32768
        start = perf_counter()
        stream = rec.create_stream()
        stream.accept_waveform(16000, x)
        rec.decode_stream(stream)
        # No calibrated utterance score available on this code path.
        print(
            "@"
            + json.dumps(
                dict(
                    text=stream.result.text.strip(),
                    language="ml-en",
                    confidence=None,
                    ms=(perf_counter() - start) * 1000,
                )
            ),
            flush=True,
        )


def bench(model, corpus, out):
    args = (
        [sys.executable, __file__, "--ctc-worker", "1" if model == "indic1" else "4"]
        if model.startswith("indic")
        else [WORK / "worker.exe", *WHISPER[model]]
    )
    with (
        (out / f"{model}.log").open("wb") as log,
        subprocess.Popen(
            args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log
        ) as proc,
    ):
        stats = psutil.Process(proc.pid)
        try:
            if worker_line(proc) != "ready":
                raise RuntimeError(f"{model} failed to initialize")

            def cpu():
                times = stats.cpu_times()
                return times.user + times.system

            def decode(pcm):
                proc.stdin.write(base64.b64encode(pcm) + b"\n")
                proc.stdin.flush()
                return json.loads(worker_line(proc))

            decode(corpus[0][1])  # exclude startup and warm-up on all models
            with (out / f"{model}.jsonl").open("w", encoding="utf-8") as dest:
                for meta, pcm in corpus:
                    start = cpu()
                    result = decode(pcm)
                    result.update(model=model, cpu_s=cpu() - start, **meta)
                    dest.write(json.dumps(result, ensure_ascii=False) + "\n")
                    dest.flush()
                    print(
                        model,
                        meta["voice"],
                        meta["id"],
                        round(result["ms"]),
                        flush=True,
                    )
            proc.stdin.close()
            proc.stdout.read()
            if proc.wait() != 0:
                raise RuntimeError(f"{model} failed")
        finally:
            if proc.poll() is None:
                proc.kill()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ctc-worker", type=int, help=argparse.SUPPRESS)
    parser.add_argument(
        "--suite",
        choices=["screen", "check", "timing", "paired", "holdout", "spoken"],
        default="screen",
    )
    parser.add_argument("--out", default="first")
    parser.add_argument(
        "--models",
        nargs="+",
        choices=["indic", "indic1", *WHISPER],
        default=["indic", "indic1", *WHISPER],
    )
    parser.add_argument(
        "--voices", nargs="+", choices=list(VOICES), default=["meera", "arjun"]
    )
    parser.add_argument("--jobs", type=int, default=1)
    args = parser.parse_args()
    if args.ctc_worker:
        return ctc_worker(args.ctc_worker)
    out = WORK / args.out
    out.mkdir(parents=True, exist_ok=True)
    cases = CHECK if args.suite == "check" else CASES
    if args.suite == "paired":
        cases = PAIRED
    if args.suite == "spoken":
        cases = SPOKEN
    if args.suite == "holdout":
        cases = HOLDOUT
    if args.suite == "timing":
        cases = [CASES[i] for i in (0, 3, 6, 9, 13)]
    corpus = synthesize(args.voices, cases)
    print("Generated", len(corpus), "clips in RAM", flush=True)
    with ThreadPoolExecutor(args.jobs) as pool:
        list(pool.map(lambda model: bench(model, corpus, out), args.models))


if __name__ == "__main__":
    main()
