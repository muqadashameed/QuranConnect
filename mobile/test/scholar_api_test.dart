import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/scholars/scholar_api.dart';

Map<String, dynamic> scholarJson({int id = 12, bool verified = true, bool rated = true}) => {
  'id': id, 'display_name': 'Test Scholar', 'subjects': 'Tajweed, Hifz',
  'higher_qualification': 'Hifz certificate', 'institute_name': 'Test Institute',
  'teaching_experience': 3, 'gender': 'female', 'verified': verified,
  'rating_summary': {'average_rating': rated ? '4.67' : null, 'review_count': rated ? 3 : 0},
};

Map<String, dynamic> directoryJson({int? requestId, bool next = false}) => {
  'count': 3, 'next': next ? 'https://other.example/ignored' : null, 'previous': null,
  'results': [scholarJson()],
  'matched_request': requestId == null ? null : {
    'id': requestId, 'title': 'Learn Tajweed', 'course': 'Tajweed', 'preferred_gender': 'Female',
  },
};

void main() {
  const base = 'https://qc.example/api/v1/auth/';

  test('Directory sends authenticated encoded search and filter query', () async {
    final api = DjangoScholarApi(baseUrl: base, transport: (method, uri, headers, body) async {
      expect(method, 'GET');
      expect(uri.path, '/api/v1/scholars/');
      expect(headers['Authorization'], 'Token session');
      expect(body, isNull);
      expect(uri.queryParameters, {
        'page': '2', 'search': 'Fatima & Zayd?', 'subject': 'Tajweed',
        'qualification': 'Hifz certificate', 'gender': 'female', 'min_rating': '4.50',
      });
      return AuthResponse(200, jsonEncode(directoryJson(next: true)));
    });
    final result = await api.listScholars('session', page: 2, search: ' Fatima & Zayd? ',
      filters: const ScholarFilters(subject: ' Tajweed ', qualification: 'Hifz certificate',
        gender: 'female', minRating: '4.50'));
    expect(result.hasNext, isTrue);
    expect(result.scholars.single.displayName, 'Test Scholar');
    expect(result.scholars.single.ratingSummary.averageRating, '4.67');
  });

  test('Empty search omits optional query values', () async {
    final api = DjangoScholarApi(baseUrl: base, transport: (_, uri, _, _) async {
      expect(uri.queryParameters, {'page': '1'});
      return AuthResponse(200, jsonEncode(directoryJson()));
    });
    await api.listScholars('session');
  });

  test('Recommendation scope sends request ID and parses actual matching preferences', () async {
    final api = DjangoScholarApi(baseUrl: base, transport: (_, uri, _, _) async {
      expect(uri.queryParameters['request_id'], '7');
      return AuthResponse(200, jsonEncode(directoryJson(requestId: 7)));
    });
    final result = await api.listScholars('session', requestId: 7);
    expect(result.matchedRequest?.title, 'Learn Tajweed');
    expect(result.matchedRequest?.course, 'Tajweed');
    expect(result.matchedRequest?.preferredGender, 'Female');
  });

  test('Wrong recommendation scope and unscoped unexpected match are rejected', () async {
    final api = DjangoScholarApi(baseUrl: base,
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode(directoryJson(requestId: 8))));
    await expectLater(api.listScholars('session', requestId: 7), throwsA(isA<AuthException>()));
    await expectLater(api.listScholars('session'), throwsA(isA<AuthException>()));
  });

  test('Scholar detail requires a matching verified profile and keeps unrated summary null', () async {
    final api = DjangoScholarApi(baseUrl: base, transport: (_, uri, headers, _) async {
      expect(uri.path, '/api/v1/scholars/12/');
      expect(headers['Authorization'], 'Token session');
      return AuthResponse(200, jsonEncode(scholarJson(rated: false)));
    });
    final profile = await api.getScholar('session', 12);
    expect(profile.verified, isTrue);
    expect(profile.ratingSummary.averageRating, isNull);
    expect(profile.ratingSummary.reviewCount, 0);
    expect(profile.teachingExperience, 3);
    final wrong = DjangoScholarApi(baseUrl: base,
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode(scholarJson(id: 13))));
    await expectLater(wrong.getScholar('session', 12), throwsA(isA<AuthException>()));
  });

  test('Invalid profile or rating summary cannot be displayed as verified', () {
    expect(() => ScholarProfile.fromJson(scholarJson(verified: false)), throwsFormatException);
    final bad = scholarJson()..['rating_summary'] = {'average_rating': '5.01', 'review_count': 3};
    expect(() => ScholarProfile.fromJson(bad), throwsFormatException);
    final negative = scholarJson()..['teaching_experience'] = -1;
    expect(() => ScholarProfile.fromJson(negative), throwsFormatException);
  });

  test('Revoked scholar and expired token preserve HTTP status', () async {
    final unavailable = DjangoScholarApi(baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(404, '{}'));
    await expectLater(unavailable.getScholar('session', 12),
      throwsA(isA<AuthException>().having((e) => e.statusCode, 'status', 404)));
    final expired = DjangoScholarApi(baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(401, '{}'));
    await expectLater(expired.listScholars('session'),
      throwsA(isA<AuthException>().having((e) => e.statusCode, 'status', 401)));
  });
}
