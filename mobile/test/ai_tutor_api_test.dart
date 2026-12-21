import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/ai_tutor/ai_tutor_api.dart';
import 'package:quranconnect/auth/auth_api.dart';

Map<String, dynamic> quranReference() => {
  'id': 'quran:2:153', 'source': 'Quran', 'label': 'Quran 2:153',
  'surah_number': 2, 'ayah_number': 153,
  'excerpt': 'Fixture excerpt', 'arabic': 'Fixture Arabic',
};

Map<String, dynamic> hadithReference() => {
  'id': 'hadith:sahih-bukhari_1', 'source': 'Hadith',
  'label': 'Sahih al-Bukhari, Hadith 1', 'collection': 'Sahih al-Bukhari',
  'hadith_number': '1', 'grade': 'Sahih',
  'excerpt': 'Fixture Hadith excerpt', 'arabic': '',
};

Map<String, dynamic> responseJson() => {
  'status': 'answered', 'answer': 'Fixture answer.',
  'references': [quranReference(), hadithReference()],
  'disclaimer': 'Educational guidance, not a fatwa.',
};

void main() {
  const base = 'https://qc.example/api/v1/auth/';

  test('Ask sends only the trimmed question and mobile token to the API', () async {
    final api = DjangoAiTutorApi(baseUrl: base, transport: (method, uri, headers, body) async {
      expect(method, 'POST');
      expect(uri.path, '/api/v1/ai-tutor/ask/');
      expect(headers['Authorization'], 'Token session');
      expect(jsonDecode(body!), {'question': 'What is patience?'});
      return AuthResponse(200, jsonEncode(responseJson()));
    });
    final result = await api.ask('session', '  What is patience?  ');
    expect(result.answered, isTrue);
    expect(result.references.first.label, 'Quran 2:153');
    expect(result.references.last.grade, 'Sahih');
    expect(result.references.first.arabic, 'Fixture Arabic');
  });

  test('No sources is an explicit answer state', () async {
    final api = DjangoAiTutorApi(baseUrl: base, transport: (_, _, _, _) async =>
      AuthResponse(200, jsonEncode({
        'status': 'no_sources', 'answer': 'Try a more specific question.',
        'references': [], 'disclaimer': 'Check sources.',
      })));
    final result = await api.ask('session', 'What is patience?');
    expect(result.answered, isFalse);
    expect(result.references, isEmpty);
  });

  test('Answered payload must have unique supporting references', () {
    for (final references in [
      <Map<String, dynamic>>[],
      [quranReference(), quranReference()],
    ]) {
      final bad = responseJson()..['references'] = references;
      expect(() => TutorAnswer.fromJson(bad), throwsFormatException);
    }
    final bad = responseJson()..['status'] = 'no_sources';
    expect(() => TutorAnswer.fromJson(bad), throwsFormatException);
  });

  test('Reference source and identifiers must match the backend schema', () {
    final invalidQuran = quranReference()..['id'] = 'quran:2:999';
    final invalidHadith = hadithReference()..['grade'] = 'Unknown';
    final unsupported = quranReference()..['source'] = 'Other';
    for (final reference in [invalidQuran, invalidHadith, unsupported]) {
      expect(() => TutorReference.fromJson(reference), throwsFormatException);
    }
  });

  test('Malformed success becomes a recoverable AuthException', () async {
    final api = DjangoAiTutorApi(baseUrl: base, transport: (_, _, _, _) async =>
      const AuthResponse(200, '{"status":"answered","answer":"Missing references"}'));
    await expectLater(api.ask('session', 'What is patience?'), throwsA(isA<AuthException>()));
  });

  test('Invalid question does not reach the network', () async {
    final api = DjangoAiTutorApi(baseUrl: base, transport: (_, _, _, _) async {
      fail('Unexpected API call');
    });
    for (final value in ['', '  ab ', List.filled(501, 'x').join()]) {
      await expectLater(api.ask('session', value), throwsA(isA<AuthException>()));
    }
  });

  test('Session and service errors keep HTTP status without provider details', () async {
    for (final code in [401, 429, 503]) {
      final api = DjangoAiTutorApi(baseUrl: base, transport: (_, _, _, _) async =>
        AuthResponse(code, '{"detail":"Private provider details"}'));
      await expectLater(api.ask('session', 'What is patience?'),
        throwsA(isA<AuthException>()
          .having((error) => error.statusCode, 'status', code)
          .having((error) => error.message, 'message', isNot(contains('Private provider details')))));
    }
  });
}
