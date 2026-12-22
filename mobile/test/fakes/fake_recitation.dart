import 'dart:async';
import 'dart:typed_data';

import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/recitation/recitation_api.dart';
import 'package:quranconnect/recitation/recitation_audio.dart';
import 'fake_recitation_progress.dart';

// Synthetic text, not a claim about scripture.
const verseFixture = RecitationVerse(surah: 1, ayah: 1, reference: 'Quran 1:1',
  arabic: 'كتاب علم', excerpt: 'Fixture excerpt');
const resultFixture = RecitationResult(verse: verseFixture, transcript: 'كتاب نور',
  wordMatchPercent: 50, words: [
    RecitationWord(expected: 'كتاب', heard: 'كتاب', match: WordMatch.correct),
    RecitationWord(expected: 'علم', heard: 'نور', match: WordMatch.wrong),
  ], disclaimer: 'Recognized wording only; not Tajweed pronunciation assessment.');
const noTranscriptFixture = RecitationResult(verse: verseFixture, transcript: '',
  wordMatchPercent: null, words: [], disclaimer: 'Recognized wording only.');

const detectionFixture = RecitationDetection(status: 'matches', transcript: 'كتاب نور',
  candidates: [verseFixture], moreCandidates: false, token: 'signed-detection');
const unmatchedFixture = RecitationDetection(status: 'no_match', transcript: 'كتاب نور',
  candidates: [], moreCandidates: false, token: 'signed-detection');

class FakeRecitationApi extends FakeRecitationProgressApi implements RecitationApi {
  String? lastToken;
  int? lastSurah, lastAyah, lastEndAyah;
  int loads = 0, uploads = 0, detects = 0, confirms = 0;
  bool? lastConsent;
  Uint8List? lastBytes;
  RecitationFormat? lastFormat;
  AuthException? loadError, uploadError, detectError, confirmError;
  RecitationDetection detection = detectionFixture;
  String? lastDetectionToken;
  RecitationResult result = resultFixture;
  Completer<RecitationResult>? gate;
  Completer<RecitationDetection>? detectionGate;
  @override
  Future<RecitationVerse> getVerse(String token, int surah, int ayah) async {
    loads++;
    lastToken = token;
    lastSurah = surah;
    lastAyah = ayah;
    if (loadError case final error?) throw error;
    return verseFixture;
  }
  @override
  Future<RecitationResult> analyze(String token, RecitationVerse verse,
      Uint8List audioBytes, {required bool consent, RecitationFormat format = RecitationFormat.wav}) async {
    uploads++;
    lastToken = token;
    lastConsent = consent;
    lastBytes = audioBytes;
    lastFormat = format;
    if (uploadError case final error?) throw error;
    final pending = gate;
    return pending == null ? result : await pending.future;
  }
  @override
  Future<RecitationDetection> detect(String token, Uint8List audioBytes,
      {required bool consent, RecitationFormat format = RecitationFormat.wav}) async {
    detects++;
    lastToken = token;
    lastConsent = consent;
    lastBytes = audioBytes;
    lastFormat = format;
    if (detectError case final error?) throw error;
    final pending = detectionGate;
    return pending == null ? detection : await pending.future;
  }

  @override
  Future<RecitationResult> confirm(String token, RecitationDetection detection,
      RecitationVerse verse) async {
    confirms++;
    lastToken = token;
    lastDetectionToken = detection.token;
    lastSurah = verse.surah;
    lastAyah = verse.ayah;
    lastEndAyah = verse.endAyah;
    if (confirmError case final error?) throw error;
    return result;
  }
}

class FakeRecitationAudio implements RecitationAudio {
  final bytes = Uint8List(128);
  int starts = 0, stops = 0, plays = 0, playbackStops = 0, discards = 0, disposals = 0;
  AuthException? startError, importError, referenceError;
  int referencePlays = 0;
  int? referenceSurah, referenceAyah;
  Uint8List? importedBytes;
  RecitationFormat importedFormat = RecitationFormat.wav;
  int imports = 0;
  void Function()? completePlayback;
  @override
  Future<void> start() async {
    starts++;
    if (startError case final error?) throw error;
  }
  @override
  Future<Uint8List> stop() async {
    stops++;
    return bytes;
  }
  @override
  Future<RecitationClip?> importRecording() async {
    imports++;
    if (importError case final error?) throw error;
    final bytes = importedBytes;
    return bytes == null ? null : RecitationClip(bytes, importedFormat);
  }
  @override
  Future<void> play(void Function() onComplete) async {
    plays++;
    completePlayback = onComplete;
  }
  @override
  Future<void> playReference(int surah, int ayah, void Function() onComplete) async {
    referencePlays++;
    referenceSurah = surah;
    referenceAyah = ayah;
    if (referenceError case final error?) throw error;
    completePlayback = onComplete;
  }
  @override
  Future<void> stopPlayback() async {
    playbackStops++;
    completePlayback = null;
  }
  @override
  Future<void> discard() async {
    discards++;
    completePlayback = null;
  }
  @override
  Future<void> dispose() async {
    disposals++;
    completePlayback = null;
  }
}

