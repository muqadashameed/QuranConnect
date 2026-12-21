import 'dart:typed_data';

import '../api/json_api_client.dart';
import 'recitation_api.dart';

/// Validate an imported recording before playback or upload. The backend
/// independently validates and strips metadata from the submitted WAV.
void validateImportedWav(Uint8List bytes) {
  const invalid = AuthException('Choose a valid mono 16-bit PCM WAV file.');
  if (bytes.length > maxRecitationBytes) {
    throw const AuthException('Choose a WAV file no larger than 6 MiB.');
  }
  if (bytes.length < 44) throw invalid;
  final header = ByteData.sublistView(bytes);
  int u16(int offset) => header.getUint16(offset, Endian.little);
  int u32(int offset) => header.getUint32(offset, Endian.little);
  bool tag(int offset, String value) {
    for (var index = 0; index < value.length; index++) {
      if (bytes[offset + index] != value.codeUnitAt(index)) return false;
    }
    return true;
  }

  if (!tag(0, 'RIFF') || !tag(8, 'WAVE')) throw invalid;
  final end = u32(4) + 8;
  if (end < 44 || end > bytes.length) throw invalid;
  int? rate;
  var offset = 12;
  while (offset + 8 <= end) {
    final length = u32(offset + 4);
    final start = offset + 8;
    final next = start + length;
    if (next > end) throw invalid;
    if (tag(offset, 'fmt ')) {
      if (rate != null || length < 16) throw invalid;
      final sampleRate = u32(start + 4);
      if (u16(start) != 1 || u16(start + 2) != 1 ||
          u16(start + 14) != 16 || u16(start + 12) != 2 ||
          sampleRate < 8000 || sampleRate > 48000 ||
          u32(start + 8) != sampleRate * 2) {
        throw const AuthException('Use mono 16-bit PCM WAV at 8–48 kHz.');
      }
      rate = sampleRate;
    } else if (tag(offset, 'data')) {
      final sampleRate = rate;
      if (sampleRate == null || length.isOdd) throw invalid;
      final frames = length ~/ 2;
      if (frames < sampleRate || frames > sampleRate * 60) {
        throw const AuthException('Choose a recording between 1 and 60 seconds.');
      }
      for (var index = start; index < next; index++) {
        if (bytes[index] != 0) return;
      }
      throw const AuthException('The recording is silent. Choose another file.');
    }
    offset = next + (length.isOdd ? 1 : 0);
  }
  throw invalid;
}
