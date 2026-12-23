import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/scheduling/scheduling_api.dart';

LessonTimeRange futureLessonRange() {
  final day = DateTime.now().add(const Duration(days: 2));
  final start = DateTime(day.year, day.month, day.day, 14).toUtc();
  return LessonTimeRange(start, start.add(const Duration(minutes: 30)));
}

SchedulingRequest schedulingFixture({
  String? scheduleStatus, int revision = 1, PendingLessonTime? pending,
  LessonTimeRange? time, String requestStatus = 'Awarded',
}) {
  final range = time ?? futureLessonRange();
  return SchedulingRequest(
    id: 7, title: 'Learn Tajweed', status: requestStatus,
    studentName: 'Test Learner', scholarName: 'Test Scholar',
    schedule: scheduleStatus == null ? null : LessonSchedule(
      id: 101, requestId: 7, status: scheduleStatus,
      phase: scheduleStatus == 'scheduled' ? 'upcoming' : scheduleStatus,
      time: range, durationMinutes: range.endsAt.difference(range.startsAt).inMinutes,
      revision: revision, updatedAt: DateTime.now().toUtc(), pending: pending,
    ),
  );
}

PendingLessonTime pendingFixture({LessonTimeRange? time, bool reschedule = false, bool mine = false}) =>
    PendingLessonTime(time: time ?? futureLessonRange(), proposedByRole: mine ? 'student' : 'tutor',
      isReschedule: reschedule, expired: false, canAccept: !mine, canReject: !mine, canWithdraw: mine);

class FakeSchedulingApi implements SchedulingApi {
  FakeSchedulingApi({this.request, List<AvailabilityWindow> slots = const []}) : windows = List.of(slots);

  SchedulingRequest? request;
  final List<AvailabilityWindow> windows;
  String? lastToken, lastDecision;
  int? lastRevision, lastRequestId, removedId;
  LessonTimeRange? lastRange;
  int getCalls = 0, listCalls = 0, requestCalls = 0, mutationCalls = 0;
  AuthException? mutationError, fetchError;

  SchedulingPage<T> _page<T>(List<T> items) =>
      SchedulingPage(items: items, count: items.length, hasNext: false);

  @override
  Future<SchedulingPage<SchedulingRequest>> listRequests(String token, {int page = 1}) async {
    lastToken = token;
    requestCalls++;
    if (fetchError != null) throw fetchError!;
    final value = request;
    return _page([if (value != null) value]);
  }

  @override
  Future<SchedulingPage<SchedulingRequest>> listLessons(String token,
      {int page = 1, DateTime? startsAt, DateTime? endsAt, String? status}) async {
    lastToken = token;
    listCalls++;
    if (fetchError != null) throw fetchError!;
    final value = request;
    final lesson = value?.schedule;
    if (value == null || lesson == null || (status != null && lesson.status != status) ||
        (startsAt != null && endsAt != null && !lesson.time.overlaps(startsAt, endsAt) &&
            !(lesson.pending?.time.overlaps(startsAt, endsAt) ?? false))) {
      return _page<SchedulingRequest>([]);
    }
    return _page([value]);
  }

  @override
  Future<SchedulingRequest> getRequest(String token, int requestId) async {
    lastToken = token;
    lastRequestId = requestId;
    getCalls++;
    if (fetchError != null) throw fetchError!;
    if (request == null) throw const AuthException('Not found', statusCode: 404);
    return request!;
  }

  @override
  Future<SchedulingPage<AvailabilityWindow>> listAvailability(String token,
      {int? requestId, int page = 1}) async {
    lastToken = token;
    lastRequestId = requestId;
    if (fetchError != null) throw fetchError!;
    return _page(List.of(windows));
  }

  @override
  Future<AvailabilityWindow> addAvailability(String token, LessonTimeRange time) async {
    lastToken = token;
    lastRange = time;
    mutationCalls++;
    if (mutationError != null) throw mutationError!;
    final slot = AvailabilityWindow(id: 80, time: time);
    windows.add(slot);
    return slot;
  }

  @override
  Future<void> deleteAvailability(String token, int id) async {
    lastToken = token;
    removedId = id;
    mutationCalls++;
    if (mutationError != null) throw mutationError!;
    windows.removeWhere((slot) => slot.id == id);
  }

  @override
  Future<SchedulingRequest> propose(String token, int requestId, LessonTimeRange time, int revision) async {
    lastToken = token;
    lastRequestId = requestId;
    lastRevision = revision;
    lastRange = time;
    mutationCalls++;
    if (mutationError != null) throw mutationError!;
    final reschedule = request?.schedule?.status == 'scheduled';
    request = schedulingFixture(scheduleStatus: reschedule ? 'scheduled' : 'pending',
      revision: revision + 1, time: reschedule ? request!.schedule!.time : time,
      pending: pendingFixture(time: time, mine: true, reschedule: reschedule));
    return request!;
  }

  @override
  Future<SchedulingRequest> respond(String token, int requestId, String decision, int revision) async {
    lastToken = token;
    lastRequestId = requestId;
    lastRevision = revision;
    lastDecision = decision;
    mutationCalls++;
    if (mutationError != null) throw mutationError!;
    final lesson = request!.schedule!;
    final proposal = lesson.pending!;
    final accepted = decision == 'accept';
    request = schedulingFixture(scheduleStatus: accepted || proposal.isReschedule ? 'scheduled' : 'cancelled',
      revision: revision + 1, time: accepted ? proposal.time : lesson.time);
    return request!;
  }

  @override
  Future<SchedulingRequest> cancel(String token, int requestId, int revision) async {
    lastToken = token;
    lastRequestId = requestId;
    lastRevision = revision;
    mutationCalls++;
    if (mutationError != null) throw mutationError!;
    request = schedulingFixture(scheduleStatus: 'cancelled',
      revision: revision + 1, time: request!.schedule!.time);
    return request!;
  }
}
