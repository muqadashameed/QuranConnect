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

const proposalData = {
  'id': 11,
  'job_id': 7,
  'job_title': 'Learn Tajweed',
  'job_status': 'Open',
  'scholar_name': 'Test Scholar',
  'hourly_rate': '12.50',
  'proposal_text': 'I can teach beginner Tajweed.',
  'availability': 'Weekday evenings',
  'status': 'Pending',
  'created_at': '2026-12-19T12:00:00Z',
};

const proposalDraft = ProposalDraft(
  hourlyRate: '12.50',
  proposalText: 'I can teach beginner Tajweed.',
  availability: 'Weekday evenings',
);

const notificationData = {
  'id': 21,
  'type': 'proposal',
  'title': 'New proposal received',
  'body': 'Test Scholar submitted a proposal for Learn Tajweed.',
  'is_read': false,
  'created_at': '2026-12-19T12:00:00Z',
  'request_id': 7,
};


const awardData = {
  'proposal': {
    'id': 11,
    'job_id': 7,
    'job_title': 'Learn Tajweed',
    'job_status': 'Awarded',
    'scholar_name': 'Test Scholar',
    'hourly_rate': '12.50',
    'proposal_text': 'I can teach beginner Tajweed.',
    'availability': 'Weekday evenings',
    'status': 'Awarded',
    'created_at': '2026-12-19T12:00:00Z',
  },
  'escrow': {
    'id': 51,
    'currency': 'USD',
    'locked_amount': '12.50',
    'state': 'held',
  },
  'conversation_id': 91,
  'wallet': {
    'currency': 'USD',
    'available_balance': '87.50',
    'held_balance': '12.50',
    'can_add_test_funds': true,
  },
  'replayed': false,
};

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

  test('Request proposals use the nested authenticated endpoint', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'GET');
        expect(uri.path, '/api/v1/learning/requests/7/proposals/');
        expect(uri.queryParameters['page'], '2');
        expect(headers['Authorization'], 'Token fake-token');
        expect(body, isNull);
        return AuthResponse(200, jsonEncode({
          'count': 21, 'next': null, 'previous': 'unused', 'results': [proposalData],
        }));
      },
    );
    final result = await api.listProposals('fake-token', requestId: 7, page: 2);
    expect(result.proposals.single.scholarName, 'Test Scholar');
    expect(result.proposals.single.status, 'Pending');
    expect(result.count, 21);
    expect(result.hasNext, isFalse);
  });

  test('My proposals use the scholar-specific list and ignore external next URLs', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, uri, headers, _) async {
        expect(uri.path, '/api/v1/learning/proposals/');
        expect(uri.queryParameters['page'], '1');
        expect(uri.host, 'example.invalid');
        expect(headers['Authorization'], 'Token fake-token');
        return AuthResponse(200, jsonEncode({
          'count': 21, 'next': 'https://untrusted.invalid/', 'results': [proposalData],
        }));
      },
    );
    final result = await api.listProposals('fake-token');
    expect(result.hasNext, isTrue);
    expect(result.proposals.single.jobId, 7);
  });

  test('Proposal submission sends only editable fields and parses server status', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/learning/requests/7/proposals/');
        expect(headers['Authorization'], 'Token fake-token');
        expect(jsonDecode(body!), {
          'hourly_rate': '12.50',
          'proposal_text': 'I can teach beginner Tajweed.',
          'availability': 'Weekday evenings',
        });
        return AuthResponse(201, jsonEncode(proposalData));
      },
    );
    expect((await api.createProposal('fake-token', 7, proposalDraft)).id, 11);
  });

  test('Duplicate submission keeps the server conflict status', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(409, '{"detail":"Duplicate"}'),
    );
    await expectLater(
      api.createProposal('fake-token', 7, proposalDraft),
      throwsA(isA<AuthException>().having((error) => error.statusCode, 'status', 409)),
    );
  });

  test('Proposal validation errors retain the field label', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, _, _, _) async =>
          const AuthResponse(400, '{"hourly_rate":["Enter a positive amount."]}'),
    );
    await expectLater(
      api.createProposal('fake-token', 7, proposalDraft),
      throwsA(isA<AuthException>().having(
        (error) => error.message, 'message', 'Hourly rate: Enter a positive amount.',
      )),
    );
  });


  test('Award posts an authenticated empty payload and parses the server reservation', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/learning/requests/7/proposals/11/award/');
        expect(headers['Authorization'], 'Token fake-token');
        expect(jsonDecode(body!), isEmpty);
        return AuthResponse(200, jsonEncode(awardData));
      },
    );
    final result = await api.awardProposal('fake-token', 7, 11);
    expect(result.proposal.status, 'Awarded');
    expect(result.escrowId, 51);
    expect(result.escrowState, 'held');
    expect(result.lockedAmount, '12.50');
    expect(result.conversationId, 91);
    expect(result.wallet.availableBalance, '87.50');
    expect(result.wallet.heldBalance, '12.50');
    expect(result.replayed, isFalse);
  });

  test('Award accepts a replay of the successful reservation', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, _, _, _) async =>
          AuthResponse(200, jsonEncode({...awardData, 'replayed': true})),
    );
    expect((await api.awardProposal('fake-token', 7, 11)).replayed, isTrue);
  });

  test('Insufficient funds preserves the safe machine-readable conflict code', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(
        409, '{"detail":"Insufficient wallet funds.","code":"insufficient_funds"}',
      ),
    );
    await expectLater(api.awardProposal('fake-token', 7, 11), throwsA(
      isA<AuthException>()
          .having((e) => e.statusCode, 'status', 409)
          .having((e) => e.code, 'code', 'insufficient_funds'),
    ));
  });

  test('Unknown conflict codes are not surfaced as arbitrary server messages', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(
        409, '{"detail":"private error","code":"unknown_code"}',
      ),
    );
    await expectLater(api.awardProposal('fake-token', 7, 11), throwsA(
      isA<AuthException>()
          .having((e) => e.statusCode, 'status', 409)
          .having((e) => e.code, 'code', isNull),
    ));
  });

  test('Award refuses a different proposal or request in the response', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode({
        ...awardData, 'proposal': {...proposalData, 'id': 99, 'status': 'Awarded', 'job_status': 'Awarded'},
      })),
    );
    await expectLater(api.awardProposal('fake-token', 7, 11), throwsA(isA<AuthException>()));
  });

  test('Award rejects invalid escrow data instead of reporting a success', () async {
    for (final escrow in [
      {'id': 51, 'currency': 'USD', 'locked_amount': '12.501', 'state': 'held'},
      {'id': 51, 'currency': 'EUR', 'locked_amount': '12.50', 'state': 'held'},
      {'id': 51, 'currency': 'USD', 'locked_amount': '0.00', 'state': 'held'},
      {'id': 51, 'currency': 'USD', 'locked_amount': '12.50', 'state': 'released'},
    ]) {
      final api = DjangoLearningApi(
        baseUrl: base,
        transport: (_, _, _, _) async =>
            AuthResponse(200, jsonEncode({...awardData, 'escrow': escrow})),
      );
      await expectLater(api.awardProposal('fake-token', 7, 11), throwsA(isA<AuthException>()));
    }
  });

  test('Award authentication errors retain status 401', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(401, '{"detail":"Expired"}'),
    );
    await expectLater(api.awardProposal('fake-token', 7, 11), throwsA(
      isA<AuthException>().having((e) => e.statusCode, 'status', 401),
    ));
  });

  test('Notification list uses the recipient token and returns unread count', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'GET');
        expect(uri.path, '/api/v1/notifications/');
        expect(uri.queryParameters['page'], '2');
        expect(headers['Authorization'], 'Token fake-token');
        expect(body, isNull);
        return AuthResponse(200, jsonEncode({
          'count': 21, 'unread_count': 8,
          'next': null, 'results': [notificationData],
        }));
      },
    );
    final result = await api.listNotifications('fake-token', page: 2);
    expect(result.count, 21);
    expect(result.unreadCount, 8);
    expect(result.notifications.single.requestId, 7);
    expect(result.notifications.single.isRead, isFalse);
    expect(result.hasNext, isFalse);
  });

  test('Marking a notification read makes an authenticated POST', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/notifications/21/read/');
        expect(headers['Authorization'], 'Token fake-token');
        expect(body, isNull);
        return const AuthResponse(204, '');
      },
    );
    await api.markNotificationRead('fake-token', 21);
  });

  test('Malformed notifications are rejected instead of silently inventing data', () async {
    final api = DjangoLearningApi(
      baseUrl: base,
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode({
        'count': 1, 'unread_count': 1, 'next': null,
        'results': [{...notificationData, 'created_at': 'invalid'}],
      })),
    );
    await expectLater(api.listNotifications('fake-token'), throwsA(isA<AuthException>()));
  });
}
