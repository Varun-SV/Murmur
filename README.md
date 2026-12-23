# Murmur

Murmur listens for spoken reminders on Android. Say “Remind me to call the doctor tomorrow at 9 AM” and it can save a reminder and schedule a local notification. Speech recognition runs on your phone with [whisper.cpp](https://github.com/ggml-org/whisper.cpp).

## Try it on Android

[Download Murmur for Android ARM64](https://github.com/Varun-SV/Murmur/releases/download/v0.2.1/Murmur-0.2.1-arm64.apk) · [All release files and checksums](https://github.com/Varun-SV/Murmur/releases/tag/v0.2.1)

Use an ARM64 phone running Android 8.0 (API 26) or later. This test build uses a debug signing key.

1. Open the APK to install Murmur. If you have the earlier test build, choose **Update** to keep your reminders and models.
2. On **Reminders** or **Transcripts**, tap **Download models**. Keep Murmur open while it installs Whisper Base for speech recognition and Silero VAD to skip silence (about 150 MB total). Wait for **Ready to listen**.
3. Tap **Start listening** and allow microphone access and notifications. Say “Remind me to drink water in five minutes.” Leave listening on for at least 30 seconds plus processing time. Check **Transcripts** and **Reminders**.
4. Use **Stop listening** in Murmur or the microphone notification. Stopping discards unfinished audio. Removing the app from recent tasks also ends the session.

Only Whisper is required. If you have Whisper already, tap **Transcripts → Download Silero** to add silence filtering. **Settings** lets you download each model individually. Cancelling a download leaves previously installed models in place. Retry an interrupted download from the beginning.

For offline setup, copy [ggml-base.bin (148 MB)](https://github.com/Varun-SV/Murmur/releases/download/v0.2.0/ggml-base.bin) and optionally [silero_vad.onnx (2.3 MB)](https://github.com/Varun-SV/Murmur/releases/download/v0.2.0/silero_vad.onnx) to the phone. Tap **Import Whisper** and select the first file. For the second, choose **Settings → Silero VAD → Import**.

You can switch apps while listening. Keep the listening notification enabled. Android can end a session if it reclaims the app process. Opening the app or rebooting the phone does not turn the microphone back on.

## What to expect

- Processing runs in 30-second windows. Each window can contain several sentences. An utterance split across windows can be missed. If inference falls behind, the buffer retains the most recent 30 seconds.
- The rules cover English, Hindi, Spanish, French, Japanese, Malayalam and Bengali with varying coverage. Whisper can recognize additional languages. Automatic time parsing currently targets English.
- Try “Remind me in ten minutes to check the oven”, “I need to send the report by 5 PM” or “Don't forget to call Pat on Friday at noon”. A bare “tomorrow” means 9 AM local time. A weekday without a time uses midnight. A time of day without a date uses the next occurrence.
- A reminder without a recognized future time produces an immediate notification. Check the saved task and time, especially for indirect phrases. **Snooze 15m** changes the saved time. **Confirm** and **Dismiss** close the reminder and cancel its alert.
- Give Murmur **Alarms & reminders** access in Android settings for exact alarms. Without that access, Murmur requests inexact delivery and Android may delay the notification.

## Privacy and models

The Android APK uses Internet access only for model downloads you start. A download contacts GitHub and its file host over HTTPS. Murmur checks each file's size and SHA-256 before installing it in private storage. Stop listening before changing models.

Listening, transcription, scheduling and reminders work offline. There is no account or cloud speech service. Audio stays in memory. The app keeps up to 100 recent transcript entries in memory and lets you clear them. It stores extracted reminders, time, language, confidence and an optional session speaker label in local SQLite. New reminders do not store the full conversation. Android app backup is disabled. Notification text may be visible on the lock screen according to your device settings.

Model import copies a local file into private app storage without broad file access. Use **Replace** to change a model. **Set path** is an advanced option for files already readable by the app. Android may restrict direct paths under `/sdcard/Download`. Optional features turn on when their models are installed. Speaker labels and Gemma require separately supplied compatible files.

| Optional feature | Compatible model | Behavior |
| --- | --- | --- |
| Silence filtering | Silero VAD v5/v6 ONNX with `input`, `state`, `sr` | Skips windows below the speech threshold |
| Speaker labels | ECAPA-TDNN ONNX with one float32 input shaped `[1,80,T]` and a 192-value output | Assigns one label per window. Overlapping voices are not separated. The registry resets on Stop. |
| Task refinement | Android MediaPipe Tasks GenAI compatible Gemma model | Loads on a dedicated worker after a rule match. Releases after 60 idle seconds. Requires additional RAM and storage. |

If an optional model is unavailable Murmur falls back to the remaining features. The **Reminders** and **Transcripts** screens show warnings for missing optional features. Use trusted model files compatible with the runtimes above.

## Build from source

For an x86_64 Android emulator, use the [native x86_64 APK](https://github.com/Varun-SV/Murmur/releases/download/v0.2.1/Murmur-0.2.1-x86_64.apk). Running the ARM64 APK through ARM translation on the Android 16 x86_64 emulator can crash while loading ONNX Runtime. Both architectures use identical models pinned to the v0.2.0 release.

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

The iOS files are an incomplete port and require a macOS/Xcode build and device validation. See [the engineering notes](CLAUDE.md) for platform contracts.

## License

[MIT](LICENSE) © 2026 Varun S V. See [model sources and license notices](MODEL-LICENSES.txt) for the separate downloads.
