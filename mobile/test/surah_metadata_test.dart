import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/recitation/surah_metadata.dart';
import 'fakes/fake_recitation.dart';

void main() {
  test('All 114 chapters have a name and canonical ayah count', () {
    expect(surahNames.length, 114);
    expect(surahAyahCounts.length, 114);
    expect(surahAyahCounts.reduce((a, b) => a + b), 6236);
    expect(surahName(1), 'Al-Fatihah');
    expect(surahName(2), 'Al-Baqarah');
    expect(surahName(112), 'Al-Ikhlas');
    expect(surahName(114), 'An-Nas');
    expect(verseFixture.displayLabel, 'Al-Fatihah (1) · Ayah 1');
  });
}
