import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/learning/learning_api.dart';

const data = {
  'id': 7,
  'title': 'Learn Tajweed',
  'course': 'Tajweed',
  'description': 'Practice recitation',
  'preferred_gender': 'Any',
  'budget': r'$10.00 - $20.00',
  'schedule': '17:00 - 18:00 (PKT)',
  'duration': 'To be discussed',
  'status': 'Open',
  'created_at': '2026-12-19T12:00:00Z',
  'proposal_count': 0,
};

const draft = LearningRequestDraft(
  title: 'Learn Tajweed', course: 'Tajweed', description: 'Practice recitation',
  preferredGender: 'Any', startTime: '17:00', endTime: '18:00',
  budgetMin: '10.00', budgetMax: '20.00',
);

void main() {
  const base = 'https://example.invalid/api/v1/auth/';

  test('Learning list uses the sibling endpoint and authenticated pagination', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'GET');
        expect(uri.path, '/api/v1/learning/requests/');
        expect(uri.queryParameters['page'], '2');
        expect(headers['Authorization'], 'Token fake-token');
        expect(body, isNull);
        return AuthResponse(200, jsonEncode({
          'count': 21, 'next': null, 'previous': 'unused', 'results': [data],
        }));
      },
    );
    final page = await api.listRequests('fake-token', page: 2);
    expect(page.requests.single.id, 7);
    expect(page.count, 21);
    expect(page.hasNext, isFalse);
  });

  test('Request creation sends only editable fields and parses the response', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/learning/requests/');
        expect(headers['Authorization'], 'Token fake-token');
        final json = jsonDecode(body!) as Map<String, dynamic>;
        expect(json['start_time'], '17:00');
        expect(json['budget_max'], '20.00');
        expect(json.containsKey('student'), isFalse);
        expect(json.containsKey('status'), isFalse);
        return AuthResponse(201, jsonEncode(data));
      },
    );
    expect((await api.createRequest('fake-token', draft)).title, 'Learn Tajweed');
  });

  test('Detail uses the request ID and returns the server data', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, uri, headers, _) async {
        expect(uri.path, '/api/v1/learning/requests/7/');
        expect(headers['Authorization'], 'Token fake-token');
        return AuthResponse(200, jsonEncode(data));
      },
    );
    expect((await api.getRequest('fake-token', 7)).proposalCount, 0);
  });

  test('Server permission errors remain visible to the caller', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(403, '{"detail":"Forbidden"}'),
    );
    await expectLater(api.createRequest('fake-token', draft),
      throwsA(isA<AuthException>().having((e) => e.statusCode, 'status', 403)));
  });
}
