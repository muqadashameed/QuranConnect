import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/learning/learning_api.dart';

Map<String, dynamic> completionJson({bool completed = false, bool replayed = false}) => {
  'request_id': 7,
  'request_title': 'Learn Tajweed',
  'request_status': completed ? 'Closed' : 'Awarded',
  'scholar_name': 'Test Scholar',
  'escrow': {
    'id': 51, 'currency': 'USD', 'locked_amount': '12.50',
    'state': completed ? 'released' : 'held',
  },
  'can_complete': !completed,
  'blocker_code': completed ? 'already_completed' : null,
  'blocker_message': completed ? 'This lesson is already completed.' : null,
  'completed_at': completed ? '2026-12-20T10:00:00Z' : null,
  'wallet': {'currency': 'USD', 'available_balance': '87.50',
    'held_balance': completed ? '0.00' : '12.50', 'can_add_test_funds': true},
  'replayed': replayed,
};

void main() {
  test('Completion preview uses authenticated scoped endpoint and exact decimal amount', () async {
    final api = DjangoLearningApi(baseUrl: 'https://qc.example/api/v1/auth/',
      transport: (method, uri, headers, body) async {
        expect(method, 'GET');
        expect(uri.toString(), 'https://qc.example/api/v1/learning/requests/7/completion/');
        expect(headers['Authorization'], 'Token session');
        expect(body, isNull);
        return AuthResponse(200, jsonEncode(completionJson()));
      });
    final result = await api.getCompletion('session', 7);
    expect(result.canComplete, isTrue);
    expect(result.lockedAmount, '12.50');
    expect(result.escrowState, 'held');
    expect(result.isCompleted, isFalse);
    expect(result.wallet.heldBalance, '12.50');
  });

  test('Confirmation sends empty JSON and accepts server-confirmed completion and replay', () async {
    var calls = 0;
    final api = DjangoLearningApi(baseUrl: 'https://qc.example/api/v1/auth/',
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/learning/requests/7/completion/');
        expect(headers['Authorization'], 'Token session');
        expect(jsonDecode(body!), isEmpty);
        calls++;
        return AuthResponse(200, jsonEncode(completionJson(completed: true, replayed: calls == 2)));
      });
    final first = await api.completeLesson('session', 7);
    final replay = await api.completeLesson('session', 7);
    expect(first.isCompleted, isTrue);
    expect(first.replayed, isFalse);
    expect(replay.replayed, isTrue);
    expect(replay.completedAt, first.completedAt);
    expect(replay.wallet.availableBalance, '87.50');
    expect(replay.wallet.heldBalance, '0.00');
  });

  test('A response for another request is rejected', () async {
    final wrong = completionJson()..['request_id'] = 8;
    final api = DjangoLearningApi(baseUrl: 'https://qc.example/api/v1/auth/',
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode(wrong)));
    await expectLater(api.getCompletion('session', 7), throwsA(isA<AuthException>()));
  });

  test('Held response must never be treated as a successful release', () async {
    final api = DjangoLearningApi(baseUrl: 'https://qc.example/api/v1/auth/',
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode(completionJson())));
    await expectLater(api.completeLesson('session', 7), throwsA(isA<AuthException>()));
  });

  test('Malformed monetary amount and impossible completion state are rejected', () {
    final bad = completionJson();
    (bad['escrow'] as Map<String, dynamic>)['locked_amount'] = '12.505';
    expect(() => LessonCompletion.fromJson(bad), throwsFormatException);
    final inconsistent = completionJson(completed: true)..['can_complete'] = true;
    expect(() => LessonCompletion.fromJson(inconsistent), throwsFormatException);
  });

  test('Frozen escrow conflict preserves recognised machine code', () async {
    final api = DjangoLearningApi(baseUrl: 'https://qc.example/api/v1/auth/',
      transport: (_, _, _, _) async => AuthResponse(409, jsonEncode({'code': 'escrow_frozen'})));
    await expectLater(api.completeLesson('session', 7), throwsA(
      isA<AuthException>().having((error) => error.code, 'code', 'escrow_frozen')));
  });
}
