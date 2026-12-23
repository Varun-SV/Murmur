# Murmur

Murmur listens for spoken reminders on Android. Say “Remind me to call the doctor tomorrow at 9 AM” and it can save a reminder and schedule a local notification. Speech recognition runs on your phone with [whisper.cpp](https://github.com/ggml-org/whisper.cpp).

## Try it on Android

[Download Murmur for Android ARM64](https://github.com/Varun-SV/Murmur/releases/download/v0.4.0/Murmur-0.4.0-arm64.apk) · [All release files and checksums](https://github.com/Varun-SV/Murmur/releases/tag/v0.4.0)

Use an ARM64 phone running Android 8.0 (API 26) or later. This test build uses a debug signing key.

1. Open the APK to install Murmur. If you have the earlier test build, choose **Update** to keep your reminders and models.
2. On **Reminders** or **Transcripts**, tap **Download models**. Keep Murmur open while it installs Whisper Base for speech recognition and Silero VAD to skip silence (about 150 MB total). Wait for **Ready to listen**.
3. Tap **Start listening** and allow microphone access and notifications. Wait for **Listening**, then say “Remind me to call the doctor tomorrow at 9 AM.” Watch **Mic level** move as you speak. Pause for a couple of seconds and keep listening on while **Transcribing…** is visible. Check **Transcripts** for the words and **Reminders** for the saved task and local time.
4. Use **Stop listening** in Murmur or the microphone notification. Stopping discards unfinished audio and ignores any late transcript. When **Ready to listen** returns you can start a new session. If Android cannot confirm microphone shutdown, check the listening notification. Removing the app from recent tasks also ends the session.

Only Whisper is required. If you have Whisper already, tap **Transcripts → Download Silero** to add silence filtering. **Settings** lets you download each model individually. Cancelling a download leaves previously installed models in place. Retry an interrupted download from the beginning.

For offline setup, copy [ggml-base.bin (148 MB)](https://github.com/Varun-SV/Murmur/releases/download/v0.4.0/ggml-base.bin) and optionally [silero_vad.onnx (2.3 MB)](https://github.com/Varun-SV/Murmur/releases/download/v0.4.0/silero_vad.onnx) and [ecapa_tdnn.onnx (42 MB)](https://github.com/Varun-SV/Murmur/releases/download/v0.4.0/ecapa_tdnn.onnx) to the phone. Use **Import** under each corresponding model in **Settings**.

You can switch apps while listening. Keep the listening notification enabled. Android can end a session if it reclaims the app process. Opening the app or rebooting the phone does not turn the microphone back on.

## Hindi and Malayalam

Stop listening and tap **Auto-detect** on Reminders or Transcripts, or open **Settings → Speech language**. Choose **Hindi · हिन्दी** or **Malayalam · മലയാളം** before speaking. The selection persists across restarts. Switching back to Auto-detect uses multilingual Whisper Base for each phrase.

For better native-script results, tap the download that appears for your selected language. Keep Murmur open until it finishes. Each model is stored separately and activates only for its language. To switch back to Base without removing the download, turn off that model in Settings.

| Speech language | Optional model and offline import file | Example to try |
| --- | --- | --- |
| Hindi | [Hindi Whisper · 190 MB](https://github.com/Varun-SV/Murmur/releases/download/v0.4.0/ggml-hindi-small-q5_1.bin) | मुझे कल सुबह नौ बजे डॉक्टर को फ़ोन करना है। |
| Malayalam | [Malayalam Whisper · 539 MB](https://github.com/Varun-SV/Murmur/releases/download/v0.4.0/ggml-malayalam-medium-q5_0.bin) | നാളെ രാവിലെ ഒമ്പത് മണിക്ക് ഡോക്ടറെ വിളിക്കണം. |

Tap **Start listening**, wait for **Listening**, say a short sentence, pause and check **Transcripts**. Keep listening on until the result appears. Malayalam uses a larger model, so it can take a minute or longer on slower devices. Try a shorter phrase if the end is missing. Switching languages requires stopping first. The [language-specific models](https://huggingface.co/alexthe4566/indic-whisper-ggml/tree/79fb5eabc61418cb4d33d8fd826750b1285fdccd) work offline and need no sign-in.

Without the extra download, Base uses the selected language. It can get the script wrong or spell words in Latin letters. Even a correct transcript may not create a reminder. Spoken date and time recognition currently targets English.

## What to expect

- Murmur starts processing after about 1.2 seconds of quiet following speech. Long phrases are split at around 12 seconds. A 30-second buffer catches quieter clips. If inference falls behind, only the most recent 30 seconds of incoming audio are retained.
- If the meter stays flat, check Android microphone access, close other recording apps and try disconnecting a headset. If the meter moves but no words appear, speak again and tap **Transcribe now** right after the last word. This processes the current buffer without the Silero filter. Leave listening on while processing. Slow devices display the elapsed time.
- The rules cover English, Hindi, Spanish, French, Japanese, Malayalam and Bengali with varying coverage. Whisper can recognize additional languages. Automatic time parsing currently targets English.
- Try “Remind me in ten minutes to check the oven”, “I need to send the report by 5 PM” or “Don't forget to call Pat on Friday at noon”. A bare “tomorrow” means 9 AM local time. A weekday without a time uses midnight. A time of day without a date uses the next occurrence.
- A reminder without a recognized future time produces an immediate notification. Check the saved task and time, especially for indirect phrases. **Snooze 15m** changes the saved time. **Confirm** and **Dismiss** close the reminder and cancel its alert.
- Give Murmur **Alarms & reminders** access in Android settings for exact alarms. Without that access, Murmur requests inexact delivery and Android may delay the notification.

## Privacy and models

The Android APK uses Internet access only for model downloads you start. Downloads contact GitHub or Hugging Face and their file hosts over HTTPS. Murmur checks each file's size and SHA-256 before installing it in private storage. Stop listening before changing models.

Listening, transcription, scheduling and reminders work offline. There is no account or cloud speech service. Audio stays in memory. The app keeps up to 100 recent transcript entries in memory and lets you clear them. It stores extracted reminders, time, language, confidence and an optional session speaker label in local SQLite. New reminders do not store the full conversation. Android app backup is disabled. Notification text may be visible on the lock screen according to your device settings.

In **Settings**, use **Download** under **Speaker labels** for ECAPA-TDNN (42 MB) or **Gemma** for Gemma 3 1B (555 MB). Both are optional and turn on after installation. Gemma downloads directly from a [public third-party mirror](https://huggingface.co/nikhil2024/gemma3-1b-it-litert-mirror) without a login or token. Murmur pins the mirror revision and checks the original LiteRT Community file size and SHA-256 before installation. [Gemma terms](https://ai.google.dev/gemma/terms) apply. If the mirror is unavailable, you can still import a compatible local file. The APK and GitHub release do not include Gemma weights.

**Import** copies a local file into private app storage without broad file access. **Set path** is an advanced option for files already readable by the app. Android may restrict direct paths under `/sdcard/Download`.

| Optional feature | Compatible model | Behavior |
| --- | --- | --- |
| Silence filtering | Silero VAD v5/v6 ONNX with `input`, `state`, `sr` | Skips windows below the speech threshold |
| Speaker labels | ECAPA-TDNN ONNX with a float32 `waveform` input shaped `[1,samples]` or features shaped `[1,80,T]` and a 192-value output | Assigns one label per window. Overlapping voices are not separated. The registry resets on Stop. |
| Task refinement | Android MediaPipe Tasks GenAI compatible Gemma model | Loads on a dedicated worker after a rule match. Releases after 60 idle seconds. Requires additional RAM and storage. |

If an optional model is unavailable Murmur falls back to the remaining features. The **Reminders** and **Transcripts** screens show warnings for missing optional features. Use trusted model files compatible with the runtimes above.

## Build from source

For an x86_64 Android emulator, use the [native x86_64 APK](https://github.com/Varun-SV/Murmur/releases/download/v0.4.0/Murmur-0.4.0-x86_64.apk). Running the ARM64 APK through ARM translation on the Android 16 x86_64 emulator can crash while loading ONNX Runtime. Both architectures use identical models.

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
- `RuleEngine` loads `assets/patterns/reminder_patterns.json`. `TimeParser` interprets spoken times. The optional native MediaPipe worker refines matched tasks.
- Riverpod connects the screens to SQLite, Android AlarmManager and local notifications. The alarm callback looks up the current reminder by ID.

The [private PC transcription proposal](docs/private-pc.md) outlines a future opt-in mode. This release processes all speech on the phone.

The iOS files are an incomplete port and require a macOS/Xcode build and device validation. See [the engineering notes](CLAUDE.md) for platform contracts.

## License

[MIT](LICENSE) © 2026 Varun S V. See [model sources and license notices](MODEL-LICENSES.txt) for the separate downloads.
