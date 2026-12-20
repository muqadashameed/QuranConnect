import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/messaging/messaging_api.dart';

import 'fakes/fake_messaging_api.dart';

const _conversation = {
  'id': 7, 'request_id': 11, 'request_title': 'Learn Quran', 'request_status': 'Awarded',
  'peer_name': 'Test scholar', 'unread_count': 1, 'can_send': true,
  'last_message': {'id': 3, 'body_preview': 'Salaam', 'is_mine': false, 'created_at': '2026-12-20T10:00:00Z'},
};
const _message = {'id': 4, 'body': 'Hello', 'is_mine': true, 'is_read': false,
  'created_at': '2026-12-20T10:01:00Z'};

void main() {
  test('Inbox uses authenticated sibling endpoint and numeric pagination', () async {
    final api = DjangoMessagingApi(baseUrl: 'https://qc.example/api/v1/auth/',
      transport: (method, uri, headers, body) async {
        expect(method, 'GET');
        expect(uri.toString(), 'https://qc.example/api/v1/messaging/conversations/?page=2');
        expect(headers['Authorization'], 'Token session');
        return AuthResponse(200, jsonEncode({'results': [_conversation], 'unread_count': 5, 'next': 'ignored'}));
      });
    final page = await api.listConversations('session', page: 2);
    expect(page.conversations.single.peerName, 'Test scholar');
    expect(page.conversations.single.preview, 'Salaam');
    expect(page.unreadCount, 5);
    expect(page.hasNext, isTrue);
  });

  test('History uses incremental cursor and parses read receipts', () async {
    final api = DjangoMessagingApi(baseUrl: 'https://qc.example/api/v1/auth/',
      transport: (method, uri, headers, body) async {
        expect(uri.path, '/api/v1/messaging/conversations/7/messages/');
        expect(uri.queryParameters, {'after_id': '3'});
        return AuthResponse(200, jsonEncode({'results': [_message], 'has_more': false,
          'next_after_id': 4, 'next_before_id': null, 'can_send': true}));
      });
    final page = await api.listMessages('session', 7, afterId: 3);
    expect(page.nextAfterId, 4);
    expect(page.messages.single.isMine, isTrue);
    expect(page.messages.single.isRead, isFalse);
  });

  test('Send accepts created and replay responses and uses same configured server', () async {
    var calls = 0;
    final api = DjangoMessagingApi(baseUrl: 'https://qc.example/api/v1/auth/',
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/messaging/conversations/7/messages/');
        expect(jsonDecode(body!), {'body': 'Hello', 'request_id': 'same-id'});
        calls++;
        return AuthResponse(calls == 1 ? 201 : 200, jsonEncode({'message': _message, 'replayed': calls > 1}));
      });
    for (var i = 0; i < 2; i++) {
      final message = await api.sendMessage('session', 7, body: 'Hello', requestId: 'same-id');
      expect(message.id, 4);
    }
  });

  test('Read acknowledgement sends explicit message cursor and accepts 204', () async {
    final api = DjangoMessagingApi(baseUrl: 'https://qc.example/api/v1/auth/',
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/messaging/conversations/7/read/');
        expect(jsonDecode(body!), {'through_id': '4'});
        return const AuthResponse(204, '');
      });
    await api.markRead('session', 7, 4);
  });

  test('Ambiguous send preserves UUID and prevents changed text', () async {
    final api = FakeMessagingApi(hasChat: true)..loseNextResponse = true;
    final session = MessageSendSession();
    await expectLater(session.send(api, 'session', 7, 'Hello'), throwsA(isA<AuthException>()));
    expect(session.pending(7)?.body, 'Hello');
    final id = session.pending(7)!.requestId;
    expect(id.length, 36);
    await expectLater(session.send(api, 'session', 7, 'Changed'), throwsA(isA<AuthException>()));
    final message = await session.send(api, 'session', 7, 'Hello');
    expect(message.body, 'Hello');
    expect(api.requestIds, [id, id]);
    expect(api.messages, hasLength(1));
    expect(session.pending(7), isNull);
  });

  test('Definitively rejected new send clears pending state', () async {
    final api = FakeMessagingApi(hasChat: true, canSend: false);
    final session = MessageSendSession();
    await expectLater(session.send(api, 'session', 7, 'Hello'), throwsA(isA<AuthException>()));
    expect(session.pending(7), isNull);
  });
}
