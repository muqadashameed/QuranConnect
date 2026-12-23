import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/scheduling/scheduling_api.dart';

Map<String, dynamic> windowJson() => {
  'id': 2, 'starts_at': '2026-12-24T15:00:00+05:00',
  'ends_at': '2026-12-24T16:00:00+05:00',
};

Map<String, dynamic> requestJson({String status = 'scheduled', int revision = 2}) => {
  'request_id': 7, 'request_title': 'Learn Tajweed', 'request_status': 'Awarded',
  'student_name': 'Student', 'scholar_name': 'Scholar', 'completed_at': null,
  'schedule': {
    'id': 10, 'request_id': 7, 'status': status,
    'phase': status == 'scheduled' ? 'upcoming' : status,
    'starts_at': '2026-12-24T15:00:00+05:00', 'ends_at': '2026-12-24T16:00:00+05:00',
    'duration_minutes': 60, 'revision': revision, 'updated_at': '2026-12-23T10:00:00Z',
    'pending_proposal': status == 'pending' ? {
      'starts_at': '2026-12-24T10:00:00Z', 'ends_at': '2026-12-24T11:00:00Z',
      'proposed_by_role': 'tutor', 'is_reschedule': false, 'expired': false,
      'can_accept': true, 'can_reject': true, 'can_withdraw': false,
    } : null,
  },
};

Map<String, dynamic> pageJson(List<Map<String, dynamic>> items, {String? next}) =>
    {'count': items.length, 'next': next, 'previous': null, 'results': items};

void main() {
  const base = 'https://qc.example/api/v1/auth/';
  final range = LessonTimeRange(DateTime.utc(2026, 12, 24, 10), DateTime.utc(2026, 12, 24, 11));

  test('Calendar query uses UTC, authentication and server pagination', () async {
    final api = DjangoSchedulingApi(baseUrl: base, transport: (method, uri, headers, body) async {
      expect(method, 'GET');
      expect(uri.path, '/api/v1/scheduling/lessons/');
      expect(uri.queryParameters, {
        'page': '2', 'starts_at': range.startsAt.toIso8601String(),
        'ends_at': range.endsAt.toIso8601String(), 'status': 'scheduled',
      });
      expect(headers['Authorization'], 'Token test-token');
      expect(body, isNull);
      return AuthResponse(200, jsonEncode(pageJson([requestJson()], next: 'https://other.example/page=3')));
    });
    final page = await api.listLessons('test-token', page: 2,
      startsAt: range.startsAt, endsAt: range.endsAt, status: 'scheduled');
    expect(page.hasNext, isTrue);
    expect(page.items.single.schedule!.time.startsAt, range.startsAt);
    expect(page.items.single.schedule!.durationMinutes, 60);
  });

  test('Unscheduled awarded request retains revision zero', () async {
    final api = DjangoSchedulingApi(baseUrl: base, transport: (method, uri, headers, body) async {
      expect(uri.path, '/api/v1/scheduling/requests/');
      return AuthResponse(200, jsonEncode(pageJson([{...requestJson(), 'schedule': null}])));
    });
    final request = (await api.listRequests('token')).items.single;
    expect(request.revision, 0);
    expect(request.label, 'Not scheduled');
  });

  test('Proposal serializes only times and current revision', () async {
    final api = DjangoSchedulingApi(baseUrl: base, transport: (method, uri, headers, body) async {
      expect(method, 'POST');
      expect(uri.path, '/api/v1/scheduling/requests/7/propose/');
      expect(headers['Authorization'], 'Token a');
      expect(jsonDecode(body!), {...range.toJson(), 'revision': 0});
      return AuthResponse(200, jsonEncode(requestJson(status: 'pending', revision: 1)));
    });
    final result = await api.propose('a', 7, range, 0);
    expect(result.revision, 1);
    expect(result.schedule!.pending!.canAccept, isTrue);
  });

  test('Respond and cancel use server revisions', () async {
    final api = DjangoSchedulingApi(baseUrl: base, transport: (method, uri, headers, body) async {
      if (uri.path.endsWith('respond/')) {
        expect(jsonDecode(body!), {'decision': 'accept', 'revision': 1});
        return AuthResponse(200, jsonEncode(requestJson()));
      }
      expect(uri.path, '/api/v1/scheduling/requests/7/cancel/');
      expect(jsonDecode(body!), {'revision': 2});
      return AuthResponse(200, jsonEncode(requestJson(status: 'cancelled', revision: 3)));
    });
    final accepted = await api.respond('token', 7, 'accept', 1);
    expect(accepted.schedule!.status, 'scheduled');
    final cancelled = await api.cancel('token', 7, accepted.revision);
    expect(cancelled.schedule!.status, 'cancelled');
  });

  test('Availability supports owned and awarded request lists, create and delete', () async {
    final calls = <String>[];
    final api = DjangoSchedulingApi(baseUrl: base, transport: (method, uri, headers, body) async {
      calls.add('$method ${uri.path}');
      if (method == 'DELETE') return const AuthResponse(204, '');
      if (method == 'POST') {
        expect(jsonDecode(body!), range.toJson());
        return AuthResponse(201, jsonEncode(windowJson()));
      }
      return AuthResponse(200, jsonEncode(pageJson([windowJson()])));
    });
    expect((await api.listAvailability('t')).items.single.id, 2);
    expect((await api.listAvailability('t', requestId: 7)).items.single.id, 2);
    final slot = await api.addAvailability('t', LessonTimeRange(range.startsAt.toLocal(), range.endsAt.toLocal()));
    await api.deleteAvailability('t', slot.id);
    expect(calls, [
      'GET /api/v1/scheduling/availability/',
      'GET /api/v1/scheduling/requests/7/availability/',
      'POST /api/v1/scheduling/availability/',
      'DELETE /api/v1/scheduling/availability/2/',
    ]);
  });

  test('Known conflict code preserved and unknown server text not displayed', () async {
    final api = DjangoSchedulingApi(baseUrl: base, transport: (_, _, _, _) async =>
        const AuthResponse(409, '{"code":"time_conflict","detail":"private server detail"}'));
    try {
      await api.respond('t', 7, 'accept', 1);
      fail('Expected a scheduling conflict');
    } on AuthException catch (error) {
      expect(error.statusCode, 409);
      expect(error.code, 'time_conflict');
      expect(scheduleErrorMessage(error), contains('already has a confirmed lesson'));
      expect(scheduleErrorMessage(error), isNot(contains('private server detail')));
    }
  });

  test('Malformed ranges and wrong request identity fail closed', () async {
    final api = DjangoSchedulingApi(baseUrl: base, transport: (_, _, _, _) async =>
        AuthResponse(200, jsonEncode(requestJson())));
    await expectLater(api.getRequest('t', 8), throwsA(isA<AuthException>()));
    final malformed = requestJson();
    (malformed['schedule'] as Map<String, dynamic>)['ends_at'] = '2026-12-24T11:00:00';
    expect(() => SchedulingRequest.fromJson(malformed), throwsFormatException);
  });

  test('Invalid calendar bounds and duration do not reach server', () async {
    var calls = 0;
    final api = DjangoSchedulingApi(baseUrl: base, transport: (_, _, _, _) async {
      calls++;
      return const AuthResponse(500, '');
    });
    await expectLater(api.listLessons('t', startsAt: range.startsAt), throwsA(isA<AuthException>()));
    await expectLater(api.propose('t', 7, LessonTimeRange(range.startsAt, range.startsAt), 0),
      throwsA(isA<AuthException>()));
    expect(calls, 0);
  });
}
