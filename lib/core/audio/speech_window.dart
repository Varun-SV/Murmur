import 'dart:math' as math;
import 'dart:typed_data';

/// Tracks pauses on mono 16 kHz PCM16. This only decides when to send a
/// clip to the speech worker. Silero still decides whether it contains speech.
class SpeechWindow {
  static const rate = 16000;
  static const _pause = rate * 6 ~/ 5;
  static const _preRoll = rate ~/ 2;
  static const _postRoll = rate ~/ 3;
  static const _minimumVoice = rate ~/ 4;
  static const _maxPhrase = rate * 12;

  int _length = 0;
  int? _first;
  int _last = 0;
  int _voiced = 0;
  double _floor = 32;
  double level = 0;
  int flatSamples = 0;

  bool get hasSound => _first != null;
  bool get ready =>
      _length >= 30 * rate ||
      (hasSound &&
          (_length - _first! >= _maxPhrase ||
              (_voiced >= _minimumVoice && _length - _last >= _pause)));

  void add(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length.isOdd) return;
    final samples = ByteData.sublistView(bytes);
    var peak = 0;
    var power = 0;
    for (var i = 0; i < bytes.length; i += 2) {
      final v = samples.getInt16(i, Endian.little);
      power += v * v;
      peak = math.max(peak, v.abs());
    }
    final n = bytes.length ~/ 2;
    final rms = math.sqrt(power / n);
    flatSamples = peak <= 1 ? flatSamples + n : 0;
    level = (math.log(1 + rms / 32) / 5).clamp(0.0, 1.0);
    final voiced = rms >= math.max(48, _floor * 2.5);
    // Adapt to room noise slowly. Never adapt all the way up to loud speech.
    final weight = rms < _floor ? 0.35 : (voiced ? 0.003 : 0.12);
    _floor += (math.min(rms, 300) - _floor) * weight;
    if (voiced) {
      _first ??= _length;
      _last = _length + n;
      _voiced += n;
    } else if (_voiced < _minimumVoice && _length - _last >= _pause) {
      _first = null;
      _voiced = 0;
    }
    _length += n;
  }

  /// Remove long periods of quiet before and after an utterance. Retain
  /// context around both edges so low-energy consonants are not clipped.
  Int16List finish(Int16List pcm) {
    final oldest = _length - pcm.length;
    final start = ((_first ?? 0) - oldest - _preRoll).clamp(0, pcm.length);
    final end = (_last - oldest + _postRoll).clamp(0, pcm.length);
    final trim = _first != null && _voiced >= _minimumVoice && end > start;
    _length = _voiced = _last = 0;
    _first = null;
    return trim ? pcm.sublist(start, end) : pcm;
  }

  void reset() {
    _length = _voiced = _last = flatSamples = 0;
    _first = null;
    level = 0;
    _floor = 32;
  }
}
