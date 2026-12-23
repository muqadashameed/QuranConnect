import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/scheduling/scheduling_api.dart';
import 'package:quranconnect/screens/scheduling.dart';

import 'fakes/fake_scheduling_api.dart';

Future<void> mount(WidgetTester tester, Widget screen) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: screen));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

LessonScheduleScreen detail(FakeSchedulingApi api, {VoidCallback? unauthorized}) =>
    LessonScheduleScreen(api: api, token: 'student-token', requestId: 7,
      scholar: false, onUnauthorized: unauthorized ?? () {});

void main() {
  testWidgets('Awarded requests calendar leads to an unscheduled lesson', (tester) async {
    final api = FakeSchedulingApi(request: schedulingFixture());
    await mount(tester, LessonCalendarScreen(api: api, token: 'student-token',
      scholar: false, initialRequests: true, onUnauthorized: () {}));
    expect(find.text('Learn Tajweed'), findsOneWidget);
    expect(find.text('Not scheduled'), findsOneWidget);
    expect(find.byKey(const Key('calendar-availability')), findsNothing);
    await tap(tester, 'schedule-request-7');
    expect(find.byKey(const Key('schedule-propose')), findsOneWidget);
    expect(api.lastRequestId, 7);
    expect(api.lastToken, 'student-token');
  });

  testWidgets('Can navigate calendar weeks and access scholar availability', (tester) async {
    final api = FakeSchedulingApi();
    await mount(tester, LessonCalendarScreen(api: api, token: 'scholar-token',
      scholar: true, onUnauthorized: () {}));
    expect(find.text('No lessons this week'), findsOneWidget);
    await tap(tester, 'calendar-next-week');
    expect(api.listCalls, 2);
    await tap(tester, 'calendar-prev-week');
    expect(api.listCalls, 3);
    await tap(tester, 'calendar-availability');
    expect(find.text('My availability'), findsOneWidget);
    expect(find.byKey(const Key('availability-add')), findsOneWidget);
  });

  testWidgets('Propose a lesson in a declared future availability window', (tester) async {
    final range = futureLessonRange();
    final api = FakeSchedulingApi(request: schedulingFixture(), slots: [
      AvailabilityWindow(id: 2, time: LessonTimeRange(range.startsAt, range.endsAt.add(const Duration(hours: 1)))),
    ]);
    await mount(tester, detail(api));
    await tap(tester, 'schedule-propose');
    expect(find.text('Choose availability'), findsOneWidget);
    await tap(tester, 'choose-window-2');
    expect(find.text('Propose lesson time'), findsOneWidget);
    await tap(tester, 'range-submit');
    expect(api.mutationCalls, 1);
    expect(api.lastRevision, 0);
    expect(api.lastRange!.startsAt.isAtSameMomentAs(range.startsAt), isTrue);
    expect(api.lastRequestId, 7);
    expect(find.text('Awaiting confirmation'), findsOneWidget);
    expect(find.byKey(const Key('schedule-withdraw')), findsOneWidget);
    expect(find.byKey(const Key('schedule-accept')), findsNothing);
  });

  testWidgets('Accepting a proposal requires confirmation and uses latest revision', (tester) async {
    final range = futureLessonRange();
    final api = FakeSchedulingApi(request: schedulingFixture(scheduleStatus: 'pending',
      revision: 4, time: range, pending: pendingFixture(time: range)));
    await mount(tester, detail(api));
    await tap(tester, 'schedule-accept');
    expect(find.text('Confirm lesson time?'), findsOneWidget);
    expect(api.mutationCalls, 0);
    await tap(tester, 'schedule-confirm-action');
    expect(api.lastDecision, 'accept');
    expect(api.lastRevision, 4);
    expect(find.text('Confirmed lesson time'), findsOneWidget);
    expect(find.byKey(const Key('schedule-accept')), findsNothing);
  });

  testWidgets('Declining a reschedule leaves the existing confirmed time visible', (tester) async {
    final range = futureLessonRange();
    final proposed = LessonTimeRange(range.startsAt.add(const Duration(hours: 2)),
      range.endsAt.add(const Duration(hours: 2)));
    final api = FakeSchedulingApi(request: schedulingFixture(scheduleStatus: 'scheduled',
      revision: 5, time: range, pending: pendingFixture(time: proposed, reschedule: true)));
    await mount(tester, detail(api));
    expect(find.text('Confirmed lesson time'), findsOneWidget);
    expect(find.text('Proposed replacement time'), findsOneWidget);
    await tap(tester, 'schedule-reject');
    await tap(tester, 'schedule-confirm-action');
    expect(api.lastDecision, 'reject');
    expect(api.request!.schedule!.time.startsAt, range.startsAt);
    expect(find.text('Confirmed lesson time'), findsOneWidget);
    expect(find.text('Proposed replacement time'), findsNothing);
  });

  testWidgets('Stale schedule refreshes authoritative state without replaying response', (tester) async {
    final range = futureLessonRange();
    final api = FakeSchedulingApi(request: schedulingFixture(scheduleStatus: 'pending',
      revision: 1, time: range, pending: pendingFixture(time: range)));
    api.mutationError = const AuthException('Conflict', statusCode: 409, code: 'stale_schedule');
    await mount(tester, detail(api));
    await tap(tester, 'schedule-accept');
    api.request = schedulingFixture(scheduleStatus: 'scheduled', revision: 2, time: range);
    await tap(tester, 'schedule-confirm-action');
    expect(api.getCalls, 2);
    expect(api.mutationCalls, 1);
    expect(find.textContaining('This schedule changed'), findsOneWidget);
    expect(find.text('Confirmed lesson time'), findsOneWidget);
    expect(find.byKey(const Key('schedule-accept')), findsNothing);
  });

  testWidgets('Cancelling displays escrow warning and does not cancel the award', (tester) async {
    final api = FakeSchedulingApi(request: schedulingFixture(scheduleStatus: 'scheduled', revision: 2));
    await mount(tester, detail(api));
    await tap(tester, 'schedule-cancel');
    expect(find.textContaining('escrow are unchanged'), findsOneWidget);
    await tap(tester, 'schedule-confirm-action');
    expect(api.lastRevision, 2);
    expect(api.request!.status, 'Awarded');
    expect(find.text('Time cancelled'), findsOneWidget);
    expect(find.byKey(const Key('schedule-propose')), findsOneWidget);
  });

  testWidgets('Scholar creates and removes an availability window', (tester) async {
    final api = FakeSchedulingApi();
    await mount(tester, ScholarAvailabilityScreen(api: api, token: 'scholar-token', onUnauthorized: () {}));
    await tap(tester, 'availability-add');
    await tap(tester, 'range-submit');
    expect(api.windows, hasLength(1));
    expect(api.lastToken, 'scholar-token');
    await tap(tester, 'availability-delete-80');
    await tap(tester, 'availability-confirm-delete');
    expect(api.removedId, 80);
    expect(api.windows, isEmpty);
    expect(find.text('No upcoming availability'), findsOneWidget);
  });

  testWidgets('Unverified scholar cannot edit availability', (tester) async {
    final api = FakeSchedulingApi();
    await mount(tester, ScholarAvailabilityScreen(api: api, token: 'scholar-token',
      requiresVerification: true, onUnauthorized: () {}));
    final button = tester.widget<FilledButton>(find.byKey(const Key('availability-add')));
    expect(button.onPressed, isNull);
    expect(find.textContaining('verification is required'), findsOneWidget);
    expect(api.mutationCalls, 0);
  });

  testWidgets('Unauthorized lesson fetch invokes sign out callback', (tester) async {
    final api = FakeSchedulingApi()..fetchError = const AuthException('Expired', statusCode: 401);
    var signOutCalls = 0;
    await mount(tester, detail(api, unauthorized: () { signOutCalls++; }));
    expect(signOutCalls, 1);
  });
}
