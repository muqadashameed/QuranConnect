import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/recitation/imported_wav.dart';

Uint8List wav({int rate = 8000, int seconds = 1, int channels = 1,
    int bits = 16, bool silent = false}) {
  final dataSize = rate * seconds * channels * (bits ~/ 8);
  final bytes = Uint8List(44 + dataSize);
  final header = ByteData.sublistView(bytes);
  void tag(int offset, String value) =>
      bytes.setRange(offset, offset + value.length, value.codeUnits);
  tag(0, 'RIFF');
  header.setUint32(4, bytes.length - 8, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, channels, Endian.little);
  header.setUint32(24, rate, Endian.little);
  header.setUint32(28, rate * channels * (bits ~/ 8), Endian.little);
  header.setUint16(32, channels * (bits ~/ 8), Endian.little);
  header.setUint16(34, bits, Endian.little);
  tag(36, 'data');
  header.setUint32(40, dataSize, Endian.little);
  if (!silent && dataSize > 0) bytes[44] = 1;
  return bytes;
}

void main() {
  final invalid = throwsA(isA<AuthException>());

  test('Accepts non-silent standard PCM WAV including duration boundaries', () {
    expect(() => validateImportedWav(wav()), returnsNormally);
    expect(() => validateImportedWav(wav(rate: 48000, seconds: 60)), returnsNormally);
  });

  test('Rejects non-WAV and truncated RIFF data', () {
    expect(() => validateImportedWav(Uint8List(100)), invalid);
    final truncated = Uint8List.fromList(wav().sublist(0, 100));
    expect(() => validateImportedWav(truncated), invalid);
  });

  test('Rejects incompatible PCM parameters', () {
    expect(() => validateImportedWav(wav(channels: 2)), invalid);
    expect(() => validateImportedWav(wav(bits: 8)), invalid);
    expect(() => validateImportedWav(wav(rate: 4000)), invalid);
    final encoded = wav();
    ByteData.sublistView(encoded).setUint16(20, 3, Endian.little);
    expect(() => validateImportedWav(encoded), invalid);
  });

  test('Rejects empty, silent and overlong recordings', () {
    expect(() => validateImportedWav(wav(seconds: 0)), invalid);
    expect(() => validateImportedWav(wav(silent: true)), invalid);
    expect(() => validateImportedWav(wav(seconds: 61)), invalid);
    expect(() => validateImportedWav(Uint8List(6 * 1024 * 1024 + 1)), invalid);
  });
}
