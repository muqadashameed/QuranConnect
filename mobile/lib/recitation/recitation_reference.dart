import 'surah_metadata.dart';

const referenceReciter = 'Mishary Rashid Alafasy';

/// The fixed public per-ayah recording directory; no learner data or API token
/// is included. See https://everyayah.com/recitations_ayat.html.
Uri referenceRecitationUri(int surah, int ayah) {
  if (surah < 1 || surah > surahAyahCounts.length ||
      ayah < 1 || ayah > surahAyahCounts[surah - 1]) {
    throw const FormatException('Unknown Quran reference');
  }
  final chapter = surah.toString().padLeft(3, '0');
  final verse = ayah.toString().padLeft(3, '0');
  return Uri.https('everyayah.com', '/data/Alafasy_128kbps/$chapter$verse.mp3');
}
