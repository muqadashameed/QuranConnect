import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/recitation/recitation_progress_api.dart';
import 'package:quranconnect/screens/recitation_progress.dart';
import 'package:quranconnect/theme.dart';

import 'fakes/fake_recitation_progress.dart';

Future<void> openProgress(WidgetTester tester, FakeRecitationProgressApi api, {
  VoidCallback? onUnauthorized,
  Future<void> Function(RecitationAttempt)? onPractice,
}) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(theme: buildQuranTheme(),
    home: RecitationProgressScreen(api: api, token: 'student',
      onUnauthorized: onUnauthorized ?? () => fail('Unexpected sign out'),
      onPractice: onPractice ?? (_) async {})));
  await tester.pumpAndSettle();
}

Future<void> reveal(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 400,
      scrollable: find.byType(Scrollable).first, maxScrolls: 60);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Empty student progress shows no fabricated scores or attempts', (tester) async {
    final api = FakeRecitationProgressApi();
    await openProgress(tester, api);
    expect(find.text('My Quran Progress'), findsOneWidget);
    expect(find.text('Average word match'), findsOneWidget);
    expect(find.text('—'), findsWidgets);
    final empty = find.text('No saved attempts yet');
    await reveal(tester, empty);
    expect(empty, findsOneWidget);
    expect(api.progressToken, 'student');
  });

  testWidgets('Saved dashboard supports time zone and retrying a passage', (tester) async {
    final attempt = practiceFixture(endAyah: 2);
    final api = FakeRecitationProgressApi()..attempts.add(attempt);
    RecitationAttempt? practiced;
    await openProgress(tester, api, onPractice: (row) async { practiced = row; });
    expect(find.text('50%'), findsWidgets);
    await tester.tap(find.byKey(const Key('progress-timezone')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use Pakistan time'));
    await tester.pumpAndSettle();
    expect(api.requestedTimezone, 'Asia/Karachi');
    final retry = find.byKey(Key('progress-practice-${attempt.id}'));
    await reveal(tester, retry);
    expect(find.text('Al-Fatihah (1) · Ayahs 1–2'), findsOneWidget);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(practiced?.id, attempt.id);
    expect(practiced?.endAyah, 2);
  });

  testWidgets('Deletion requires confirmation and recomputes saved history', (tester) async {
    final attempt = practiceFixture();
    final api = FakeRecitationProgressApi()..attempts.add(attempt);
    await openProgress(tester, api);
    final delete = find.byKey(Key('progress-delete-${attempt.id}'));
    await reveal(tester, delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(api.deletedIds, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('progress-delete-confirm')));
    await tester.pumpAndSettle();
    expect(api.deletedIds, [attempt.id]);
    final empty = find.text('No saved attempts yet');
    if (empty.evaluate().isEmpty) {
      await tester.drag(find.byKey(const Key('progress-scroll')), const Offset(0, 2000));
      await tester.pumpAndSettle();
    }
    await reveal(tester, empty);
    expect(empty, findsOneWidget);
  });

  testWidgets('Load more requests only the next page', (tester) async {
    final api = FakeRecitationProgressApi()
      ..attempts.addAll(List.generate(21, (index) => practiceFixture(number: index + 1)));
    await openProgress(tester, api);
    final more = find.byKey(const Key('progress-load-more'));
    await reveal(tester, more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(api.requestedOffsets, [0, 20]);
    expect(more, findsNothing);
    final last = find.byKey(Key('progress-practice-${practiceFixture(number: 21).id}'));
    await reveal(tester, last);
    expect(last, findsOneWidget);
  });

  testWidgets('Session expiration redirects rather than showing private history', (tester) async {
    var expired = 0;
    final api = FakeRecitationProgressApi()
      ..progressError = const AuthException('Expired', statusCode: 401);
    await openProgress(tester, api, onUnauthorized: () => expired++);
    expect(expired, 1);
    expect(find.text('Practice history'), findsNothing);
  });
}
