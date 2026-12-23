# Private PC transcription proposal

Murmur 0.4.0 runs speech recognition on Android. This document outlines a future option. There is no server, pairing screen or audio upload in the current app.

## What the user would do

1. Start a companion service on a trusted PC. Download the model once and keep it loaded while the service runs. Start with [faster-whisper](https://github.com/SYSTRAN/faster-whisper) on one NVIDIA GPU. Compare multilingual large-v3 and turbo against the Hindi and Malayalam models using the same short test phrases, checking recognition errors and time to first transcript.
2. Put the PC and phone on the same private Tailscale network. Bind the service to loopback, then put [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve) in front of it for private HTTPS. Restrict access to the paired phone. Leave public sharing and router port forwarding off. For a home LAN, expose only a TLS endpoint on the private interface and verify its certificate during pairing.
3. Choose **Paired PC** in Murmur, scan a short-lived pairing code displayed on the PC, and confirm the PC name on the phone. Store the revocable device credential using Android Keystore. Check connectivity with a request containing no audio. Show the destination in the listening screen and notification.
4. Start listening. In this mode each completed speech clip would leave the phone for the paired PC. Switching back to **Phone only** or unpairing would stop transfers immediately. Phone-only processing remains the default.

## How a phrase would travel

- Android detects a pause and filters silence locally. It sends one bounded, in-memory mono 16 kHz PCM16 clip over authenticated HTTPS with a language choice and unique request ID. The PC never gets a continuous microphone stream.
- The PC authenticates the device, limits request size and concurrency, transcribes in the original language and returns the request ID, text and language. Disable request-body logging, temporary file buffering and transcript logging on the service and its proxy.
- The phone accepts one result per phrase. Speaker labels, reminder rules, local storage and notifications stay on Android. The PC needs no access to the reminder database.
- If the PC is offline, the user sees a fallback indicator. Try the same clip locally once if a phone model is installed. Otherwise show a clear error and discard the clip. Never queue recordings for a later upload. Stop cancels pending requests, releases the microphone and ignores late results.

## Checks before shipping

Test with the PC asleep, a revoked phone credential, an invalid certificate, Wi-Fi switching to mobile data and Stop during a request. Verify that timeouts cannot duplicate reminders, that the service and proxy leave no recordings on disk, and that Phone only makes zero speech requests. Review the privacy notice and get explicit consent before enabling off-device processing.
