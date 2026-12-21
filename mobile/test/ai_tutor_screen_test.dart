import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/ai_tutor/ai_tutor_api.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/screens/ai_tutor.dart';
import 'package:quranconnect/theme.dart';

import 'fakes/fake_ai_tutor_api.dart';

Finder selectable(String text) => find.byWidgetPredicate(
  (widget) => widget is SelectableText && widget.data == text,
);

Future<void> openTutor(WidgetTester tester, FakeAiTutorApi api, {
  VoidCallback? onUnauthorized,
}) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    theme: buildQuranTheme(),
    home: AiTutorScreen(api: api, token: 'session',
      onUnauthorized: onUnauthorized ?? () => fail('Unexpected sign-out')),
  ));
  await tester.pumpAndSettle();
}

Future<void> send(WidgetTester tester, String question) async {
  await tester.enterText(find.byKey(const Key('tutor-question')), question);
  await tester.tap(find.byKey(const Key('tutor-send')));
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('A question shows the returned answer and expandable source excerpts', (tester) async {
    final api = FakeAiTutorApi();
    await openTutor(tester, api);
    await send(tester, '  What is patience?  ');
    expect(api.questions, ['What is patience?']);
    expect(api.lastToken, 'session');
    expect(selectable('What is patience?'), findsOneWidget);
    expect(selectable(tutorFixture.answer), findsOneWidget);
    expect(find.text('Quran 2:153'), findsOneWidget);
    expect(find.text('Sahih al-Bukhari, Hadith 1'), findsOneWidget);
    await tapVisible(tester, 'tutor-reference-quran:2:153');
    expect(selectable('Fixture Quran excerpt'), findsOneWidget);
    expect(selectable('Fixture Arabic'), findsOneWidget);
    expect(find.text(tutorFixture.disclaimer), findsOneWidget);
  });

  testWidgets('Empty question does not send and suggestion sends a full question', (tester) async {
    final api = FakeAiTutorApi();
    await openTutor(tester, api);
    await tester.tap(find.byKey(const Key('tutor-send')));
    await tester.pumpAndSettle();
    expect(api.questions, isEmpty);
    expect(find.text('Enter a question between 3 and 500 characters.'), findsOneWidget);
    await tapVisible(tester, 'tutor-suggestion-0');
    expect(api.questions, ['What does the Quran teach about patience?']);
    expect(selectable(tutorFixture.answer), findsOneWidget);
  });

  testWidgets('Loading prevents duplicate sends and clearing a pending question', (tester) async {
    final api = FakeAiTutorApi()..gate = Completer<TutorAnswer>();
    await openTutor(tester, api);
    await tester.enterText(find.byKey(const Key('tutor-question')), 'What is patience?');
    await tester.tap(find.byKey(const Key('tutor-send')));
    await tester.pump();
    expect(find.byKey(const Key('tutor-loading')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('tutor-send'))).onPressed, isNull);
    expect(tester.widget<IconButton>(find.byKey(const Key('tutor-clear'))).onPressed, isNull);
    expect(api.questions.length, 1);
    api.gate!.complete(tutorFixture);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tutor-loading')), findsNothing);
    expect(selectable(tutorFixture.answer), findsOneWidget);
  });

  testWidgets('Insufficient evidence shows no invented reference cards', (tester) async {
    final api = FakeAiTutorApi()..answer = noSourcesFixture;
    await openTutor(tester, api);
    await send(tester, 'What is patience?');
    expect(find.text('No sufficient references'), findsOneWidget);
    expect(selectable(noSourcesFixture.answer), findsOneWidget);
    expect(find.text('References'), findsNothing);
  });

  testWidgets('Unavailable provider can retry the same question without adding another bubble', (tester) async {
    final api = FakeAiTutorApi()..error = const AuthException('Unavailable', statusCode: 503);
    await openTutor(tester, api);
    await send(tester, 'What is patience?');
    expect(find.text('The AI Quran Tutor is currently unavailable. Try again later.'), findsOneWidget);
    api.error = null;
    await tapVisible(tester, 'tutor-retry');
    expect(api.questions, ['What is patience?', 'What is patience?']);
    expect(selectable('What is patience?'), findsOneWidget);
    expect(selectable(tutorFixture.answer), findsOneWidget);
    expect(find.byKey(const Key('tutor-error')), findsNothing);
  });

  testWidgets('Questions remain independent and clear deletes the displayed conversation', (tester) async {
    final api = FakeAiTutorApi();
    await openTutor(tester, api);
    await send(tester, 'What is patience?');
    await send(tester, 'What is gratitude?');
    expect(api.questions, ['What is patience?', 'What is gratitude?']);
    expect(selectable('What is patience?'), findsOneWidget);
    expect(selectable('What is gratitude?'), findsOneWidget);
    await tapVisible(tester, 'tutor-clear');
    expect(selectable('What is patience?'), findsNothing);
    expect(selectable('What is gratitude?'), findsNothing);
    expect(find.text('Explore Quranic knowledge'), findsOneWidget);
  });

  testWidgets('Expired session clears private chat and invokes the sign-out callback', (tester) async {
    final api = FakeAiTutorApi()..error = const AuthException('Expired', statusCode: 401);
    var expired = 0;
    await openTutor(tester, api, onUnauthorized: () => expired++);
    await send(tester, 'What is patience?');
    expect(expired, 1);
    expect(selectable('What is patience?'), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const Key('tutor-send'))).onPressed, isNull);
  });

  testWidgets('Leaving the screen during a pending request safely ignores its result', (tester) async {
    final api = FakeAiTutorApi()..gate = Completer<TutorAnswer>();
    await openTutor(tester, api);
    await tester.enterText(find.byKey(const Key('tutor-question')), 'What is patience?');
    await tester.tap(find.byKey(const Key('tutor-send')));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Home'))));
    api.gate!.complete(tutorFixture);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Home'), findsOneWidget);
  });
}
