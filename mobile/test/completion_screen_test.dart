import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/screens/lesson_completion.dart';

import 'fakes/fake_completion_api.dart';

Future<void> openCompletion(WidgetTester tester, FakeCompletionApi api, {
  bool scholar = false, VoidCallback? onUnauthorized,
}) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: LessonCompletionScreen(
    api: api, token: 'session', requestId: 7, scholar: scholar,
    onUnauthorized: onUnauthorized ?? () => fail('Unexpected sign-out'),
  )));
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Preview shows exact amount and cancellation makes no write', (tester) async {
    final api = FakeCompletionApi();
    await openCompletion(tester, api);
    expect(find.text('Awaiting confirmation'), findsOneWidget);
    expect(find.text('USD 12.50'), findsOneWidget);
    await tapVisible(tester, 'completion-start');
    expect(find.byKey(const Key('completion-confirm-amount')), findsOneWidget);
    expect(find.textContaining('Your wallet will not be charged again'), findsOneWidget);
    await tapVisible(tester, 'completion-cancel');
    expect(api.writeCalls, 0);
    expect(find.text('Awaiting confirmation'), findsOneWidget);
  });

  testWidgets('Student completion shows the released receipt and unchanged balance', (tester) async {
    final api = FakeCompletionApi();
    await openCompletion(tester, api);
    await tapVisible(tester, 'completion-start');
    await tapVisible(tester, 'completion-confirm');
    expect(api.writeCalls, 1);
    expect(api.lastToken, 'session');
    expect(api.lastRequestId, 7);
    expect(find.text('Lesson completed'), findsOneWidget);
    expect(find.text('Available balance: USD 87.50'), findsOneWidget);
    expect(find.text('Total held in escrow: USD 0.00'), findsOneWidget);
    expect(find.byKey(const Key('completion-start')), findsNothing);
  });

  testWidgets('Scholar can view awaiting confirmation and refreshed earnings without a release button', (tester) async {
    final api = FakeCompletionApi(scholar: true);
    await openCompletion(tester, api, scholar: true);
    expect(find.text('The student must confirm lesson completion.'), findsOneWidget);
    expect(find.byKey(const Key('completion-start')), findsNothing);
    api.completed = true;
    await tapVisible(tester, 'completion-refresh');
    expect(find.text('Lesson completed'), findsOneWidget);
    expect(find.text('Available earnings: USD 12.50'), findsOneWidget);
    expect(find.byKey(const Key('completion-start')), findsNothing);
    expect(api.writeCalls, 0);
  });

  testWidgets('Frozen escrow blocks student confirmation', (tester) async {
    final api = FakeCompletionApi()..state = 'frozen';
    await openCompletion(tester, api);
    expect(find.text('Escrow frozen'), findsOneWidget);
    expect(find.byKey(const Key('completion-blocker')), findsOneWidget);
    expect(find.byKey(const Key('completion-start')), findsNothing);
    expect(api.writeCalls, 0);
  });

  testWidgets('Lost successful response reconciles receipt without another payment', (tester) async {
    final api = FakeCompletionApi()..loseResponse = true;
    await openCompletion(tester, api);
    await tapVisible(tester, 'completion-start');
    await tapVisible(tester, 'completion-confirm');
    expect(api.getCalls, 2);
    expect(api.writeCalls, 1);
    expect(find.text('Lesson completed'), findsOneWidget);
    expect(find.text('Completion confirmed after refreshing.'), findsOneWidget);
    expect(find.byKey(const Key('completion-start')), findsNothing);
  });

  testWidgets('Failed write and failed refresh disable stale confirmation until a fresh preview', (tester) async {
    final api = FakeCompletionApi()
      ..writeError = const AuthException('Connection lost')
      ..failRefreshAfterWrite = true;
    await openCompletion(tester, api);
    await tapVisible(tester, 'completion-start');
    await tapVisible(tester, 'completion-confirm');
    expect(api.writeCalls, 1);
    expect(find.byKey(const Key('completion-error')), findsOneWidget);
    final button = find.byKey(const Key('completion-start'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    api.getError = null;
    await tapVisible(tester, 'completion-refresh');
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    expect(api.writeCalls, 1);
  });

  testWidgets('In-flight confirmation prevents another release', (tester) async {
    final gate = Completer<void>();
    final api = FakeCompletionApi()..writeGate = gate;
    await openCompletion(tester, api);
    await tapVisible(tester, 'completion-start');
    await tester.tap(find.byKey(const Key('completion-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(api.writeCalls, 1);
    expect(tester.widget<FilledButton>(find.byKey(const Key('completion-start'))).onPressed, isNull);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Lesson completed'), findsOneWidget);
    expect(api.writeCalls, 1);
  });

  testWidgets('Released escrow without receipt does not claim lesson completion', (tester) async {
    final api = FakeCompletionApi()..state = 'released';
    await openCompletion(tester, api);
    expect(find.text('Escrow released'), findsOneWidget);
    expect(find.text('Lesson completed'), findsNothing);
    expect(find.byKey(const Key('completion-start')), findsNothing);
  });

  testWidgets('Expired completion session invokes sign-out callback', (tester) async {
    final api = FakeCompletionApi()..getError = const AuthException('Expired', statusCode: 401);
    var unauthorized = 0;
    await openCompletion(tester, api, onUnauthorized: () { unauthorized++; });
    expect(unauthorized, 1);
    expect(find.byKey(const Key('completion-start')), findsNothing);
  });
}
