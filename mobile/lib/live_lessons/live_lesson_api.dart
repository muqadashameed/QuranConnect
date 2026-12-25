import 'dart:convert';
import 'dart:math';

import '../api/json_api_client.dart';

final _uuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

String newLiveClientId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

DateTime _time(Object? value) {
  if (value is! String ||
      !RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(value)) {
    throw const FormatException('Invalid UTC timestamp');
  }
  return DateTime.parse(value).toUtc();
}

class LivePresence {
  const LivePresence({
    required this.present, required this.seconds, this.firstJoinedAt, this.lastSeenAt,
  });

  factory LivePresence.fromJson(Map<String, dynamic> json) {
    final seconds = json['presence_seconds'] as int;
    final first = json['first_joined_at'] == null ? null : _time(json['first_joined_at']);
    final last = json['last_seen_at'] == null ? null : _time(json['last_seen_at']);
    final present = json['present'] as bool;
    if (seconds < 0 || seconds > 7200 || (present && (first == null || last == null)) ||
        (first != null && last != null && last.isBefore(first))) {
      throw const FormatException('Invalid presence');
    }
    return LivePresence(present: present, seconds: seconds,
      firstJoinedAt: first, lastSeenAt: last);
  }

  final bool present;
  final int seconds;
  final DateTime? firstJoinedAt, lastSeenAt;
}

class LiveLessonStatus {
  const LiveLessonStatus({
    required this.requestId, required this.phase, required this.serverTime,
    required this.pollSeconds, required this.leaseSeconds, required this.participants,
    this.startsAt, this.endsAt,
  });

  factory LiveLessonStatus.fromJson(Map<String, dynamic> json) {
    final id = json['request_id'] as int;
    final phase = json['phase'] as String;
    final server = _time(json['server_time']);
    final start = json['starts_at'] == null ? null : _time(json['starts_at']);
    final end = json['ends_at'] == null ? null : _time(json['ends_at']);
    final poll = json['poll_interval_seconds'] as int;
    final lease = json['presence_lease_seconds'] as int;
    final participants = json['participants'] as Map<String, dynamic>;
    if (id < 1 || !const {'not_scheduled', 'upcoming', 'open', 'ended', 'unavailable'}.contains(phase) ||
        (start == null) != (end == null) ||
        (start != null && end != null && !end.isAfter(start)) ||
        (phase == 'open' && (start == null || end == null ||
            server.isBefore(start) || !server.isBefore(end))) ||
        poll < 1 || poll > 10 || lease < poll * 2 || lease > 60) {
      throw const FormatException('Invalid live lesson status');
    }
    return LiveLessonStatus(requestId: id, phase: phase,
      serverTime: server, startsAt: start, endsAt: end, pollSeconds: poll,
      leaseSeconds: lease, participants: Map.unmodifiable({
        for (final role in ['student', 'tutor'])
          role: LivePresence.fromJson(participants[role] as Map<String, dynamic>),
      }));
  }

  final int requestId, pollSeconds, leaseSeconds;
  final String phase;
  final DateTime serverTime;
  final DateTime? startsAt, endsAt;
  final Map<String, LivePresence> participants;

  bool get open => phase == 'open';
}

class LiveSignal {
  const LiveSignal(this.type, this.sdp);
  factory LiveSignal.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String;
    final sdp = json['sdp'] as String;
    if (!const {'offer', 'answer'}.contains(type) ||
        !(sdp.startsWith('v=0\r\n') || sdp.startsWith('v=0\n')) ||
        sdp.contains('\u0000') || utf8.encode(sdp).length > 65536) {
      throw const FormatException('Invalid session description');
    }
    return LiveSignal(type, sdp);
  }
  final String type, sdp;
}

class LiveRoom {
  const LiveRoom({
    required this.status, required this.roomId, required this.generation,
    required this.role, required this.peerPresent, this.remoteSignal,
  });

  factory LiveRoom.fromJson(Map<String, dynamic> json) {
    final status = LiveLessonStatus.fromJson(json);
    final id = json['room_id'] as String;
    final generation = json['generation'] as int;
    final role = json['role'] as String;
    final offerer = json['offerer'] as bool;
    final peerPresent = json['peer_present'] as bool;
    final signal = json['remote_signal'] == null ? null :
        LiveSignal.fromJson(json['remote_signal'] as Map<String, dynamic>);
    if (!status.open || !_uuidPattern.hasMatch(id) || generation < 1 ||
        !const {'student', 'tutor'}.contains(role) || offerer != (role == 'tutor') ||
        peerPresent != status.participants[role == 'tutor' ? 'student' : 'tutor']!.present ||
        (signal != null && (!peerPresent || signal.type != (offerer ? 'answer' : 'offer')))) {
      throw const FormatException('Invalid live room');
    }
    return LiveRoom(status: status, roomId: id, generation: generation,
      role: role, peerPresent: peerPresent, remoteSignal: signal);
  }

  final LiveLessonStatus status;
  final String roomId, role;
  final int generation;
  final bool peerPresent;
  final LiveSignal? remoteSignal;
  bool get offerer => role == 'tutor';
}

abstract interface class LiveLessonApi {
  Future<LiveLessonStatus> status(String token, int requestId);
  Future<LiveRoom> join(String token, int requestId, String clientId);
  Future<LiveRoom> action(String token, int requestId, String clientId, LiveRoom room,
    String action, {LiveSignal? signal});
}

class DjangoLiveLessonApi implements LiveLessonApi {
  const DjangoLiveLessonApi({this.baseUrl, this.transport = JsonApiClient.ioTransport});
  final String? baseUrl;
  final AuthTransport transport;

  JsonApiClient get _client => JsonApiClient(baseUrl: baseUrl, transport: transport,
    requestTimeout: const Duration(seconds: 7));

  String _path(int id) {
    if (id < 1) throw const AuthException('Choose a valid learning request.');
    return '../live-lessons/requests/$id/';
  }

  T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw const AuthException('The server returned an invalid live lesson response.');
    } on TypeError {
      throw const AuthException('The server returned an invalid live lesson response.');
    }
  }

  @override
  Future<LiveLessonStatus> status(String token, int requestId) async {
    final data = await _client.request('GET', _path(requestId), token: token, expectedStatus: 200);
    return _parse(() {
      final value = LiveLessonStatus.fromJson(data);
      if (value.requestId != requestId) throw const FormatException('Unexpected lesson');
      return value;
    });
  }

  Future<LiveRoom> _post(String token, int requestId, String suffix,
      Map<String, Object?> data, {String? roomId}) async {
    final json = await _client.request('POST', '${_path(requestId)}$suffix',
      token: token, expectedStatus: 200, data: data);
    return _parse(() {
      final value = LiveRoom.fromJson(json);
      if (value.status.requestId != requestId || (roomId != null && roomId != value.roomId)) {
        throw const FormatException('Unexpected room');
      }
      return value;
    });
  }

  @override
  Future<LiveRoom> join(String token, int requestId, String clientId) {
    if (!_uuidPattern.hasMatch(clientId)) throw const AuthException('Invalid live client.');
    return _post(token, requestId, 'join/', {'client_id': clientId});
  }

  @override
  Future<LiveRoom> action(String token, int requestId, String clientId, LiveRoom room,
      String action, {LiveSignal? signal}) {
    if (!_uuidPattern.hasMatch(clientId) || room.status.requestId != requestId ||
        !const {'heartbeat', 'signal', 'reset', 'leave'}.contains(action) ||
        (action == 'signal') != (signal != null)) {
      throw const AuthException('Invalid live lesson action.');
    }
    return _post(token, requestId, 'action/', {
      'room_id': room.roomId,
      'client_id': clientId,
      'action': action,
      if (action == 'signal' || action == 'reset') 'generation': room.generation,
      'signal_type': ?signal?.type,
      'sdp': ?signal?.sdp,
    }, roomId: room.roomId);
  }
}

String liveLessonError(AuthException error) => switch (error.code) {
  'live_upcoming' => 'The lesson has not started yet.',
  'live_ended' => 'The scheduled lesson time has ended.',
  'live_not_scheduled' => 'A confirmed lesson time is required.',
  'live_already_joined' => 'You are already joined on another device. Leave there or wait 20 seconds.',
  'live_session_expired' => 'Your live session expired. Join again.',
  'stale_live_room' => 'The lesson room changed. Refresh and join again.',
  'stale_live_generation' => 'The connection changed. Reconnect and try again.',
  'live_peer_absent' => 'Wait for the other participant to join.',
  'live_offer_missing' => 'Waiting for the scholar to connect.',
  'live_signal_exists' => 'Reconnect before starting a new connection.',
  'escrow_unavailable' || 'not_awarded' || 'scholar_unavailable' =>
    'This lesson is no longer available. Check its schedule and award.',
  _ => error.message,
};
