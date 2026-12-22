import '../api/json_api_client.dart';
import 'surah_metadata.dart';

final _attemptIdPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
const maxHistoryTokenLength = 64000;

int _nonnegative(Object? value) {
  if (value is! int || value < 0) {
    throw const FormatException('Invalid progress count');
  }
  return value;
}

int _score(Object? value) {
  final score = _nonnegative(value);
  if (score > 100) throw const FormatException('Invalid score');
  return score;
}

double? _average(Object? value) {
  if (value == null) return null;
  if (value is! num || !value.isFinite || value < 0 || value > 100) {
    throw const FormatException('Invalid average score');
  }
  return value.toDouble();
}

DateTime _timestamp(Object? value) {
  if (value is! String ||
      !RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(value)) {
    throw const FormatException('Invalid practice timestamp');
  }
  return DateTime.parse(value).toUtc();
}

DateTime _date(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw const FormatException('Invalid progress date');
  }
  final date = DateTime.parse('${value}T00:00:00Z');
  if (date.toIso8601String().substring(0, 10) != value) {
    throw const FormatException('Invalid progress date');
  }
  return date;
}

class RecitationReviewWord {
  const RecitationReviewWord({
    required this.word,
    required this.missingCount,
    required this.differentCount,
  });

  factory RecitationReviewWord.fromJson(Map<String, dynamic> json) {
    final word = json['word'] as String;
    final missing = _nonnegative(json['missing_count']);
    final different = _nonnegative(json['different_count']);
    if (word.trim().isEmpty || word.length > 500 || missing + different == 0) {
      throw const FormatException('Invalid review word');
    }
    return RecitationReviewWord(
      word: word, missingCount: missing, differentCount: different,
    );
  }

  final String word;
  final int missingCount, differentCount;
}

List<RecitationReviewWord> _reviewWords(Object? value, int maximum) {
  final rows = value as List<dynamic>;
  if (rows.length > maximum) {
    throw const FormatException('Too many review words');
  }
  final words = rows.map((row) =>
    RecitationReviewWord.fromJson(row as Map<String, dynamic>)).toList();
  if (words.map((word) => word.word).toSet().length != words.length) {
    throw const FormatException('Duplicate review words');
  }
  return List.unmodifiable(words);
}

class RecitationAttempt {
  const RecitationAttempt({
    required this.id,
    required this.source,
    required this.surah,
    required this.ayah,
    required this.endAyah,
    required this.wordMatchPercent,
    required this.correctCount,
    required this.differentCount,
    required this.missingCount,
    required this.extraCount,
    required this.reviewWords,
    required this.practicedAt,
    required this.savedAt,
  });

  factory RecitationAttempt.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final source = json['source'] as String;
    final surah = json['surah'] as int;
    final ayah = json['ayah'] as int;
    final endAyah = json['end_ayah'] as int;
    final score = _score(json['word_match_percent']);
    final correct = _nonnegative(json['correct_count']);
    final different = _nonnegative(json['different_count']);
    final missing = _nonnegative(json['missing_count']);
    final extra = _nonnegative(json['extra_count']);
    final expected = correct + different + missing;
    final heard = correct + different + extra;
    final review = _reviewWords(json['review_words'], 300);
    final practiced = _timestamp(json['practiced_at']);
    final saved = _timestamp(json['saved_at']);
    if (!_attemptIdPattern.hasMatch(id) ||
        !const {'manual', 'automatic'}.contains(source) ||
        surah < 1 || surah > 114 || ayah < 1 || endAyah < ayah ||
        endAyah >= ayah + 10 || endAyah > surahAyahCounts[surah - 1] ||
        expected < 1 || expected > 300 || heard < 1 || heard > 300 ||
        review.fold<int>(0, (sum, word) => sum + word.missingCount) != missing ||
        review.fold<int>(0, (sum, word) => sum + word.differentCount) != different ||
        json['reference'] != 'Quran $surah:$ayah${ayah == endAyah ? '' : '-$endAyah'}') {
      throw const FormatException('Invalid practice attempt');
    }
    return RecitationAttempt(
      id: id, source: source, surah: surah, ayah: ayah, endAyah: endAyah,
      wordMatchPercent: score, correctCount: correct, differentCount: different,
      missingCount: missing, extraCount: extra, reviewWords: review,
      practicedAt: practiced, savedAt: saved,
    );
  }

  final String id, source;
  final int surah, ayah, endAyah, wordMatchPercent;
  final int correctCount, differentCount, missingCount, extraCount;
  final List<RecitationReviewWord> reviewWords;
  final DateTime practicedAt, savedAt;

  bool get isPassage => endAyah != ayah;
  String get displayLabel => '${surahName(surah)} ($surah) · '
      '${isPassage ? 'Ayahs $ayah–$endAyah' : 'Ayah $ayah'}';
}

class RecitationHistoryPage {
  const RecitationHistoryPage({
    required this.count, required this.limit, required this.offset,
    required this.attempts,
  });

  factory RecitationHistoryPage.fromJson(Map<String, dynamic> json) {
    final count = _nonnegative(json['count']);
    final limit = _nonnegative(json['limit']);
    final offset = _nonnegative(json['offset']);
    final attempts = (json['attempts'] as List<dynamic>)
        .map((row) => RecitationAttempt.fromJson(row as Map<String, dynamic>))
        .toList();
    if (limit < 1 || limit > 100 || attempts.length > limit ||
        attempts.map((attempt) => attempt.id).toSet().length != attempts.length) {
      throw const FormatException('Invalid history page');
    }
    return RecitationHistoryPage(
      count: count, limit: limit, offset: offset,
      attempts: List.unmodifiable(attempts),
    );
  }

  final int count, limit, offset;
  final List<RecitationAttempt> attempts;
  int get nextOffset => offset + attempts.length;
  bool get hasMore => attempts.isNotEmpty && nextOffset < count;
}

class RecitationProgressDay {
  const RecitationProgressDay({
    required this.date, required this.attempts, required this.averageWordMatch,
  });

  factory RecitationProgressDay.fromJson(Map<String, dynamic> json) {
    final attempts = _nonnegative(json['attempts']);
    final average = _average(json['average_word_match_percent']);
    if ((attempts == 0) != (average == null)) {
      throw const FormatException('Invalid daily score');
    }
    return RecitationProgressDay(
      date: _date(json['date']), attempts: attempts, averageWordMatch: average,
    );
  }

  // UTC is used only as a date container. Do not convert these calendar
  // dates to the device zone: the server already used the chosen zone.
  final DateTime date;
  final int attempts;
  final double? averageWordMatch;
}

class RecitationProgressSummary {
  const RecitationProgressSummary({
    required this.timezone, required this.asOf, required this.totalAttempts,
    required this.distinctAyahs, required this.averageWordMatch,
    required this.bestWordMatch, required this.lastPracticedAt,
    required this.currentStreakDays, required this.longestStreakDays,
    required this.weekly, required this.reviewWords,
  });

  factory RecitationProgressSummary.fromJson(Map<String, dynamic> json) {
    final timezone = json['timezone'] as String;
    final asOf = _date(json['as_of']);
    final total = _nonnegative(json['total_attempts']);
    final distinct = _nonnegative(json['distinct_ayahs']);
    final average = _average(json['average_word_match_percent']);
    final best = json['best_word_match_percent'] == null
        ? null : _score(json['best_word_match_percent']);
    final last = json['last_practiced_at'] == null
        ? null : _timestamp(json['last_practiced_at']);
    final current = _nonnegative(json['current_streak_days']);
    final longest = _nonnegative(json['longest_streak_days']);
    final weekly = (json['weekly'] as List<dynamic>)
        .map((row) => RecitationProgressDay.fromJson(row as Map<String, dynamic>))
        .toList();
    final review = _reviewWords(json['review_words_last_30_days'], 10);
    if (timezone.trim().isEmpty || timezone.length > 100 ||
        weekly.length != 7 || weekly.last.date != asOf ||
        current > longest ||
        (total == 0 && (distinct != 0 || average != null || best != null ||
          last != null || current != 0 || longest != 0 || review.isNotEmpty)) ||
        (total > 0 && (distinct < 1 || average == null || best == null || last == null))) {
      throw const FormatException('Invalid progress summary');
    }
    for (var index = 1; index < weekly.length; index++) {
      if (weekly[index].date.difference(weekly[index - 1].date).inDays != 1) {
        throw const FormatException('Invalid weekly calendar');
      }
    }
    return RecitationProgressSummary(
      timezone: timezone, asOf: asOf, totalAttempts: total, distinctAyahs: distinct,
      averageWordMatch: average, bestWordMatch: best, lastPracticedAt: last,
      currentStreakDays: current, longestStreakDays: longest,
      weekly: List.unmodifiable(weekly), reviewWords: review,
    );
  }

  final String timezone;
  final DateTime asOf;
  final int totalAttempts, distinctAyahs, currentStreakDays, longestStreakDays;
  final double? averageWordMatch;
  final int? bestWordMatch;
  final DateTime? lastPracticedAt;
  final List<RecitationProgressDay> weekly;
  final List<RecitationReviewWord> reviewWords;
}

abstract interface class RecitationProgressApi {
  Future<RecitationAttempt> saveHistory(String token, String historyToken);
  Future<RecitationHistoryPage> listHistory(String token,
      {int limit = 20, int offset = 0, int? surah});
  Future<RecitationProgressSummary> getProgress(String token, {String timezone = 'UTC'});
  Future<void> deleteHistory(String token, String attemptId);
}

class DjangoRecitationProgressApi implements RecitationProgressApi {
  const DjangoRecitationProgressApi({this.baseUrl, this.transport = JsonApiClient.ioTransport});
  final String? baseUrl;
  final AuthTransport transport;

  JsonApiClient get _client => JsonApiClient(baseUrl: baseUrl, transport: transport);

  T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw const AuthException('The server returned an invalid practice history response.');
    } on TypeError {
      throw const AuthException('The server returned an invalid practice history response.');
    } on RangeError {
      throw const AuthException('The server returned an invalid practice history response.');
    }
  }

  @override
  Future<RecitationAttempt> saveHistory(String token, String historyToken) async {
    if (historyToken.trim().isEmpty || historyToken.length > maxHistoryTokenLength) {
      throw const AuthException('Analyze a recording before saving a result.');
    }
    final Map<String, dynamic> data;
    try {
      data = await _client.request('POST', '../recitation/history/',
        expectedStatus: 201, additionalExpectedStatuses: const {200},
        token: token, data: {'history_token': historyToken});
    } on AuthException catch (error) {
      if (error.statusCode == 400) {
        throw const AuthException(
          'This result is invalid or expired. Analyze a new recording to save it.',
          statusCode: 400,
        );
      }
      if (error.statusCode == 409) {
        throw const AuthException(
          'A different result for this recording is already saved. Record again for a new attempt.',
          statusCode: 409,
        );
      }
      rethrow;
    }
    return _parse(() => RecitationAttempt.fromJson(data['attempt'] as Map<String, dynamic>));
  }

  @override
  Future<RecitationHistoryPage> listHistory(String token,
      {int limit = 20, int offset = 0, int? surah}) async {
    if (limit < 1 || limit > 100 || offset < 0 || offset > 1000000 ||
        (surah != null && (surah < 1 || surah > 114))) {
      throw const AuthException('Choose a valid practice history page.');
    }
    final query = Uri(queryParameters: {
      'limit': '$limit', 'offset': '$offset',
      if (surah != null) 'surah': '$surah',
    }).query;
    final data = await _client.request('GET', '../recitation/history/?$query',
      expectedStatus: 200, token: token);
    return _parse(() {
      final page = RecitationHistoryPage.fromJson(data);
      if (page.offset != offset || page.limit != limit ||
          (surah != null && page.attempts.any((attempt) => attempt.surah != surah))) {
        throw const FormatException('Unexpected history page');
      }
      return page;
    });
  }

  @override
  Future<RecitationProgressSummary> getProgress(String token, {String timezone = 'UTC'}) async {
    if (timezone.trim().isEmpty || timezone.length > 100) {
      throw const AuthException('Enter a valid time zone, for example Asia/Karachi.');
    }
    final query = Uri(queryParameters: {'timezone': timezone}).query;
    final Map<String, dynamic> data;
    try {
      data = await _client.request('GET', '../recitation/progress/?$query',
        expectedStatus: 200, token: token);
    } on AuthException catch (error) {
      if (error.statusCode == 400) {
        throw const AuthException(
          'Enter a valid time zone, for example Asia/Karachi.', statusCode: 400,
        );
      }
      rethrow;
    }
    return _parse(() {
      final summary = RecitationProgressSummary.fromJson(data);
      if (summary.timezone != timezone) {
        throw const FormatException('Unexpected progress time zone');
      }
      return summary;
    });
  }

  @override
  Future<void> deleteHistory(String token, String attemptId) async {
    if (!_attemptIdPattern.hasMatch(attemptId)) {
      throw const AuthException('Choose a valid practice attempt.');
    }
    await _client.request('DELETE', '../recitation/history/$attemptId/',
      expectedStatus: 204, token: token);
  }
}
