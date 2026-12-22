import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/recitation/recitation_api.dart';
import 'package:quranconnect/recitation/recitation_progress_api.dart';

import 'fakes/fake_recitation_progress.dart';
import 'recitation_api_test.dart' show resultJson;

Map<String, dynamic> attemptJson() => {
  'id': practiceFixture().id, 'source': 'manual',
  'surah': 1, 'ayah': 1, 'end_ayah': 1, 'reference': 'Quran 1:1',
  'word_match_percent': 50, 'correct_count': 1, 'different_count': 1,
  'missing_count': 0, 'extra_count': 0,
  'review_words': [{'word': 'علم', 'missing_count': 0, 'different_count': 1}],
  'practiced_at': '2026-12-22T12:00:00Z', 'saved_at': '2026-12-22T12:01:00Z',
};

Map<String, dynamic> progressJson() => {
  'timezone': 'Asia/Karachi', 'as_of': '2026-12-22', 'total_attempts': 1,
  'distinct_ayahs': 1, 'average_word_match_percent': 50.0,
  'best_word_match_percent': 50, 'last_practiced_at': '2026-12-22T12:00:00Z',
  'current_streak_days': 1, 'longest_streak_days': 1,
  'weekly': List.generate(7, (index) => {
    'date': '2026-12-${16 + index}', 'attempts': index == 6 ? 1 : 0,
    'average_word_match_percent': index == 6 ? 50.0 : null,
  }),
  'review_words_last_30_days': [{'word': 'علم', 'missing_count': 0, 'different_count': 1}],
};

void main() {
  const base = 'https://qc.example/api/v1/auth/';

  test('Scored results carry optional history token, older responses still parse', () {
    expect(RecitationResult.fromJson(resultJson()).historyToken, isNull);
    expect(RecitationResult.fromJson({...resultJson(), 'history_token': 'signed-history'})
        .historyToken, 'signed-history');
    expect(() => RecitationResult.fromJson({...resultJson(), 'history_token': ''}),
      throwsFormatException);
  });

  test('History save posts only the signed token and accepts idempotent retry', () async {
    var calls = 0;
    final api = DjangoRecitationApi(baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/recitation/history/');
        expect(headers['Authorization'], 'Token student');
        expect(jsonDecode(body!), {'history_token': 'signed-history'});
        return AuthResponse(calls++ == 0 ? 201 : 200, jsonEncode({'attempt': attemptJson()}));
      });
    final first = await api.saveHistory('student', 'signed-history');
    final again = await api.saveHistory('student', 'signed-history');
    expect(first.id, again.id);
    expect(first.displayLabel, 'Al-Fatihah (1) · Ayah 1');
    expect(first.wordMatchPercent, 50);
    expect(calls, 2);
  });

  test('History pagination and Surah selection remain authenticated', () async {
    final api = DjangoRecitationProgressApi(baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'GET');
        expect(uri.path, '/api/v1/recitation/history/');
        expect(uri.queryParameters, {'limit': '2', 'offset': '2', 'surah': '1'});
        expect(headers['Authorization'], 'Token student');
        expect(body, isNull);
        return AuthResponse(200, jsonEncode({
          'count': 4, 'limit': 2, 'offset': 2, 'attempts': [attemptJson()],
        }));
      });
    final page = await api.listHistory('student', limit: 2, offset: 2, surah: 1);
    expect(page.nextOffset, 3);
    expect(page.hasMore, isTrue);
  });

  test('Progress keeps server calendar dates and distinguishes no practice from zero score', () async {
    final api = DjangoRecitationProgressApi(baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'GET');
        expect(uri.path, '/api/v1/recitation/progress/');
        expect(uri.queryParameters, {'timezone': 'Asia/Karachi'});
        expect(headers['Authorization'], 'Token student');
        final data = progressJson();
        return AuthResponse(200, jsonEncode(data));
      });
    final summary = await api.getProgress('student', timezone: 'Asia/Karachi');
    expect(summary.weekly.first.averageWordMatch, isNull);
    expect(summary.weekly.last.date, DateTime.utc(2026, 12, 22));
    expect(summary.weekly.last.averageWordMatch, 50);
    expect(summary.reviewWords.single.word, 'علم');
    final zero = RecitationProgressDay.fromJson({
      'date': '2026-12-22', 'attempts': 1, 'average_word_match_percent': 0,
    });
    expect(zero.averageWordMatch, 0);
  });

  test('Invalid attempts and inconsistent progress responses fail parsing', () {
    expect(() => RecitationAttempt.fromJson({...attemptJson(), 'id': 'not-a-uuid'}),
      throwsFormatException);
    expect(() => RecitationAttempt.fromJson({...attemptJson(), 'end_ayah': 9}),
      throwsFormatException);
    expect(() => RecitationAttempt.fromJson({...attemptJson(), 'review_words': []}),
      throwsFormatException);
    expect(() => RecitationProgressSummary.fromJson({...progressJson(), 'weekly': []}),
      throwsFormatException);
    expect(() => RecitationProgressDay.fromJson({
      'date': '2026-12-22', 'attempts': 0, 'average_word_match_percent': 0,
    }), throwsFormatException);
  });

  test('Delete uses UUID path and accepts empty 204 response', () async {
    final api = DjangoRecitationProgressApi(baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'DELETE');
        expect(uri.path, '/api/v1/recitation/history/${practiceFixture().id}/');
        expect(headers['Authorization'], 'Token student');
        expect(body, isNull);
        return const AuthResponse(204, '');
      });
    await api.deleteHistory('student', practiceFixture().id);
  });

  test('Invalid parameters never contact the server', () async {
    final api = DjangoRecitationProgressApi(baseUrl: base,
      transport: (_, _, _, _) async => fail('Unexpected request'));
    await expectLater(api.saveHistory('student', ''), throwsA(isA<AuthException>()));
    await expectLater(api.listHistory('student', limit: 0), throwsA(isA<AuthException>()));
    await expectLater(api.deleteHistory('student', '../other'), throwsA(isA<AuthException>()));
  });

  test('Expired and conflicting save tokens have recoverable messages', () async {
    for (final status in [400, 409]) {
      final api = DjangoRecitationProgressApi(baseUrl: base,
        transport: (_, _, _, _) async => AuthResponse(status, '{}'));
      await expectLater(api.saveHistory('student', 'signed-history'),
        throwsA(isA<AuthException>().having((error) => error.statusCode, 'status', status)));
    }
  });
}
