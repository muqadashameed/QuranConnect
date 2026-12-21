import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/reviews/review_api.dart';

Map<String, dynamic> reviewJson({int rating = 5, String comment = 'Helpful lesson'}) => {
  'id': 42, 'request_id': 7, 'request_title': 'Learn Tajweed',
  'reviewer_name': 'Test Learner', 'rating': rating, 'comment': comment,
  'created_at': '2026-12-21T10:00:00Z',
};

Map<String, dynamic> statusJson({bool saved = false, bool replayed = false}) => {
  'request_id': 7, 'request_title': 'Learn Tajweed', 'scholar_name': 'Test Scholar',
  'can_review': !saved, 'blocker_code': saved ? 'already_reviewed' : null,
  'blocker_message': saved ? 'This project already has a review.' : null,
  'review': saved ? reviewJson() : null,
  'rating_summary': {'average_rating': saved ? '5.00' : null, 'review_count': saved ? 1 : 0},
  'replayed': replayed,
};

void main() {
  const base = 'https://qc.example/api/v1/auth/';

  test('Review preview uses scoped authenticated endpoint and honest empty summary', () async {
    final api = DjangoReviewApi(baseUrl: base, transport: (method, uri, headers, body) async {
      expect(method, 'GET');
      expect(uri.path, '/api/v1/learning/requests/7/review/');
      expect(headers['Authorization'], 'Token session');
      expect(body, isNull);
      return AuthResponse(200, jsonEncode(statusJson()));
    });
    final result = await api.getReview('session', 7);
    expect(result.canReview, isTrue);
    expect(result.ratingSummary.averageRating, isNull);
    expect(result.ratingSummary.reviewCount, 0);
  });

  test('Submission sends integer stars and trimmed text; accepts creation and idempotent replay', () async {
    var calls = 0;
    final api = DjangoReviewApi(baseUrl: base, transport: (method, uri, headers, body) async {
      expect(method, 'POST');
      expect(uri.path, '/api/v1/learning/requests/7/review/');
      expect(headers['Authorization'], 'Token session');
      expect(jsonDecode(body!), {'rating': 5, 'comment': 'Helpful lesson'});
      calls++;
      return AuthResponse(calls == 1 ? 201 : 200,
        jsonEncode(statusJson(saved: true, replayed: calls == 2)));
    });
    final first = await api.submitReview('session', 7, 5, ' Helpful lesson ');
    expect(first.review?.rating, 5);
    expect(first.replayed, isFalse);
    expect((await api.submitReview('session', 7, 5, 'Helpful lesson')).replayed, isTrue);
  });

  test('Invalid rating is rejected locally without transport', () async {
    final api = DjangoReviewApi(baseUrl: base, transport: (_, _, _, _) async {
      fail('Invalid stars should never reach the server');
    });
    await expectLater(api.submitReview('session', 7, 0, ''), throwsA(isA<AuthException>()));
    await expectLater(api.submitReview('session', 7, 6, ''), throwsA(isA<AuthException>()));
  });

  test('Wrong request or missing receipt is rejected', () async {
    final wrong = statusJson()..['request_id'] = 8;
    final api = DjangoReviewApi(baseUrl: base,
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode(wrong)));
    await expectLater(api.getReview('session', 7), throwsA(isA<AuthException>()));
    final missing = DjangoReviewApi(baseUrl: base,
      transport: (_, _, _, _) async => AuthResponse(201, jsonEncode(statusJson())));
    await expectLater(missing.submitReview('session', 7, 5, ''), throwsA(isA<AuthException>()));
  });

  test('Malformed rating, summary and contradictory status are rejected', () {
    expect(() => LessonReview.fromJson(reviewJson(rating: 6)), throwsFormatException);
    expect(() => ScholarRatingSummary.fromJson({'average_rating': '5.01', 'review_count': 1}),
      throwsFormatException);
    expect(() => ScholarRatingSummary.fromJson({'average_rating': '5.00', 'review_count': 0}),
      throwsFormatException);
    final inconsistent = statusJson(saved: true)..['can_review'] = true;
    expect(() => LessonReviewStatus.fromJson(inconsistent), throwsFormatException);
  });

  test('Scholar review list uses local page number, not server next URL', () async {
    final api = DjangoReviewApi(baseUrl: base, transport: (method, uri, headers, body) async {
      expect(method, 'GET');
      expect(uri.path, '/api/v1/reviews/received/');
      expect(uri.queryParameters['page'], '2');
      expect(headers['Authorization'], 'Token session');
      return AuthResponse(200, jsonEncode({
        'count': 3, 'next': 'https://other.example/ignored', 'previous': null,
        'results': [reviewJson()],
        'rating_summary': {'average_rating': '4.67', 'review_count': 3},
      }));
    });
    final page = await api.listReceived('session', page: 2);
    expect(page.hasNext, isTrue);
    expect(page.reviews.single.reviewerName, 'Test Learner');
    expect(page.ratingSummary.averageRating, '4.67');
  });

  test('Conflict and expired session preserve backend status', () async {
    final conflict = DjangoReviewApi(baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(409, '{"code":"already_reviewed"}'));
    await expectLater(conflict.submitReview('session', 7, 5, ''),
      throwsA(isA<AuthException>().having((e) => e.code, 'code', 'already_reviewed')));
    final expired = DjangoReviewApi(baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(401, '{}'));
    await expectLater(expired.listReceived('session'),
      throwsA(isA<AuthException>().having((e) => e.statusCode, 'status', 401)));
  });
}
