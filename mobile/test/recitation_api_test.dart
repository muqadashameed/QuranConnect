import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/recitation/recitation_api.dart';
import 'fakes/fake_recitation.dart';

Map<String, dynamic> verseJson() => {
  'surah': 1, 'ayah': 1, 'reference': 'Quran 1:1',
  'arabic': verseFixture.arabic, 'excerpt': verseFixture.excerpt,
};
Map<String, dynamic> resultJson() => {
  'status': 'analyzed', 'verse': verseJson(), 'transcript': 'كتاب نور',
  'word_match_percent': 50, 'words': [
    {'expected': 'كتاب', 'heard': 'كتاب', 'status': 'correct'},
    {'expected': 'علم', 'heard': 'نور', 'status': 'wrong'},
  ], 'disclaimer': resultFixture.disclaimer,
};

Map<String, dynamic> detectionJson() => {
  'status': 'matches', 'transcript': detectionFixture.transcript,
  'candidates': [verseJson()], 'more_candidates': false,
  'detection_token': detectionFixture.token,
};

void main() {
  const base = 'https://qc.example/api/v1/auth/';
  test('Automatic detection uploads audio and consent without verse selectors', () async {
    final audio = Uint8List(128);
    final api = DjangoRecitationApi(baseUrl: base, byteTransport: (method, uri, headers, bytes) async {
      expect(method, 'POST');
      expect(uri.path, '/api/v1/recitation/detect/');
      expect(headers['Authorization'], 'Token session');
      final boundary = headers['Content-Type']!.split('boundary=').last;
      final prefix = [
        '--$boundary\r\nContent-Disposition: form-data; name="consent"\r\n\r\ntrue\r\n',
        '--$boundary\r\nContent-Disposition: form-data; name="audio_file"; filename="recitation.m4a"\r\n'
          'Content-Type: audio/mp4\r\n\r\n',
      ].join();
      expect(bytes, [...utf8.encode(prefix), ...audio, ...utf8.encode('\r\n--$boundary--\r\n')]);
      return AuthResponse(200, jsonEncode(detectionJson()));
    });
    final detected = await api.detect('session', audio, consent: true, format: RecitationFormat.m4a);
    expect(detected.candidates.single.reference, verseFixture.reference);
    expect(detected.token, detectionFixture.token);
  });

  test('Detect requires consent before contacting transport', () async {
    final api = DjangoRecitationApi(baseUrl: base,
      byteTransport: (_, _, _, _) async => fail('Unexpected upload'));
    await expectLater(api.detect('session', Uint8List(128), consent: false),
      throwsA(isA<AuthException>()));
  });

  test('Confirmation sends only signed detection and selected verse', () async {
    final api = DjangoRecitationApi(baseUrl: base,
      byteTransport: (_, _, _, _) async => fail('Do not upload audio again'),
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/recitation/confirm/');
        expect(headers['Authorization'], 'Token session');
        expect(jsonDecode(body!), {'detection_token': 'signed-detection', 'surah': 1, 'ayah': 1});
        return AuthResponse(200, jsonEncode(resultJson()));
      });
    final result = await api.confirm('session', detectionFixture, verseFixture);
    expect(result.wordMatchPercent, 50);
  });

  test('Passage confirmation includes final ayah without resending audio', () async {
    final passage = {...verseJson(), 'end_ayah': 2, 'reference': 'Quran 1:1-2',
      'arabic': 'كتاب علم نور قلم'};
    final detection = RecitationDetection.fromJson(
      detectionJson()..['candidates'] = [passage]);
    final candidate = detection.candidates.single;
    expect(candidate.displayLabel, 'Al-Fatihah (1) · Ayahs 1–2');
    final api = DjangoRecitationApi(baseUrl: base,
      byteTransport: (_, _, _, _) async => fail('Do not upload audio again'),
      transport: (method, uri, headers, body) async {
        expect(jsonDecode(body!), {'detection_token': 'signed-detection',
          'surah': 1, 'ayah': 1, 'end_ayah': 2});
        return AuthResponse(200, jsonEncode(resultJson()..['verse'] = passage));
      });
    final result = await api.confirm('session', detection, candidate);
    expect(result.verse.lastAyah, 2);
  });

  test('Invalid or mismatched passage ranges are rejected', () {
    for (final end in [0, 1, 8, 12]) {
      expect(() => RecitationVerse.fromJson({...verseJson(),
        'end_ayah': end, 'reference': 'Quran 1:1-$end'}), throwsFormatException);
    }
    expect(() => RecitationVerse.fromJson({...verseJson(), 'end_ayah': 2}),
      throwsFormatException);
  });

  test('Confirmation rejects a mismatched transcript', () async {
    final response = resultJson()..['transcript'] = 'نور';
    final api = DjangoRecitationApi(baseUrl: base,
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode(response)));
    await expectLater(api.confirm('session', detectionFixture, verseFixture),
      throwsA(isA<AuthException>()));
  });

  test('Detection rejects inconsistent or duplicate candidates', () {
    for (final invalid in [
      detectionJson()..['candidates'] = [],
      detectionJson()..['status'] = 'no_match',
      detectionJson()..['detection_token'] = '',
      detectionJson()..['candidates'] = [verseJson(), verseJson()],
      detectionJson()..['more_candidates'] = true,
    ]) {
      expect(() => RecitationDetection.fromJson(invalid), throwsFormatException);
    }
  });

  test('Exact verse lookup sends authenticated selectors', () async {
    final api = DjangoRecitationApi(baseUrl: base, transport: (method, uri, headers, body) async {
      expect(method, 'GET');
      expect(uri.path, '/api/v1/recitation/verse/');
      expect(uri.queryParameters, {'surah': '1', 'ayah': '1'});
      expect(headers['Authorization'], 'Token session');
      expect(body, isNull);
      return AuthResponse(200, jsonEncode(verseJson()));
    });
    final result = await api.getVerse('session', 1, 1);
    expect(result.arabic, verseFixture.arabic);
  });

  test('Multipart upload sends consent, selectors and unchanged WAV bytes; accepts 200', () async {
    final audio = Uint8List.fromList(List.generate(128, (i) => i));
    final api = DjangoRecitationApi(baseUrl: base, byteTransport: (method, uri, headers, bytes) async {
      expect(method, 'POST');
      expect(uri.path, '/api/v1/recitation/analyze/');
      expect(headers['Authorization'], 'Token session');
      final boundary = headers['Content-Type']!.split('boundary=').last;
      final prefix = [
        '--$boundary\r\nContent-Disposition: form-data; name="surah"\r\n\r\n1\r\n',
        '--$boundary\r\nContent-Disposition: form-data; name="ayah"\r\n\r\n1\r\n',
        '--$boundary\r\nContent-Disposition: form-data; name="consent"\r\n\r\ntrue\r\n',
        '--$boundary\r\nContent-Disposition: form-data; name="audio_file"; filename="recitation.wav"\r\n'
          'Content-Type: audio/wav\r\n\r\n',
      ].join();
      expect(bytes, [...utf8.encode(prefix), ...audio, ...utf8.encode('\r\n--$boundary--\r\n')]);
      return AuthResponse(200, jsonEncode(resultJson()));
    });
    final result = await api.analyze('session', verseFixture, audio, consent: true);
    expect(result.wordMatchPercent, 50);
    expect(result.words.last.match, WordMatch.wrong);
  });

  for (final format in [RecitationFormat.mp3, RecitationFormat.m4a]) {
    test('Multipart upload preserves ${format.extension} format and encoded bytes', () async {
      final audio = Uint8List.fromList([1, 2, 3, 4, 5]);
      final api = DjangoRecitationApi(baseUrl: base, byteTransport: (method, uri, headers, bytes) async {
        final boundary = headers['Content-Type']!.split('boundary=').last;
        final prefix = [
          '--$boundary\r\nContent-Disposition: form-data; name="surah"\r\n\r\n1\r\n',
          '--$boundary\r\nContent-Disposition: form-data; name="ayah"\r\n\r\n1\r\n',
          '--$boundary\r\nContent-Disposition: form-data; name="consent"\r\n\r\ntrue\r\n',
          '--$boundary\r\nContent-Disposition: form-data; name="audio_file"; filename="recitation.${format.extension}"\r\n'
            'Content-Type: ${format.mimeType}\r\n\r\n',
        ].join();
        expect(bytes, [...utf8.encode(prefix), ...audio, ...utf8.encode('\r\n--$boundary--\r\n')]);
        return AuthResponse(200, jsonEncode(resultJson()));
      });
      await api.analyze('session', verseFixture, audio, consent: true, format: format);
    });
  }

  test('Imported formats recognize case-insensitive extensions', () {
    expect(RecitationFormat.fromExtension('MP3'), RecitationFormat.mp3);
    expect(RecitationFormat.fromExtension('M4A'), RecitationFormat.m4a);
    expect(RecitationFormat.fromExtension('WAV'), RecitationFormat.wav);
    expect(RecitationFormat.fromExtension('ogg'), isNull);
    expect(RecitationFormat.fromExtension(null), isNull);
  });

  test('Invalid selectors, missing consent and invalid audio never reach transport', () async {
    final api = DjangoRecitationApi(baseUrl: base,
      transport: (_, _, _, _) async => fail('Unexpected verse call'),
      byteTransport: (_, _, _, _) async => fail('Unexpected upload'));
    await expectLater(api.getVerse('session', 115, 1), throwsA(isA<AuthException>()));
    await expectLater(api.getVerse('session', 1, 0), throwsA(isA<AuthException>()));
    await expectLater(api.analyze('session', verseFixture, Uint8List(128), consent: false),
      throwsA(isA<AuthException>()));
    await expectLater(api.analyze('session', verseFixture, Uint8List(44), consent: true),
      throwsA(isA<AuthException>()));
    await expectLater(api.analyze('session', verseFixture, Uint8List(maxRecitationBytes + 1), consent: true),
      throwsA(isA<AuthException>()));
  });

  test('No transcript has a null score', () {
    final result = RecitationResult.fromJson({
      ...resultJson(), 'status': 'no_transcript', 'transcript': '',
      'word_match_percent': null, 'words': [],
    });
    expect(result.wordMatchPercent, isNull);
    expect(result.words, isEmpty);
  });

  test('Invalid feedback states are rejected', () {
    for (final invalid in [
      resultJson()..['word_match_percent'] = 101,
      resultJson()..['words'] = [],
      resultJson()..['status'] = 'no_transcript',
      resultJson()..['words'] = [{'expected': null, 'heard': 'نور', 'status': 'correct'}],
    ]) {
      expect(() => RecitationResult.fromJson(invalid), throwsFormatException);
    }
  });

  test('Mismatched lookup verse is rejected', () async {
    final api = DjangoRecitationApi(baseUrl: base, transport: (_, _, _, _) async =>
      AuthResponse(200, jsonEncode(verseJson())));
    await expectLater(api.getVerse('session', 2, 2), throwsA(isA<AuthException>()));
  });

  test('Mismatched result verse is rejected', () async {
    final bad = resultJson()..['verse'] = {...verseJson(), 'arabic': 'نور'};
    final api = DjangoRecitationApi(baseUrl: base, byteTransport: (_, _, _, _) async =>
      AuthResponse(200, jsonEncode(bad)));
    await expectLater(api.analyze('session', verseFixture, Uint8List(128), consent: true),
      throwsA(isA<AuthException>()));
  });

  test('Session, throttle and provider errors keep HTTP status and hide details', () async {
    for (final code in [401, 429, 503]) {
      final api = DjangoRecitationApi(baseUrl: base, byteTransport: (_, _, _, _) async =>
        AuthResponse(code, '{"detail":"private provider error"}'));
      await expectLater(api.analyze('session', verseFixture, Uint8List(128), consent: true),
        throwsA(isA<AuthException>().having((error) => error.statusCode, 'status', code)
          .having((error) => error.message, 'message', isNot(contains('private provider error')))));
    }
  });
}
