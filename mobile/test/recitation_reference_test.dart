import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/recitation/recitation_reference.dart';

void main() {
  test('Reference URL identifies exactly one indexed ayah', () {
    expect(referenceRecitationUri(1, 1).toString(),
      'https://everyayah.com/data/Alafasy_128kbps/001001.mp3');
    expect(referenceRecitationUri(2, 255).path,
      '/data/Alafasy_128kbps/002255.mp3');
    expect(referenceRecitationUri(114, 6).path,
      '/data/Alafasy_128kbps/114006.mp3');
  });

  test('Reference URL refuses out-of-range surahs and ayahs', () {
    for (final pair in [(0, 1), (115, 1), (1, 0), (1, 8), (114, 7)]) {
      expect(() => referenceRecitationUri(pair.$1, pair.$2), throwsFormatException);
    }
  });
}
