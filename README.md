# Murmur

Murmur turns speech into reminders and alarms on Android. Speech recognition and optional Gemma processing run on the phone. You can also send tasks to a selected calendar or alarms to Android Clock.

## Try it on Android

[Download Murmur 0.7.0 for ARM64 phones](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/Murmur-0.7.0-arm64.apk) · [All APKs, models and checksums](https://github.com/Varun-SV/Murmur/releases/tag/v0.7.0)

Use Android 8.0 (API 26) or later. This test build uses a debug signing key. Choose **Update** to keep your existing models and reminders.

1. If you have no speech model, tap **Download models** and keep Murmur open. Whisper Base Q5_1 and Silero VAD together take about 62 MB. For Malayalam, you can select IndicConformer in Settings first and skip Whisper entirely.
2. For English, Hindi and Malayalam in one session, choose **Settings → Speech language → Mixed**. Download **Hinglish** and **Manglish** individually on that screen for sentences that mix English with Hindi or Malayalam. Existing installs keep their Base model until you choose **Redownload**.
3. In **Settings → Calendar, alarms & history**, check notifications and **Alarms & reminders** access. Without exact alarm access, Android may delay alerts. Clock, calendar sharing and persistent history each start off.
4. Tap **Start listening**, grant microphone and notification access, and wait for **Listening**. Say “Remind me to call the doctor tomorrow at 9 AM.” Pause for about two seconds and leave listening on while Murmur processes it. Look for the words in **Transcripts** and the time in **Reminders**.
5. Try “Set an alarm in five minutes.” Check that Murmur saved an **Alarm**. A regular reminder uses a notification. **Needs review** holds uncertain items without scheduling or sharing. Tap **Set time** to edit the task and approve a date and time, or **Dismiss** to discard it.

You can switch apps or lock the phone while listening. Keep the microphone notification visible. **Stop listening** and the notification’s Stop action discard unfinished audio and pending analysis. Removing the app from recent tasks, rebooting or Android reclaiming the process can end a session. A new session requires an explicit start.

## Malayalam with IndicConformer

1. Stop listening. Open **Settings → Speech model → IndicConformer**. Download the **138 MB** model or import the matching file below. For silence filtering, add **Silero VAD**. You can also use **Download models** on the listening panel to install both.
2. Start listening and try “ഞാൻ നാളെ ത്രീ പി എം ഫോട്ടോ അയക്കാം” or “നാളെ രാവിലെ ആറുമണിക്ക് ഡോക്ടറെ വിളിക്കണം”. Check **Transcripts** for the original speech and **Reminders → Needs review** for the task and time. Use **Set time** to edit and approve. An incomplete AM or PM may require entering the time yourself.
3. To return to the previous language and installed models, stop and choose **Settings → Speech model → Whisper models**. The two engines run separately. Existing installations stay on Whisper until you switch.

[IndicConformer Malayalam INT8](https://huggingface.co/csndhanasekar/sherpa-onnx-indicconformer-ml-int8) runs on one CPU thread. Its vocabulary is built into Murmur. It writes English sounds in Malayalam script. Code switching, names and exact times can be misheard. The model has no calibrated confidence for a whole phrase, so all its suggestions require approval before scheduling or sharing. The clock improvements also apply to Whisper. [Read the pre-release study](tools/malayalam/README.md) for the synthetic results and their limits.

## Battery monitor

**Settings → Battery monitor** shows the current session or the last completed session, including the model, elapsed listening time and phone battery levels. Android supplies [battery changes](https://developer.android.com/training/monitoring-device-state/battery-monitoring) to the microphone service. Only the latest completed summary stays on the phone. A session with external power connected cannot be used to estimate drain.

The target is at most **15 extra percentage points over 12 hours**. Measure the drop during a normal unplugged 12-hour day with listening off. Repeat with similar screen use, signal and several hours of conversation while listening. Keep Silero on and the optional speaker and Gemma models off for the first comparison. After an hour, enter the off-day drop to compare a linear 12-hour estimate. Prefer full days and repeat with the order reversed. The reading includes the screen and other apps. It cannot isolate Murmur's exact power use. A physical Redmi battery trial remains open.

## Mixed speech

For one language pair, choose **Hinglish** or **Manglish** and install its matching model. The bilingual model listens to the whole phrase, including the English words. No deliberate pause at the switch is required. Without the matching model these choices fall back to Hindi or Malayalam on Base.

For all three languages, **Mixed** uses Base to pick a likely language per clip. It prefers the corresponding bilingual model when available. On unclear English clips it can try one bilingual model and flag that alternative for review. A wrong language choice can still lose words. **Auto-detect** retains the broader Whisper vocabulary and uses the original single-language models. Mixed keeps Base and at most one additional model in memory.

| Model | Offline file | When to use it |
| --- | --- | --- |
| IndicConformer | [138 MB](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/indicconformer-ml-int8.onnx) | Malayalam, including English loanwords. Suggestions require review. |
| Multilingual Base | [60 MB Q5_1](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/ggml-base-q5_1.bin) or [148 MB full version](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/ggml-base.bin) | Start with Base for the smallest download. Redownload installs Q5_1. |
| Hinglish | [60 MB](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/ggml-hinglish-swift-q5_1.bin) | Hindi and English. Hindi is written in Latin letters. Try “Main report kal shaam paanch baje bhej doonga.” |
| Manglish | [190 MB](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/ggml-manglish-small-q5_1.bin) | Malayalam and English. Try “ഞാൻ നാളെ രാവിലെ ഒമ്പത് മണിക്ക് report അയക്കാം.” |
| Hindi | [190 MB](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/ggml-hindi-small-q5_1.bin) | Try “मुझे कल सुबह नौ बजे डॉक्टर को फ़ोन करना है।” |
| Malayalam | [539 MB](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/ggml-malayalam-medium-q5_0.bin) | Try “നാളെ രാവിലെ ഒമ്പത് മണിക്ക് ഡോക്ടറെ വിളിക്കണം.” |
| Silence filtering | [2.3 MB](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/silero_vad.onnx) | Skip quiet clips before transcription. |
| Speaker labels | [42 MB](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/ecapa_tdnn.onnx) | Estimate which speaker is talking during a session. |

The [language models](https://huggingface.co/alexthe4566/indic-whisper-ggml/tree/79fb5eabc61418cb4d33d8fd826750b1285fdccd) are optional and require no sign-in. To set up offline, copy the desired files to your phone, then use **Settings → Import** on the corresponding model. Cancel keeps an earlier installed model. Retry an interrupted download from the beginning.

The [Hinglish model](https://huggingface.co/rohitag13/whisper-hindi2hinglish-swift-GGUF) and [Manglish model](https://huggingface.co/neuroheart/whisper-small-manglish) are experimental. In local tests the models could mishear tasks, names and times even with high confidence, especially in Malayalam. Check the words under **Transcripts** and the saved deadline in **Reminders**. For mostly single-language speech, try the original Hindi or Malayalam model. See [model notices](MODEL-LICENSES.txt) and the [Manglish conversion script](tools/convert_manglish.py).

## Conversational reminders

| What you say | Expected behavior with an accurate transcript |
| --- | --- |
| “I'll send the proposal tomorrow by 5 PM.” | Schedules a local reminder for 5 PM tomorrow. |
| “Can you send the proposal?” → “Yeah, I'll do that by 5 PM.” | Uses the recent request to name the task. The request alone creates nothing. |
| “Actually, tomorrow morning is fine.” → “Okay, tomorrow at 9 then.” | Updates the same recent local reminder to 9 AM. “Cancel that reminder” dismisses it. |
| “I’ll wake up tomorrow at 7 AM.” | Creates an alarm. |
| “Let's go ahead and buy it tomorrow at 6 PM.” | Needs review if the purchase is unclear. |

These are rules for common phrases. They can miss commitments and can mistake ordinary conversation for a plan. A request can supply the object of a reply for up to four short turns within two minutes. Corrections are limited to a recent pending item for the same speaker label. Context resets on Stop and works with saved history off. Clock and calendar exports are one-way copies. Check the receiving app after a correction or cancellation.

All speakers count by default. With **Speaker labels** enabled, choose your label under **Transcripts → Create reminders from** after speaking. Other people’s requests can supply context, but their replies cannot schedule your alerts. Labels are estimates and one clip can contain several people. The selection lasts only for the current listening session.

## Recognition and delivery

- Murmur processes speech after about 1.2 seconds of quiet. A phrase can run for about 12 seconds. A 30-second memory buffer catches quieter input. Up to three more clips can wait separately while recognition is busy. Sustained overload can still drop speech.
- If **Mic level** stays flat, check Android microphone access and disconnect a headset. If it moves but no words appear, speak again and tap **Transcribe now** after the last word to bypass the Silero filter. Leave listening on until the result appears.
- Clear commands save automatically. Times are local. “Tomorrow” alone defaults to 9 AM for explicit reminders. An implicit promise without a clear hour goes to review. An alarm needs a time. A time without a date uses its next occurrence. Say AM or PM, use a 24-hour clock, or give a relative time. Recognition of vague speech, cancellations, multiple times and other languages is incomplete.
- The rules can join a short “Remind me” lead-in to the next utterance within 35 seconds from the same speaker label. Without speaker recognition the label is shared. Optional Gemma checks unmatched speech against recent context on a separate worker. Its suggestions always need review. When busy, it can skip extra suggestions while regular rules continue.
- **Use Android Clock** sends an explicit alarm to Clock when Murmur is in the foreground and the requested time matches the next occurrence to the minute. [Android Clock intents](https://developer.android.com/reference/android/provider/AlarmClock) do not confirm that Clock saved an alarm. Verify it in Clock. Murmur retains a local notification. For other times or in the background, Murmur uses its alarm sound channel for up to 60 seconds. Test your phone's sound, volume and notification settings before relying on it.
- **Connect a calendar** lists writable calendars through the [Android Calendar provider](https://developer.android.com/identity/providers/calendar-provider). Pick a local calendar or a Google calendar already synced on the phone. A new timed reminder adds a 30-minute event with its title and time. No conversation, audio or attendees are attached. A synced calendar can share the task with its provider and anyone who can read that calendar.
- **Snooze 15m**, **Confirm** and **Dismiss** act on Murmur’s local alert. Clock alarms and calendar events are one-way copies. Manage them in the receiving app. Disconnecting stops new exports.

## Privacy and models

Murmur uses Internet access for model downloads you start. Downloads contact GitHub or Hugging Face and their file hosts over HTTPS. Murmur verifies size and SHA-256 before installing a download. Stop listening before changing models. Speech processing needs no cloud service or account.

Audio stays in RAM. The live transcript holds up to 100 recent entries. Reminders, including unapproved suggestions, are saved in private SQLite storage even when history is off. Notification text may appear on your lock screen. Android app backup is disabled.

**Save transcript history** is off by default. When enabled it stores new transcripts, timestamps, language, confidence and session speaker labels as compressed JSON in a separate private database. The limit applies to compressed data, plus database overhead. Choose 50 MB, 250 MB (default), 1 GB or 2 GB. Oldest entries expire first. Switching off stops new saves. Use **Browse or delete history** to remove saved entries independently of reminders.

In **Settings**, use **Download** under **Speaker labels** for ECAPA-TDNN (42 MB) or **Gemma** for Gemma 3 1B (555 MB). Both are optional and turn on after installation. Gemma downloads directly from a [public third-party mirror](https://huggingface.co/nikhil2024/gemma3-1b-it-litert-mirror) without a login or token. Murmur pins the mirror revision and checks the original LiteRT Community file size and SHA-256 before installation. [Gemma terms](https://ai.google.dev/gemma/terms) apply. If the mirror is unavailable, you can still import a compatible local file. The APK and GitHub release do not include Gemma weights.

**Import** copies a local file into private app storage without broad file access. **Set path** is an advanced option for files already readable by the app. Android may restrict direct paths under `/sdcard/Download`.

| Optional feature | Compatible model | Behavior |
| --- | --- | --- |
| Silence filtering | Silero VAD v5/v6 ONNX with `input`, `state`, `sr` | Skips windows below the speech threshold |
| Speaker labels | ECAPA-TDNN ONNX with a float32 `waveform` input shaped `[1,samples]` or features shaped `[1,80,T]` and a 192-value output | Assigns one label per window. Overlapping voices are not separated. The registry resets on Stop. |
| Missed reminders | Android MediaPipe Tasks GenAI compatible Gemma model | Loads on a dedicated worker to review unmatched speech. Releases after 60 idle seconds. Requires additional RAM and storage. |

If an optional model is unavailable Murmur falls back to the remaining features. The **Reminders** and **Transcripts** screens show warnings for missing optional features. Use trusted model files compatible with the runtimes above.

## Build from source

For an x86_64 Android emulator, use the [native x86_64 APK](https://github.com/Varun-SV/Murmur/releases/download/v0.7.0/Murmur-0.7.0-x86_64.apk). Running the ARM64 APK through ARM translation on the Android 16 x86_64 emulator can crash while loading ONNX Runtime. Both architectures use identical models.

The tested toolchain uses Flutter 3.35.7, Dart 3.9.2, JDK 17 or 21, Android SDK 36, NDK 27.0.12077973 and CMake 3.22.1. Install the SDK components through Android Studio and accept their licenses. The Gradle build compiles the pinned whisper.cpp submodule and packages the bridge automatically.

```sh
git clone --recurse-submodules https://github.com/Varun-SV/Murmur.git
cd Murmur
# Also works when a previous clone skipped submodules
git submodule update --init native/whisper_cpp
flutter pub get
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

The output is `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. Configure a private release signing key for production. For an Android emulator, build with `flutter build apk --debug` and use `adb install -r build/app/outputs/flutter-apk/app-debug.apk`. After building, run the Android model integrity tests from `android/` with `./gradlew :app:testDebugUnitTest`.

### Architecture

- Android's `MurmurForegroundService` owns the visible notification and `AudioRecord` capture. The Flutter event channel carries mono 16 kHz PCM16.
- `PipelineNotifier` coordinates the in-memory buffer, the long-lived Whisper and ONNX isolate, session speaker labels and reminder extraction.
- `RuleEngine` loads `assets/patterns/reminder_patterns.json`. `TimeParser` interprets spoken times. The optional native MediaPipe worker checks for missed actions and proposes them for review.
- Riverpod connects the screens to SQLite, Android AlarmManager and local notifications. The alarm callback looks up the current reminder by ID.

The [private PC transcription proposal](docs/private-pc.md) outlines a future opt-in mode. This release processes all speech on the phone.

The iOS files are an incomplete port and require a macOS/Xcode build and device validation. See [the engineering notes](CLAUDE.md) for platform contracts.

## License

[MIT](LICENSE) © 2026 Varun S V. See [model sources and license notices](MODEL-LICENSES.txt) for the separate downloads.
