import '../api/json_api_client.dart';

const _statuses = {'pending', 'scheduled', 'cancelled', 'completed'};
const _phases = {'upcoming', 'in_progress', 'past_due'};

int _positive(Object? value) {
  if (value is! int || value < 1) {
    throw const FormatException('Invalid scheduling identifier');
  }
  return value;
}

DateTime _timestamp(Object? value) {
  if (value is! String ||
      !RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(value)) {
    throw const FormatException('Invalid scheduling timestamp');
  }
  return DateTime.parse(value).toUtc();
}

class LessonTimeRange {
  const LessonTimeRange(this.startsAt, this.endsAt);

  factory LessonTimeRange.fromJson(Map<String, dynamic> json) {
    final start = _timestamp(json['starts_at']);
    final end = _timestamp(json['ends_at']);
    if (!end.isAfter(start)) throw const FormatException('Invalid lesson range');
    return LessonTimeRange(start, end);
  }

  final DateTime startsAt, endsAt;

  bool contains(LessonTimeRange range) =>
      !range.startsAt.isBefore(startsAt) && !range.endsAt.isAfter(endsAt);

  bool overlaps(DateTime start, DateTime end) =>
      startsAt.isBefore(end) && endsAt.isAfter(start);

  Map<String, String> toJson() => {
    'starts_at': startsAt.toUtc().toIso8601String(),
    'ends_at': endsAt.toUtc().toIso8601String(),
  };
}

class AvailabilityWindow {
  const AvailabilityWindow({required this.id, required this.time});
  factory AvailabilityWindow.fromJson(Map<String, dynamic> json) =>
      AvailabilityWindow(id: _positive(json['id']), time: LessonTimeRange.fromJson(json));

  final int id;
  final LessonTimeRange time;
}

class PendingLessonTime {
  const PendingLessonTime({
    required this.time, required this.proposedByRole, required this.isReschedule,
    required this.expired, required this.canAccept, required this.canReject,
    required this.canWithdraw,
  });

  factory PendingLessonTime.fromJson(Map<String, dynamic> json) {
    final role = json['proposed_by_role'] as String;
    final expired = json['expired'] as bool;
    final accept = json['can_accept'] as bool;
    final reject = json['can_reject'] as bool;
    final withdraw = json['can_withdraw'] as bool;
    if (!const {'student', 'tutor'}.contains(role) ||
        (accept && (expired || !reject)) || (withdraw && (accept || reject))) {
      throw const FormatException('Invalid pending schedule permissions');
    }
    return PendingLessonTime(
      time: LessonTimeRange.fromJson(json), proposedByRole: role,
      isReschedule: json['is_reschedule'] as bool, expired: expired,
      canAccept: accept, canReject: reject, canWithdraw: withdraw,
    );
  }

  final LessonTimeRange time;
  final String proposedByRole;
  final bool isReschedule, expired, canAccept, canReject, canWithdraw;
}

class LessonSchedule {
  const LessonSchedule({
    required this.id, required this.requestId, required this.status,
    required this.phase, required this.time, required this.durationMinutes,
    required this.revision, required this.updatedAt, this.pending,
  });

  factory LessonSchedule.fromJson(Map<String, dynamic> json) {
    final status = json['status'] as String;
    final phase = json['phase'] as String;
    final time = LessonTimeRange.fromJson(json);
    final minutes = _positive(json['duration_minutes']);
    final pending = json['pending_proposal'] == null ? null :
        PendingLessonTime.fromJson(json['pending_proposal'] as Map<String, dynamic>);
    if (!_statuses.contains(status) ||
        (status == 'scheduled' ? !_phases.contains(phase) : phase != status) ||
        minutes != time.endsAt.difference(time.startsAt).inMinutes ||
        minutes < 15 || minutes > 120 ||
        (status == 'pending' && pending == null) ||
        (pending != null && (status == 'scheduled' ? !pending.isReschedule :
            status != 'pending' || pending.isReschedule ||
            pending.time.startsAt != time.startsAt || pending.time.endsAt != time.endsAt))) {
      throw const FormatException('Invalid lesson schedule');
    }
    return LessonSchedule(
      id: _positive(json['id']), requestId: _positive(json['request_id']),
      status: status, phase: phase, time: time, durationMinutes: minutes,
      revision: _positive(json['revision']), updatedAt: _timestamp(json['updated_at']),
      pending: pending,
    );
  }

  final int id, requestId, durationMinutes, revision;
  final String status, phase;
  final LessonTimeRange time;
  final DateTime updatedAt;
  final PendingLessonTime? pending;

  String get label => switch (status) {
    'pending' => pending?.expired == true ? 'Proposal expired' : 'Awaiting confirmation',
    'scheduled' => switch (phase) {
      'in_progress' => 'In progress',
      'past_due' => 'Past due',
      _ => 'Confirmed',
    },
    'cancelled' => 'Time cancelled',
    'completed' => 'Completed',
    _ => 'Unknown',
  };
}

class SchedulingRequest {
  const SchedulingRequest({
    required this.id, required this.title, required this.status,
    required this.studentName, required this.scholarName, this.completedAt,
    this.schedule,
  });

  factory SchedulingRequest.fromJson(Map<String, dynamic> json) {
    final id = _positive(json['request_id']);
    final status = json['request_status'] as String;
    final schedule = json['schedule'] == null ? null :
        LessonSchedule.fromJson(json['schedule'] as Map<String, dynamic>);
    if (!const {'Awarded', 'Closed'}.contains(status) ||
        (schedule != null && schedule.requestId != id)) {
      throw const FormatException('Invalid scheduling request');
    }
    return SchedulingRequest(
      id: id, title: json['request_title'] as String, status: status,
      studentName: json['student_name'] as String, scholarName: json['scholar_name'] as String,
      completedAt: json['completed_at'] == null ? null : _timestamp(json['completed_at']),
      schedule: schedule,
    );
  }

  final int id;
  final String title, status, studentName, scholarName;
  final DateTime? completedAt;
  final LessonSchedule? schedule;

  int get revision => schedule?.revision ?? 0;
  String get label => status == 'Closed' ? 'Request closed' : schedule?.label ?? 'Not scheduled';

  String otherParty(bool scholar) => scholar ? studentName : scholarName;

  bool canProposeAt(DateTime now) {
    if (status != 'Awarded') return false;
    final value = schedule;
    if (value == null) return true;
    if (value.status == 'completed') return false;
    if (value.pending != null && value.pending!.time.startsAt.isAfter(now)) return false;
    return value.status != 'scheduled' ||
        value.time.startsAt.isAfter(now) || !value.time.endsAt.isAfter(now);
  }

  bool canCancelAt(DateTime now) => status == 'Awarded' &&
      (schedule?.status == 'pending' ||
       (schedule?.status == 'scheduled' && schedule!.time.startsAt.isAfter(now)));
}

class SchedulingPage<T> {
  const SchedulingPage({required this.items, required this.count, required this.hasNext});

  final List<T> items;
  final int count;
  final bool hasNext;

  factory SchedulingPage.fromJson(Map<String, dynamic> json, T Function(Map<String, dynamic>) parse) {
    final count = json['count'] as int;
    final next = json['next'] as String?;
    final items = (json['results'] as List<dynamic>)
        .map((row) => parse(row as Map<String, dynamic>)).toList();
    if (count < 0 || items.length > count || items.length > 20 ||
        (next != null && items.isEmpty)) {
      throw const FormatException('Invalid schedule page');
    }
    return SchedulingPage(items: List.unmodifiable(items), count: count, hasNext: next != null);
  }
}

abstract interface class SchedulingApi {
  Future<SchedulingPage<SchedulingRequest>> listRequests(String token, {int page = 1});
  Future<SchedulingPage<SchedulingRequest>> listLessons(String token,
      {int page = 1, DateTime? startsAt, DateTime? endsAt, String? status});
  Future<SchedulingRequest> getRequest(String token, int requestId);
  Future<SchedulingPage<AvailabilityWindow>> listAvailability(String token,
      {int? requestId, int page = 1});
  Future<AvailabilityWindow> addAvailability(String token, LessonTimeRange time);
  Future<void> deleteAvailability(String token, int id);
  Future<SchedulingRequest> propose(String token, int requestId, LessonTimeRange time, int revision);
  Future<SchedulingRequest> respond(String token, int requestId, String decision, int revision);
  Future<SchedulingRequest> cancel(String token, int requestId, int revision);
}

class DjangoSchedulingApi implements SchedulingApi {
  const DjangoSchedulingApi({this.baseUrl, this.transport = JsonApiClient.ioTransport});
  final String? baseUrl;
  final AuthTransport transport;

  JsonApiClient get _client => JsonApiClient(baseUrl: baseUrl, transport: transport);
  static const _path = '../scheduling/';

  T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw const AuthException('The server returned an invalid scheduling response.');
    } on TypeError {
      throw const AuthException('The server returned an invalid scheduling response.');
    } on RangeError {
      throw const AuthException('The server returned an invalid scheduling response.');
    }
  }

  String _requestPath(int id) {
    if (id < 1) throw const AuthException('Choose a valid learning request.');
    return '${_path}requests/$id/';
  }

  String _query(int page, [Map<String, String> extra = const {}]) {
    if (page < 1) throw const AuthException('Choose a valid page.');
    return Uri(queryParameters: {'page': '$page', ...extra}).query;
  }

  void _checkTime(LessonTimeRange range, int maximumMinutes) {
    final duration = range.endsAt.difference(range.startsAt);
    if (duration < const Duration(minutes: 15) || duration > Duration(minutes: maximumMinutes)) {
      throw AuthException('Choose a duration between 15 and $maximumMinutes minutes.');
    }
  }

  Future<SchedulingRequest> _readRequest(String token, int id, String method,
      String suffix, {Map<String, Object?>? data}) async {
    final result = await _client.request(method, '${_requestPath(id)}$suffix',
      token: token, expectedStatus: 200, data: data);
    return _parse(() {
      final request = SchedulingRequest.fromJson(result);
      if (request.id != id) throw const FormatException('Unexpected request');
      return request;
    });
  }

  @override
  Future<SchedulingPage<SchedulingRequest>> listRequests(String token, {int page = 1}) async {
    final data = await _client.request('GET', '${_path}requests/?${_query(page)}',
      token: token, expectedStatus: 200);
    return _parse(() => SchedulingPage.fromJson(data, SchedulingRequest.fromJson));
  }

  @override
  Future<SchedulingPage<SchedulingRequest>> listLessons(String token,
      {int page = 1, DateTime? startsAt, DateTime? endsAt, String? status}) async {
    if ((startsAt == null) != (endsAt == null) ||
        (startsAt != null && endsAt != null && (!endsAt.isAfter(startsAt) ||
            endsAt.difference(startsAt) > const Duration(days: 366))) ||
        (status != null && !_statuses.contains(status))) {
      throw const AuthException('Choose a valid calendar range.');
    }
    final query = _query(page, {
      if (startsAt != null) 'starts_at': startsAt.toUtc().toIso8601String(),
      if (endsAt != null) 'ends_at': endsAt.toUtc().toIso8601String(),
      if (status != null) 'status': status,
    });
    final data = await _client.request('GET', '${_path}lessons/?$query',
      token: token, expectedStatus: 200);
    return _parse(() {
      final page = SchedulingPage.fromJson(data, SchedulingRequest.fromJson);
      for (final request in page.items) {
        final schedule = request.schedule;
        if (schedule == null || (status != null && schedule.status != status) ||
            (startsAt != null && endsAt != null && !schedule.time.overlaps(startsAt, endsAt) &&
                !(schedule.pending?.time.overlaps(startsAt, endsAt) ?? false))) {
          throw const FormatException('Unexpected calendar lesson');
        }
      }
      return page;
    });
  }

  @override
  Future<SchedulingRequest> getRequest(String token, int requestId) =>
      _readRequest(token, requestId, 'GET', '');

  @override
  Future<SchedulingPage<AvailabilityWindow>> listAvailability(String token,
      {int? requestId, int page = 1}) async {
    final path = requestId == null ? _path : _requestPath(requestId);
    final data = await _client.request('GET', '${path}availability/?${_query(page)}',
      token: token, expectedStatus: 200);
    return _parse(() => SchedulingPage.fromJson(data, AvailabilityWindow.fromJson));
  }

  @override
  Future<AvailabilityWindow> addAvailability(String token, LessonTimeRange time) async {
    _checkTime(time, 480);
    final data = await _client.request('POST', '${_path}availability/',
      expectedStatus: 201, additionalExpectedStatuses: const {200}, token: token, data: time.toJson());
    return _parse(() {
      final slot = AvailabilityWindow.fromJson(data);
      if (!slot.time.startsAt.isAtSameMomentAs(time.startsAt) ||
          !slot.time.endsAt.isAtSameMomentAs(time.endsAt)) {
        throw const FormatException('Unexpected availability range');
      }
      return slot;
    });
  }

  @override
  Future<void> deleteAvailability(String token, int id) async {
    if (id < 1) throw const AuthException('Choose a valid availability window.');
    await _client.request('DELETE', '${_path}availability/$id/', token: token, expectedStatus: 204);
  }

  @override
  Future<SchedulingRequest> propose(String token, int requestId, LessonTimeRange time, int revision) async {
    _checkTime(time, 120);
    if (revision < 0) throw const AuthException('Refresh the lesson before proposing a time.');
    return _readRequest(token, requestId, 'POST', 'propose/',
      data: {...time.toJson(), 'revision': revision});
  }

  @override
  Future<SchedulingRequest> respond(String token, int requestId, String decision, int revision) {
    if (revision < 1 || !const {'accept', 'reject', 'withdraw'}.contains(decision)) {
      throw const AuthException('Choose a valid scheduling response.');
    }
    return _readRequest(token, requestId, 'POST', 'respond/',
      data: {'decision': decision, 'revision': revision});
  }

  @override
  Future<SchedulingRequest> cancel(String token, int requestId, int revision) {
    if (revision < 1) throw const AuthException('Refresh the lesson before cancelling.');
    return _readRequest(token, requestId, 'POST', 'cancel/', data: {'revision': revision});
  }
}

/// Only known backend codes get specific messages; raw server details stay private.
String scheduleErrorMessage(AuthException error) => switch (error.code) {
  'time_conflict' => 'The student or scholar already has a confirmed lesson at that time. Choose another time.',
  'outside_availability' => 'That time is outside the scholar’s current availability.',
  'stale_schedule' => 'This schedule changed. Review the refreshed details before trying again.',
  'proposal_pending' => 'Respond to or withdraw the existing proposal first.',
  'invalid_time' => 'Choose a valid future time.',
  'availability_overlap' => 'This availability overlaps another window.',
  'escrow_unavailable' => 'This award no longer has an active held payment.',
  _ => error.message,
};
