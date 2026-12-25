import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

// ── Opaque native type ──────────────────────────────────────────────────────

final class WhisperContext extends Opaque {}

// ── Native typedef pairs (C types on the left, Dart types on the right) ────

typedef _InitNative = Pointer<WhisperContext> Function(Pointer<Utf8> modelPath);
typedef WhisperInit = Pointer<WhisperContext> Function(Pointer<Utf8> modelPath);

typedef _FreeNative = Void Function(Pointer<WhisperContext> ctx);
typedef WhisperFree = void Function(Pointer<WhisperContext> ctx);
typedef _PackNative =
    Int32 Function(Pointer<WhisperContext>, Pointer<Utf8>, Pointer<Utf8>);
typedef WhisperSetPack =
    int Function(Pointer<WhisperContext>, Pointer<Utf8>, Pointer<Utf8>);
typedef _LanguageNative =
    Int32 Function(Pointer<WhisperContext>, Pointer<Utf8>, Int32);
typedef WhisperSetLanguage =
    int Function(Pointer<WhisperContext>, Pointer<Utf8>, int);

typedef _TranscribeNative =
    Int32 Function(
      Pointer<WhisperContext> ctx,
      Pointer<Float> pcmF32,
      Int32 nSamples,
      Pointer<Utf8> outText,
      Pointer<Utf8> outLang,
      Pointer<Float> outConfidence,
    );
typedef WhisperTranscribe =
    int Function(
      Pointer<WhisperContext> ctx,
      Pointer<Float> pcmF32,
      int nSamples,
      Pointer<Utf8> outText,
      Pointer<Utf8> outLang,
      Pointer<Float> outConfidence,
    );

// ── Public API ───────────────────────────────────────────────────────────────

/// Lazily-loaded Dart bindings for the native Whisper bridge library.
///
/// These are hand-written to match whisper_bridge.h exactly.
/// Regenerate with ffigen if the C API changes:
///   dart run ffigen --config ffigen.yaml
///
/// Throws [ArgumentError] on platforms where the library is unavailable.
/// [WhisperService.initialize] catches this and converts it to [Err].
class WhisperFfi {
  WhisperFfi._() {
    final lib = DynamicLibrary.open(
      Platform.isIOS ? 'libmurmur_bridge.dylib' : 'libmurmur_bridge.so',
    );
    init = lib.lookupFunction<_InitNative, WhisperInit>('whisper_bridge_init');
    free = lib.lookupFunction<_FreeNative, WhisperFree>('whisper_bridge_free');
    setPack = lib.lookupFunction<_PackNative, WhisperSetPack>(
      'whisper_bridge_set_pack',
    );
    setLanguage = lib.lookupFunction<_LanguageNative, WhisperSetLanguage>(
      'whisper_bridge_set_language',
    );
    transcribe = lib.lookupFunction<_TranscribeNative, WhisperTranscribe>(
      'whisper_bridge_transcribe',
    );
  }

  static WhisperFfi? _instance;

  /// Returns the process-wide singleton. Throws if the native library cannot be loaded.
  static WhisperFfi get instance => _instance ??= WhisperFfi._();

  late final WhisperInit init;
  late final WhisperFree free;
  late final WhisperSetPack setPack;
  late final WhisperSetLanguage setLanguage;
  late final WhisperTranscribe transcribe;
}
