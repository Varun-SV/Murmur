# Malayalam and English speech comparison

Local experiment against Murmur v0.6.0 (`cb4c401`). The table records that release. Running this harness on v0.7.0 also applies the new built-in clock parser in the `shipped` column. To reproduce the original comparison use the v0.6.0 app sources with the study tools and the optional replay test adapted to that version. Nothing in this directory runs during ordinary listening or the default test suite. No phone audio was used. Test waveforms live in memory and pass through a local pipe. Model downloads are separate from the offline run. Keep downloaded weights, generated text and logs under ignored build or distribution directories.

## Observations

Each of the three finalists heard the same 80 short, synthetic commitments and 20 controls. The text went through the app's reminder pipeline with storage, microphone, notifications and scheduling replaced by test doubles. Each clip starts a new session. A hit requires exactly one non-alarm reminder with a recognizable action and object, plus the correct minute on the next day. A bare “tomorrow” with the default 9 AM gets no credit. Both automatic and review suggestions count. Word patterns can miss synonyms or accept near-matches.

| Recognizer | Task in raw text | Correct time after normalization | Both with existing parser | Both after normalization | Both on 12 held-out cases after normalization | Warm CPU seconds per second of speech |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [Manglish Q5_1](https://huggingface.co/neuroheart/whisper-small-manglish) | 21 | 0 | 0 | 0 | 0 | 4.030 |
| [IndicConformer INT8](https://huggingface.co/csndhanasekar/sherpa-onnx-indicconformer-ml-int8), one thread | 53 | 47 | 21 | 38 | 4 | 0.266 |
| [Whisper Small R-MFT](https://huggingface.co/adalat-ai/whisper-small-ml-rmft), Q5_1 | 48 | 55 | 29 | 41 | 5 | 4.244 |
| IndicConformer with selective R-MFT retry | 51 | 59 | — | 43 | 7 | ~1.47 projected |

The first two voices informed development. The last 12 commitments and 4 controls used a third synthetic voice and new sentences with the same task vocabulary after the rules were frozen. In the 12 matched pairs where only the time wording changed, IndicConformer went from 0 to 7 hits for English times and 4 to 8 for Malayalam times. Normalize explicit phrases like “ത്രീ പി എം” and “രാവിലെ ആറുമണിക്ക്” on a copy before parsing. Leave missing day and AM/PM information unresolved.

Generic Whisper Tiny, Base, Small and Murmur Mixed each scored 0/24 in the first screen. CPU seconds per speech second were 0.529, 0.866, 3.138 and 6.454 respectively. Generic models used the short fixed Malayalam decoder for a like-for-like replacement trial. Mixed used Base and the two v0.6.0 bilingual packs. IndicConformer gave identical text on all 60 clips shared between the single-thread and four-thread runs. The latter took 0.561 CPU seconds per second. These are results for this corpus and decoder only.

The selective simulation uses the first transcript and parsed item to decide whether to retry. It never consults the expected task or time to choose a model. It keeps one complete hypothesis and forces review. Of 100 clips, 31 triggered a second pass (28.3% of speech duration) for five extra successes. The cost estimate adds that fraction of R-MFT work to the first pass and excludes model loading. A conditional suffix in “സമയം ഉണ്ടെങ്കിൽ” can escape the heuristic. All three conditional controls produced review suggestions. No control was automatically scheduled. As a standalone model with the experimental parser input, R-MFT marked 53 commitments pending, of which 19 failed the strict score. IndicConformer produces no calibrated confidence on this path, so replay uses 0.4 to keep suggestions in review.

### Pronunciation sensitivity

Of the 80 commitments, 26 included explicitly English sound sequences within Malayalam speech. IndicConformer scored 2/26, R-MFT 6/26 and the selective strategy 2/26. The remaining 54 used Malayalam sounds for English loanwords. These subsets contain different tasks.

In a separate follow-up (`spoken`), the same six tasks, hours and two voices from the paired test used Indian English phonemes for just the clock. Both leading models went from 7/12 with Malayalam pronunciation of the English words to 0/12. IndicConformer still kept the task in 8/12 transcripts. The change may reflect synthetic pronunciation or rhythm. Neither voice was trained for this exact test. These 12 additional cases are excluded from the headline scores and retry estimate. Testing natural code switching is still essential.

## Reproduce on Windows x64

Use Python 3.12 with NumPy, SciPy, psutil, piper-tts 1.3.0, onnxruntime 1.30.0, sherpa-onnx 2.0.4, safetensors and PyTorch. Use the app's Flutter SDK with packages resolved, the pinned whisper.cpp submodule, Ninja, CMake and an x64 MSVC developer PowerShell. Start in the repository root. Keep all model licenses with their respective files. The study does not distribute any model.

Place the following public files locally before the run. The listed paths are relative to the repository root.

| Source | Files and destination |
| --- | --- |
| [v0.6.0](https://github.com/Varun-SV/Murmur/releases/tag/v0.6.0) | `ggml-base-q5_1.bin`, `ggml-manglish-small-q5_1.bin`, `ggml-hinglish-swift-q5_1.bin` and `silero_vad.onnx` under `dist/Murmur-Android` |
| [whisper.cpp models](https://huggingface.co/ggerganov/whisper.cpp/tree/5359861c739e955e79d9a303bcbc70fb988958b1) | `build/mlstudy/ggml-tiny-q5_1.bin` and `build/ggml-small-q5_1.bin` |
| [Malayalam CTC](https://huggingface.co/csndhanasekar/sherpa-onnx-indicconformer-ml-int8/tree/394e2c20b57eb0db12839ecff00f904a55ea9f47) | `model.int8.onnx` and `tokens.txt` in `build/mlstudy/indic` |
| [R-MFT](https://huggingface.co/adalat-ai/whisper-small-ml-rmft/tree/c397b8070ffc8ec3ceec17b7b2e4cfcc84f4b462) | `model.safetensors` and `tokenizer.json` in `build/mlstudy/rmft` |
| [Piper Meera](https://huggingface.co/rhasspy/piper-voices/tree/6f75de497640247e030d7607ac2a5fe335b6f8e9/ml/ml_IN/meera/medium) | `ml_IN-meera-medium.onnx` and matching `.onnx.json` under `build/voices060` |
| [Piper Arjun and Google](https://huggingface.co/rhasspy/piper-voices/tree/6992629d6fdfcf57cbf19cae34e747a532a390f6/ml/ml_IN) | Both medium `.onnx` files and their `.onnx.json` configs under `build/mlstudy/piper` |

Build the local worker. The library next to the executable is a Windows DLL using the filename that the app's FFI loader requests. Use the quantizer from the same whisper.cpp revision.

```powershell
cmake -S native -B build/mlstudy/host -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build/mlstudy/host --target whisper
$source = 'native/whisper_cpp'
$libs = 'build/mlstudy/host/whisper_cpp'
cl.exe /nologo /std:c++17 /utf-8 /EHsc /O2 /MD /LD /I"$source/include" /I"$source/ggml/include" /Fobuild/mlstudy/bridge.obj /Fe:build/mlstudy/bridge.dll native/whisper_bridge.cpp /link /EXPORT:whisper_bridge_init /EXPORT:whisper_bridge_set_language /EXPORT:whisper_bridge_set_pack /EXPORT:whisper_bridge_transcribe /EXPORT:whisper_bridge_free "$libs/src/whisper.lib" "$libs/ggml/src/ggml.lib" "$libs/ggml/src/ggml-cpu.lib" "$libs/ggml/src/ggml-base.lib" advapi32.lib
Copy-Item -LiteralPath build/mlstudy/bridge.dll -Destination build/mlstudy/libmurmur_bridge.so
dart compile exe tools/malayalam/worker.dart -o build/mlstudy/worker.exe
cmake -S native/whisper_cpp -B build/mlstudy/converter -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_EXAMPLES=ON
cmake --build build/mlstudy/converter --target whisper-quantize
python -B tools/convert_manglish.py build/mlstudy/rmft build/mlstudy/rmft-f16.bin
build/mlstudy/converter/bin/whisper-quantize.exe build/mlstudy/rmft-f16.bin build/mlstudy/rmft-q5_1.bin q5_1
```

Run these offline. Use the default single job for the timing run. Whisper inference runs inside a Dart isolate. The Python CTC worker runs in a separate process.

```powershell
python -B -m unittest discover -s tools/malayalam
python -B tools/malayalam/run.py --suite screen --out screen
python -B tools/malayalam/run.py --suite check --out check --models indic1 indic manglish rmft
python -B tools/malayalam/run.py --suite paired --out paired --models indic1 manglish rmft
python -B tools/malayalam/run.py --suite holdout --out holdout --models indic1 manglish rmft --voices google
python -B tools/malayalam/run.py --suite spoken --out spoken --models indic1 manglish rmft
python -B tools/malayalam/run.py --suite timing --out solo --voices meera --jobs 1
python -B tools/malayalam/score.py prepare
flutter test --no-pub --dart-define=MURMUR_MODEL_STUDY=true test/pipeline_test.dart --plain-name "replay synthetic model study"
python -B tools/malayalam/score.py score
python -B tools/malayalam/compare.py
dart run tools/malayalam/quiet.dart
python -B tools/malayalam/quiet.py
```

The runner synthesizes each case once per suite. Bracketed words use English phonemes in the same voice. Other loanwords use Malayalam spelling. The scorer checks matching PCM hashes across models and writes `build/mlstudy/audit.csv`. Its 1,048 rows cover 524 recognition outputs, each passed through the existing parser (`shipped`) and the clock experiment (`probe`). The original transcript and parser input are both retained. The `at` field is minutes relative to tomorrow at midnight. Synthetic speech can vary by runtime. Tests cover whole hours tomorrow, with no real conversational noise, overlapping speakers, multi-turn history or fractional hours.

## Phone trial

Warm timings used five identical short clips on a Xeon E5-2698 v4, per model in isolation. CPU is the sum of user and kernel time for the worker including clip transport, divided by speech duration before padding. Mean elapsed inference per clip was 0.82 s for one-thread IndicConformer and 3.44 s for R-MFT. A separate simulated low-amplitude input generated 120 candidate windows per hour. Silero rejected all 12 synthetic quiet windows, consuming 4.08 desktop CPU seconds for six minutes. Neither measurement includes microphone hardware, Android wakeups or real ambient noise.

In v0.7.0 choose **Settings → Speech model → IndicConformer**. The Android app uses its existing ONNX runtime with Dart feature extraction and decoding. The desktop comparison used sherpa-onnx. Exact text and speed can differ. Use **Settings → Battery monitor** for a phone trial. Start with one thread, Silero on, speaker labels and Gemma off, review only. Test real code switching and false prompts locally. Compare matched unplugged 12-hour periods with similar phone use, temperature, signal and several hours of speech, alternating listening off and on. Check uptime and repeated phrases throughout each day. Repeat with the order reversed. The requested budget is at most 15 extra percentage points of battery drop over baseline. No such measurement has been made.
