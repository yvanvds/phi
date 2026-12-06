import 'dart:math' as math;
import 'dart:typed_data';

/// A mono 16-bit PCM WAV of a 440 Hz sine at half scale, [seconds] long at
/// [sampleRate] — a sample the real engine's sampler can load and sound.
Uint8List sineWav({required double seconds, required int sampleRate}) {
  final frames = (seconds * sampleRate).round();
  final data = ByteData(44 + frames * 2);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, 36 + frames * 2, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little) // PCM
    ..setUint16(22, 1, Endian.little) // mono
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, frames * 2, Endian.little);
  for (var i = 0; i < frames; i++) {
    final v = math.sin(2 * math.pi * 440 * i / sampleRate) * 0.5 * 32767;
    data.setInt16(44 + i * 2, v.round(), Endian.little);
  }
  return data.buffer.asUint8List();
}
