import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/screens/live_lesson.dart';
import 'package:quranconnect/screens/scheduling.dart';

import 'fakes/fake_live_lesson.dart';
import 'fakes/fake_scheduling_api.dart';

void main() {
  testWidgets('confirmed scheduling request opens private live lobby', (tester) async {
    final api = FakeSchedulingApi(request: schedulingFixture(scheduleStatus: 'scheduled', revision: 2));
    final live = FakeLiveApi()..phase = 'upcoming';
    await tester.pumpWidget(MaterialApp(home: LessonScheduleScreen(api: api, liveApi: live,
      token: 'token', requestId: 7, scholar: false, onUnauthorized: () {})));
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('schedule-live'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Live lesson'), findsOneWidget);
    expect(find.text('Lesson has not started'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('live-join-video'))).onPressed, isNull);
    expect(live.joins, 0);
  });

  testWidgets('open lobby joins only on tap, offers controls, and leaves without payment', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = FakeLiveApi();
    final media = FakeLiveMedia();
    await tester.pumpWidget(MaterialApp(home: LiveLessonScreen(api: api, token: 'token',
      requestId: 7, title: 'Learn Tajweed', otherName: 'Scholar', scholar: false,
      onUnauthorized: () {}, mediaFactory: () => media)));
    await tester.pumpAndSettle();
    expect(media.prepared, isFalse);
    final join = find.byKey(const Key('live-join-video'));
    await tester.ensureVisible(join);
    await tester.tap(join);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live-call')), findsOneWidget);
    expect(find.text('Waiting for scholar'), findsOneWidget);
    final mic = find.byKey(const Key('live-mic'));
    await tester.ensureVisible(mic);
    await tester.tap(mic);
    await tester.pumpAndSettle();
    expect(media.mic, isFalse);
    final leave = find.byKey(const Key('live-leave'));
    await tester.ensureVisible(leave);
    await tester.tap(leave);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live-lobby')), findsOneWidget);
    expect(media.disposed, isTrue);
    expect(api.actions, contains('leave'));
    expect(find.textContaining('Escrow is unchanged'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
