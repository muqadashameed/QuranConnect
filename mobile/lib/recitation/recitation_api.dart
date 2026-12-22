import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../api/json_api_client.dart';
import 'surah_metadata.dart';
import 'recitation_progress_api.dart';

const maxRecitationBytes = 6 * 1024 * 1024;
const maxPassageAyahs = 10;

enum RecitationFormat {
  wav('wav', 'audio/wav'),
  mp3('mp3', 'audio/mpeg'),
  m4a('m4a', 'audio/mp4');

  const RecitationFormat(this.extension, this.mimeType);
  final String extension, mimeType;

  static RecitationFormat? fromExtension(String? extension) =>
      switch (extension?.toLowerCase()) {
        'wav' => wav,
        'mp3' => mp3,
        'm4a' => m4a,
        _ => null,
      };
}

class RecitationClip {
  const RecitationClip(this.bytes, this.format);
  final Uint8List bytes;
  final RecitationFormat format;
}

class RecitationVerse {
  const RecitationVerse({required this.surah, required this.ayah,
    required this.reference, required this.arabic, required this.excerpt, this.endAyah});

  factory RecitationVerse.fromJson(Map<String, dynamic> json) {
    final surah = json['surah'] as int;
    final ayah = json['ayah'] as int;
    final endAyah = json['end_ayah'] as int?;
    final reference = json['reference'] as String;
    final arabic = json['arabic'] as String;
    final excerpt = json['excerpt'] as String;
    if (surah < 1 || surah > 114 || ayah < 1 || ayah > 286 ||
        (endAyah != null && (endAyah <= ayah || endAyah >= ayah + maxPassageAyahs ||
          endAyah > surahAyahCounts[surah - 1])) ||
        reference != (endAyah == null ? 'Quran $surah:$ayah' : 'Quran $surah:$ayah-$endAyah') ||
        arabic.trim().isEmpty ||
        excerpt.trim().isEmpty) {
      throw const FormatException('Invalid verse');
    }
    return RecitationVerse(surah: surah, ayah: ayah, reference: reference,
      arabic: arabic, excerpt: excerpt, endAyah: endAyah);
  }

  final int surah, ayah;
  final int? endAyah;
  int get lastAyah => endAyah ?? ayah;
  String get ayahRange => endAyah == null ? '$ayah' : '$ayah–$endAyah';
  final String reference, arabic, excerpt;

  String get chapterName => surahName(surah);
  String get displayLabel => '$chapterName ($surah) · ${endAyah == null ? 'Ayah' : 'Ayahs'} $ayahRange';
}

enum WordMatch { correct, wrong, missing, extra }

class RecitationWord {
  const RecitationWord({required this.expected, required this.heard, required this.match});
  factory RecitationWord.fromJson(Map<String, dynamic> json) {
    final expected = json['expected'] as String?;
    final heard = json['heard'] as String?;
    final match = switch (json['status']) {
      'correct' => WordMatch.correct,
      'wrong' => WordMatch.wrong,
      'missing' => WordMatch.missing,
      'extra' => WordMatch.extra,
      _ => throw const FormatException('Unknown word status'),
    };
    if ((expected != null && expected.trim().isEmpty) ||
        (heard != null && heard.trim().isEmpty) ||
        ((expected == null) != (match == WordMatch.extra)) ||
        ((heard == null) != (match == WordMatch.missing))) {
      throw const FormatException('Invalid alignment');
    }
    return RecitationWord(expected: expected, heard: heard, match: match);
  }
  final String? expected, heard;
  final WordMatch match;
}

class RecitationResult {
  const RecitationResult({required this.verse, required this.transcript,
    required this.wordMatchPercent, required this.words, required this.disclaimer, this.historyToken});

  factory RecitationResult.fromJson(Map<String, dynamic> json) {
    final status = json['status'] as String;
    final verse = RecitationVerse.fromJson(json['verse'] as Map<String, dynamic>);
    final transcript = json['transcript'] as String;
    final score = json['word_match_percent'] as int?;
    final words = (json['words'] as List<dynamic>)
        .map((item) => RecitationWord.fromJson(item as Map<String, dynamic>)).toList();
    final disclaimer = json['disclaimer'] as String;
    final historyToken = json['history_token'] as String?;
    if (disclaimer.trim().isEmpty || transcript.length > 4000 || words.length > 600 ||
        (historyToken != null && (historyToken.trim().isEmpty ||
          historyToken.length > maxHistoryTokenLength || status != 'analyzed')) ||
        !const {'analyzed', 'no_transcript'}.contains(status) ||
        (status == 'analyzed' && (score == null || score < 0 || score > 100 ||
          words.isEmpty || transcript.trim().isEmpty)) ||
        (status == 'no_transcript' && (score != null || words.isNotEmpty))) {
      throw const FormatException('Invalid recitation result');
    }
    return RecitationResult(verse: verse, transcript: transcript,
      wordMatchPercent: score, words: List.unmodifiable(words), disclaimer: disclaimer,
      historyToken: historyToken);
  }
  final RecitationVerse verse;
  final String transcript, disclaimer;
  final int? wordMatchPercent;
  final List<RecitationWord> words;
  final String? historyToken;
}

class RecitationDetection {
  const RecitationDetection({required this.status, required this.transcript,
    required this.candidates, required this.moreCandidates, required this.token});

  factory RecitationDetection.fromJson(Map<String, dynamic> json) {
    final status = json['status'] as String;
    final transcript = json['transcript'] as String;
    final token = json['detection_token'] as String;
    final more = json['more_candidates'] as bool;
    final candidates = (json['candidates'] as List<dynamic>)
        .map((item) => RecitationVerse.fromJson(item as Map<String, dynamic>)).toList();
    if (!const {'matches', 'no_match', 'no_transcript'}.contains(status) ||
        transcript.length > 4000 || token.isEmpty || token.length > 32000 ||
        candidates.length > 5 || (status == 'matches') != candidates.isNotEmpty ||
        (more && candidates.length != 5) ||
        candidates.map((verse) => verse.reference).toSet().length != candidates.length) {
      throw const FormatException('Invalid verse detection response');
    }
    return RecitationDetection(status: status, transcript: transcript,
      candidates: List.unmodifiable(candidates), moreCandidates: more, token: token);
  }
  final String status, transcript, token;
  final List<RecitationVerse> candidates;
  final bool moreCandidates;
}

abstract interface class RecitationApi implements RecitationProgressApi {
  Future<RecitationVerse> getVerse(String token, int surah, int ayah);
  Future<RecitationResult> analyze(String token, RecitationVerse verse,
    Uint8List audioBytes, {required bool consent, RecitationFormat format = RecitationFormat.wav});
  Future<RecitationDetection> detect(String token, Uint8List audioBytes,
    {required bool consent, RecitationFormat format = RecitationFormat.wav});
  Future<RecitationResult> confirm(String token, RecitationDetection detection,
    RecitationVerse verse);
}

class DjangoRecitationApi implements RecitationApi {
  const DjangoRecitationApi({this.baseUrl, this.transport = JsonApiClient.ioTransport,
    this.byteTransport = _audioTransport});
  final String? baseUrl;
  final AuthTransport transport;
  final ByteTransport byteTransport;

  static Future<AuthResponse> _audioTransport(
    String method, Uri uri, Map<String, String> headers, List<int> bytes,
  ) => JsonApiClient.ioBytesTransport(method, uri, headers, bytes,
    timeout: const Duration(seconds: 60));

  JsonApiClient get _client => JsonApiClient(baseUrl: baseUrl, transport: transport,
    requestTimeout: const Duration(seconds: 65));

  DjangoRecitationProgressApi get _progress =>
      DjangoRecitationProgressApi(baseUrl: baseUrl, transport: transport);

  @override
  Future<RecitationAttempt> saveHistory(String token, String historyToken) =>
      _progress.saveHistory(token, historyToken);

  @override
  Future<RecitationHistoryPage> listHistory(String token,
      {int limit = 20, int offset = 0, int? surah}) =>
      _progress.listHistory(token, limit: limit, offset: offset, surah: surah);

  @override
  Future<RecitationProgressSummary> getProgress(String token, {String timezone = 'UTC'}) =>
      _progress.getProgress(token, timezone: timezone);

  @override
  Future<void> deleteHistory(String token, String attemptId) =>
      _progress.deleteHistory(token, attemptId);

  void _validateSelector(int surah, int ayah) {
    if (surah < 1 || surah > 114 || ayah < 1 || ayah > 286) {
      throw const AuthException('Enter a surah from 1–114 and an ayah from 1–286.');
    }
  }

  T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw const AuthException('The server returned an invalid recitation response.');
    } on TypeError {
      throw const AuthException('The server returned an invalid recitation response.');
    }
  }

  @override
  Future<RecitationVerse> getVerse(String token, int surah, int ayah) async {
    _validateSelector(surah, ayah);
    final data = await _client.request('GET', '../recitation/verse/?surah=$surah&ayah=$ayah',
      expectedStatus: 200, token: token);
    return _parse(() {
      final verse = RecitationVerse.fromJson(data);
      if (verse.surah != surah || verse.ayah != ayah || verse.endAyah != null) {
        throw const FormatException('Unexpected verse');
      }
      return verse;
    });
  }

  Future<Map<String, dynamic>> _upload(String endpoint, String token,
      Uint8List audioBytes, {required bool consent, required RecitationFormat format,
      Map<String, String> selectors = const {}}) async {
    if (!consent) {
      throw const AuthException('Consent is required before uploading your recording.');
    }
    if (audioBytes.isEmpty || audioBytes.length > maxRecitationBytes ||
        (format == RecitationFormat.wav && audioBytes.length <= 44)) {
      throw const AuthException('Choose a non-empty WAV, MP3 or M4A recording up to 6 MiB.');
    }
    final random = Random.secure();
    final suffix = List.generate(24, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final boundary = 'quranconnect-$suffix';
    final body = BytesBuilder(copy: false);
    void append(String value) => body.add(utf8.encode(value));
    final fields = {...selectors, 'consent': 'true'};
    for (final field in fields.entries) {
      append('--$boundary\r\nContent-Disposition: form-data; name="${field.key}"\r\n\r\n${field.value}\r\n');
    }
    append('--$boundary\r\nContent-Disposition: form-data; name="audio_file"; filename="recitation.${format.extension}"\r\n'
      'Content-Type: ${format.mimeType}\r\n\r\n');
    body.add(audioBytes);
    append('\r\n--$boundary--\r\n');
    return _client.requestMultipart(endpoint, token: token,
      boundary: boundary, bytes: body.takeBytes(), byteTransport: byteTransport, expectedStatus: 200);
  }

  RecitationResult _checkedResult(Map<String, dynamic> data, RecitationVerse verse) => _parse(() {
    final result = RecitationResult.fromJson(data);
    if (result.verse.surah != verse.surah || result.verse.ayah != verse.ayah ||
        result.verse.endAyah != verse.endAyah || result.verse.arabic != verse.arabic) {
      throw const FormatException('Unexpected result verse');
    }
    return result;
  });

  @override
  Future<RecitationResult> analyze(String token, RecitationVerse verse,
      Uint8List audioBytes, {required bool consent, RecitationFormat format = RecitationFormat.wav}) async {
    _validateSelector(verse.surah, verse.ayah);
    final data = await _upload('../recitation/analyze/', token, audioBytes,
      consent: consent, format: format, selectors: {
        'surah': verse.surah.toString(), 'ayah': verse.ayah.toString(),
      });
    return _checkedResult(data, verse);
  }

  @override
  Future<RecitationDetection> detect(String token, Uint8List audioBytes,
      {required bool consent, RecitationFormat format = RecitationFormat.wav}) async {
    final data = await _upload('../recitation/detect/', token, audioBytes,
      consent: consent, format: format);
    return _parse(() => RecitationDetection.fromJson(data));
  }

  @override
  Future<RecitationResult> confirm(String token, RecitationDetection detection, RecitationVerse verse) async {
    _validateSelector(verse.surah, verse.ayah);
    final data = await _client.request('POST', '../recitation/confirm/', expectedStatus: 200,
      token: token, data: {
        'detection_token': detection.token, 'surah': verse.surah, 'ayah': verse.ayah,
        'end_ayah': ?verse.endAyah,
      });
    final result = _checkedResult(data, verse);
    if (result.transcript != detection.transcript) {
      throw const AuthException('The server returned an invalid recitation response.');
    }
    return result;
  }
}

