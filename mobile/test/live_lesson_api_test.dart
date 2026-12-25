import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/api/json_api_client.dart';
import 'package:quranconnect/live_lessons/live_lesson_api.dart';

const roomId = '00000000-0000-4000-8000-000000000001';
const clientId = '00000000-0000-4000-8000-000000000002';
const offerSdp = 'v=0\r\ns=offer\r\n';

Map<String, Object?> statusJson({String phase = 'open', int id = 7}) => {
  'request_id': id,
  'phase': phase,
  'starts_at': '2026-12-25T10:00:00Z',
  'ends_at': '2026-12-25T10:30:00Z',
  'server_time': '2026-12-25T10:01:00Z',
  'poll_interval_seconds': 3,
  'presence_lease_seconds': 20,
  'participants': {
    for (final role in ['student', 'tutor'])
      role: {'present': true, 'first_joined_at': '2026-12-25T10:00:00Z',
        'last_seen_at': '2026-12-25T10:01:00Z', 'presence_seconds': 4},
  },
};

Map<String, Object?> roomJson({String role = 'student'}) => {
  ...statusJson(),
  'room_id': roomId,
  'role': role,
  'offerer': role == 'tutor',
  'generation': 3,
  'peer_present': true,
  'remote_signal': role == 'student' ? {'type': 'offer', 'sdp': offerSdp} : null,
};

void main() {
  test('new live client IDs are valid distinct UUID v4 values', () {
    final first = newLiveClientId();
    expect(first, matches(RegExp(r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$')));
    expect(newLiveClientId(), isNot(first));
  });

  test('private status and join use token and existing API origin', () async {
    final calls = <String>[];
    final api = DjangoLiveLessonApi(baseUrl: 'https://example.org/api/v1/auth/',
      transport: (method, uri, headers, body) async {
        calls.add('$method ${uri.path}');
        expect(headers['Authorization'], 'Token student-token');
        expect(uri.host, 'example.org');
        if (method == 'GET') return AuthResponse(200, jsonEncode(statusJson()));
        expect(jsonDecode(body!), {'client_id': clientId});
        return AuthResponse(200, jsonEncode(roomJson()));
      });
    final status = await api.status('student-token', 7);
    expect(status.open, isTrue);
    final room = await api.join('student-token', 7, clientId);
    expect(room.remoteSignal!.sdp, offerSdp);
    expect(room.offerer, isFalse);
    expect(calls, ['GET /api/v1/live-lessons/requests/7/', 'POST /api/v1/live-lessons/requests/7/join/']);
  });

  test('signal sends generation, room, client and SDP only; heartbeat sends no SDP', () async {
    final payloads = <Map<String, dynamic>>[];
    final api = DjangoLiveLessonApi(baseUrl: 'https://example.org/api/v1/auth/',
      transport: (method, uri, headers, body) async {
        expect(uri.path, '/api/v1/live-lessons/requests/7/action/');
        payloads.add(jsonDecode(body!) as Map<String, dynamic>);
        return AuthResponse(200, jsonEncode(roomJson(role: 'tutor')));
      });
    final room = LiveRoom.fromJson(roomJson(role: 'tutor'));
    await api.action('tutor-token', 7, clientId, room, 'signal', signal: const LiveSignal('offer', offerSdp));
    await api.action('tutor-token', 7, clientId, room, 'heartbeat');
    expect(payloads.first, {'room_id': roomId, 'client_id': clientId, 'action': 'signal',
      'generation': 3, 'signal_type': 'offer', 'sdp': offerSdp});
    expect(payloads.last, {'room_id': roomId, 'client_id': clientId, 'action': 'heartbeat'});
  });

  test('rejects mismatched lesson and malformed signal response', () async {
    final api = DjangoLiveLessonApi(baseUrl: 'https://example.org/api/v1/auth/',
      transport: (method, uri, headers, body) async =>
        AuthResponse(200, jsonEncode({...roomJson(), 'request_id': 8})));
    await expectLater(api.join('token', 7, clientId), throwsA(isA<AuthException>()));
    expect(() => LiveRoom.fromJson({...roomJson(), 'remote_signal': {'type': 'answer', 'sdp': offerSdp}}),
      throwsFormatException);
  });

  test('known live conflict code survives shared error normalization', () async {
    final api = DjangoLiveLessonApi(baseUrl: 'https://example.org/api/v1/auth/',
      transport: (method, uri, headers, body) async =>
        const AuthResponse(409, '{"code":"live_already_joined","detail":"private"}'));
    await expectLater(api.join('token', 7, clientId),
      throwsA(isA<AuthException>().having((e) => e.code, 'code', 'live_already_joined')));
  });
}
