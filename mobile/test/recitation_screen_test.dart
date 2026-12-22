import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/recitation/recitation_api.dart';
import 'package:quranconnect/screens/recitation.dart';
import 'package:quranconnect/theme.dart';
import 'fakes/fake_recitation.dart';

Future<void> openRecitation(WidgetTester tester, FakeRecitationApi api,
    FakeRecitationAudio audio, {VoidCallback? onUnauthorized, bool manual = true}) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(theme: buildQuranTheme(),
    home: RecitationScreen(api: api, token: 'session', audio: audio,
      onUnauthorized: onUnauthorized ?? () => fail('Unexpected sign-out'))));
  await tester.pumpAndSettle();
  if (manual) await tap(tester, 'recitation-manual');
}
Finder key(String value) => find.byKey(Key(value));
Future<void> tap(WidgetTester tester, String value) async {
  final finder = key(value);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}
Future<void> recordVerse(WidgetTester tester) async {
  await tap(tester, 'recitation-load');
  await tap(tester, 'recitation-record');
  await tester.pump(const Duration(seconds: 2));
  await tap(tester, 'recitation-stop');
}
bool analyzeEnabled(WidgetTester tester) =>
  tester.widget<FilledButton>(key('recitation-analyze')).onPressed != null;

void main() {
  testWidgets('Practice history is opt-in; retry saves the same signed result once', (tester) async {
    final api = FakeRecitationApi()
      ..result = const RecitationResult(verse: verseFixture,
        transcript: 'كتاب نور', wordMatchPercent: 50, words: [
          RecitationWord(expected: 'كتاب', heard: 'كتاب', match: WordMatch.correct),
          RecitationWord(expected: 'علم', heard: 'نور', match: WordMatch.wrong),
        ], disclaimer: 'Recognized wording only.', historyToken: 'signed-history')
      ..saveError = const AuthException('Try saving again.');
    await openRecitation(tester, api, FakeRecitationAudio());
    await recordVerse(tester);
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-analyze');
    expect(api.saveTokens, isEmpty);
    await tap(tester, 'recitation-save-history');
    expect(find.text('Try saving again.'), findsOneWidget);
    api.saveError = null;
    await tap(tester, 'recitation-save-history');
    expect(key('recitation-history-saved'), findsOneWidget);
    expect(key('recitation-save-history'), findsNothing);
    expect(api.saveTokens, ['signed-history', 'signed-history']);
    expect(api.attempts, hasLength(1));
  });

  testWidgets('Automatic M4A detection starts without verse selection and awaits confirmation', (tester) async {
    final api = FakeRecitationApi();
    final audio = FakeRecitationAudio()..importedFormat = RecitationFormat.m4a;
    audio.importedBytes = audio.bytes;
    await openRecitation(tester, api, audio, manual: false);
    expect(key('recitation-load'), findsNothing);
    expect(key('recitation-import'), findsOneWidget);
    await tap(tester, 'recitation-import');
    expect(tester.widget<FilledButton>(key('recitation-detect')).onPressed, isNull);
    expect(api.detects, 0);
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-detect');
    expect(api.detects, 1);
    expect(api.loads, 0);
    expect(api.lastFormat, RecitationFormat.m4a);
    expect(api.lastConsent, isTrue);
    expect(api.confirms, 0);
    expect(key('recitation-score'), findsNothing);
    expect(key('recitation-consent'), findsNothing);
    expect(find.text('Possible verse matches'), findsOneWidget);
    await tap(tester, 'recitation-confirm-1-1');
    expect(api.detects, 1);
    expect(api.confirms, 1);
    expect(api.uploads, 0);
    expect(api.lastDetectionToken, detectionFixture.token);
    expect(api.lastSurah, 1);
    expect(api.lastAyah, 1);
    expect(key('recitation-score'), findsOneWidget);
  });

  testWidgets('Multiple detected ayahs are displayed and confirmed together', (tester) async {
    const passage = RecitationVerse(surah: 1, ayah: 1, endAyah: 2,
      reference: 'Quran 1:1-2', arabic: 'كتاب علم نور قلم', excerpt: 'Fixture passage');
    final api = FakeRecitationApi()
      ..detection = const RecitationDetection(status: 'matches', transcript: 'كتاب علم نور قلم',
        candidates: [passage], moreCandidates: false, token: 'signed-passage')
      ..result = const RecitationResult(verse: passage, transcript: 'كتاب علم نور قلم',
        wordMatchPercent: 100, words: [], disclaimer: 'Recognized wording only.');
    final audio = FakeRecitationAudio()..importedFormat = RecitationFormat.m4a;
    audio.importedBytes = audio.bytes;
    await openRecitation(tester, api, audio, manual: false);
    await tap(tester, 'recitation-import');
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-detect');
    expect(find.text(passage.displayLabel), findsOneWidget);
    await tap(tester, 'recitation-confirm-1-1-2');
    expect(api.lastEndAyah, 2);
    expect(api.confirms, 1);
    expect(api.uploads, 0);
    expect(key('recitation-score'), findsOneWidget);
    await tap(tester, 'recitation-reference-2');
    expect(audio.referenceAyah, 2);
    expect(api.uploads, 0);
    await tap(tester, 'recitation-reference-2');
  });

  testWidgets('Reference playback works without an upload and can be stopped', (tester) async {
    final api = FakeRecitationApi();
    final audio = FakeRecitationAudio();
    await openRecitation(tester, api, audio);
    await tap(tester, 'recitation-load');
    await tap(tester, 'recitation-reference-1');
    expect(audio.referencePlays, 1);
    expect(audio.referenceSurah, 1);
    expect(audio.referenceAyah, 1);
    expect(api.uploads, 0);
    expect(tester.widget<FilledButton>(key('recitation-record')).onPressed, isNull);
    await tap(tester, 'recitation-reference-1');
    expect(audio.playbackStops, 1);
    expect(find.text('Listen to reference'), findsOneWidget);
    expect(tester.widget<FilledButton>(key('recitation-record')).onPressed, isNotNull);
  });

  testWidgets('Reference playback error remains recoverable', (tester) async {
    final audio = FakeRecitationAudio()
      ..referenceError = const AuthException('Reference unavailable.');
    await openRecitation(tester, FakeRecitationApi(), audio);
    await tap(tester, 'recitation-load');
    await tap(tester, 'recitation-reference-1');
    expect(find.text('Reference unavailable.'), findsOneWidget);
    expect(find.text('Listen to reference'), findsOneWidget);
  });

  testWidgets('Unreliable speech prompts rerecording without a transcript or score', (tester) async {
    final api = FakeRecitationApi()
      ..detection = const RecitationDetection(status: 'no_transcript', transcript: '',
        candidates: [], moreCandidates: false, token: 'signed-empty');
    final audio = FakeRecitationAudio()..importedFormat = RecitationFormat.m4a;
    audio.importedBytes = audio.bytes;
    await openRecitation(tester, api, audio, manual: false);
    await tap(tester, 'recitation-import');
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-detect');
    expect(find.text('No reliable speech detected'), findsOneWidget);
    expect(find.text('The recording may be silent, too quiet or unclear. Listen to it and record again in a quiet place.'), findsOneWidget);
    expect(find.text('Recognized transcript'), findsNothing);
    expect(key('recitation-manual'), findsNothing);
    expect(key('recitation-score'), findsNothing);
    expect(api.confirms, 0);
  });

  testWidgets('No reliable match offers manual fallback without resending audio', (tester) async {
    final api = FakeRecitationApi()..detection = unmatchedFixture;
    final audio = FakeRecitationAudio()..importedFormat = RecitationFormat.mp3;
    audio.importedBytes = audio.bytes;
    await openRecitation(tester, api, audio, manual: false);
    await tap(tester, 'recitation-import');
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-detect');
    expect(find.text('No reliable verse match'), findsOneWidget);
    expect(key('recitation-score'), findsNothing);
    await tap(tester, 'recitation-manual');
    await tap(tester, 'recitation-load');
    expect(api.loads, 1);
    await tap(tester, 'recitation-confirm-manual');
    expect(api.detects, 1);
    expect(api.uploads, 0);
    expect(api.confirms, 1);
    expect(key('recitation-score'), findsOneWidget);
  });

  testWidgets('Automatic microphone recording permits explicit redetection', (tester) async {
    final api = FakeRecitationApi()..detection = unmatchedFixture;
    final audio = FakeRecitationAudio();
    await openRecitation(tester, api, audio, manual: false);
    await tap(tester, 'recitation-record');
    await tester.pump(const Duration(seconds: 2));
    await tap(tester, 'recitation-stop');
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-detect');
    await tap(tester, 'recitation-redetect');
    expect(api.detects, 1);
    expect(tester.widget<FilledButton>(key('recitation-detect')).onPressed, isNull);
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-detect');
    expect(api.detects, 2);
    expect(api.confirms, 0);
    await tap(tester, 'recitation-discard');
    expect(key('recitation-detect'), findsNothing);
    expect(find.text('No reliable verse match'), findsNothing);
  });

  testWidgets('Detection provider failure preserves clip and requires fresh consent', (tester) async {
    final api = FakeRecitationApi()..detectError = const AuthException('Unavailable.', statusCode: 503);
    final audio = FakeRecitationAudio();
    audio.importedBytes = audio.bytes;
    await openRecitation(tester, api, audio, manual: false);
    await tap(tester, 'recitation-import');
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-detect');
    expect(key('recitation-error'), findsOneWidget);
    expect(key('recitation-play'), findsOneWidget);
    expect(tester.widget<FilledButton>(key('recitation-detect')).onPressed, isNull);
    expect(api.confirms, 0);
    api.detectError = null;
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-detect');
    expect(key('recitation-confirm-1-1'), findsOneWidget);
    expect(api.detects, 2);
  });

  testWidgets('Late detection response after leaving is ignored', (tester) async {
    final api = FakeRecitationApi()..detectionGate = Completer<RecitationDetection>();
    final audio = FakeRecitationAudio();
    audio.importedBytes = audio.bytes;
    await openRecitation(tester, api, audio, manual: false);
    await tap(tester, 'recitation-import');
    await tap(tester, 'recitation-consent');
    await tester.ensureVisible(key('recitation-detect'));
    await tester.pumpAndSettle();
    await tester.tap(key('recitation-detect').hitTestable());
    await tester.pump();
    expect(api.detects, 1);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Home'))));
    api.detectionGate!.complete(detectionFixture);
    await tester.pumpAndSettle();
    expect(audio.disposals, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Recording stays local until consent and displays returned feedback', (tester) async {
    final api = FakeRecitationApi();
    final audio = FakeRecitationAudio();
    await openRecitation(tester, api, audio);
    await recordVerse(tester);
    expect(api.loads, 1);
    expect(api.lastSurah, 1);
    expect(api.lastAyah, 1);
    expect(api.lastToken, 'session');
    expect(audio.starts, 1);
    expect(audio.stops, 1);
    expect(api.uploads, 0);
    expect(analyzeEnabled(tester), isFalse);
    await tap(tester, 'recitation-play');
    expect(audio.plays, 1);
    expect(find.text('Stop playback'), findsOneWidget);
    audio.completePlayback!();
    await tester.pumpAndSettle();
    await tap(tester, 'recitation-consent');
    expect(analyzeEnabled(tester), isTrue);
    await tap(tester, 'recitation-analyze');
    expect(api.uploads, 1);
    expect(api.lastConsent, isTrue);
    expect(api.lastBytes, same(audio.bytes));
    expect(find.text('50%'), findsOneWidget);
    expect(key('recitation-word-0'), findsOneWidget);
    expect(key('recitation-word-1'), findsOneWidget);
    expect(find.text(resultFixture.disclaimer), findsOneWidget);
    expect(analyzeEnabled(tester), isFalse);
  });

  testWidgets('Imported recording can be played and requires consent before analysis', (tester) async {
    final api = FakeRecitationApi();
    final audio = FakeRecitationAudio();
    audio.importedBytes = audio.bytes;
    await openRecitation(tester, api, audio);
    await tap(tester, 'recitation-load');
    await tap(tester, 'recitation-import');
    expect(audio.imports, 1);
    expect(audio.starts, 0);
    expect(find.text('Imported recording ready'), findsOneWidget);
    expect(key('recitation-timer'), findsNothing);
    expect(api.uploads, 0);
    expect(analyzeEnabled(tester), isFalse);
    await tap(tester, 'recitation-play');
    expect(audio.plays, 1);
    audio.completePlayback!();
    await tester.pumpAndSettle();
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-analyze');
    expect(api.uploads, 1);
    expect(api.lastBytes, same(audio.bytes));
    expect(api.lastFormat, RecitationFormat.wav);
    expect(api.lastConsent, isTrue);
    await tap(tester, 'recitation-discard');
    expect(audio.discards, 1);
    expect(key('recitation-score'), findsNothing);
    expect(key('recitation-import'), findsOneWidget);
    expect(key('recitation-consent'), findsNothing);
  });

  for (final format in [RecitationFormat.mp3, RecitationFormat.m4a]) {
    testWidgets('Imported ${format.extension} is sent only after consent', (tester) async {
      final api = FakeRecitationApi();
      final audio = FakeRecitationAudio()..importedFormat = format;
      audio.importedBytes = audio.bytes;
      await openRecitation(tester, api, audio);
      await tap(tester, 'recitation-load');
      await tap(tester, 'recitation-import');
      expect(api.uploads, 0);
      expect(analyzeEnabled(tester), isFalse);
      await tap(tester, 'recitation-consent');
      await tap(tester, 'recitation-analyze');
      expect(api.lastFormat, format);
      expect(api.lastBytes, same(audio.bytes));
      expect(api.lastConsent, isTrue);
      await tap(tester, 'recitation-discard');
      await tap(tester, 'recitation-record');
      await tester.pump(const Duration(seconds: 2));
      await tap(tester, 'recitation-stop');
      await tap(tester, 'recitation-consent');
      await tap(tester, 'recitation-analyze');
      expect(api.lastFormat, RecitationFormat.wav);
    });
  }

  testWidgets('Cancelling import does not create a recording or upload audio', (tester) async {
    final api = FakeRecitationApi();
    final audio = FakeRecitationAudio();
    await openRecitation(tester, api, audio);
    await tap(tester, 'recitation-load');
    await tap(tester, 'recitation-import');
    expect(audio.imports, 1);
    expect(key('recitation-error'), findsNothing);
    expect(key('recitation-consent'), findsNothing);
    expect(api.uploads, 0);
  });

  testWidgets('Invalid import is retryable without uploading', (tester) async {
    final api = FakeRecitationApi();
    final audio = FakeRecitationAudio()
      ..importError = const AuthException('Choose a valid WAV file.');
    await openRecitation(tester, api, audio);
    await tap(tester, 'recitation-load');
    await tap(tester, 'recitation-import');
    expect(find.text('Choose a valid WAV file.'), findsOneWidget);
    expect(key('recitation-consent'), findsNothing);
    expect(api.uploads, 0);
    audio.importError = null;
    audio.importedBytes = audio.bytes;
    await tap(tester, 'recitation-import');
    expect(key('recitation-error'), findsNothing);
    expect(analyzeEnabled(tester), isFalse);
  });

  testWidgets('Invalid selectors and absent verse block recording', (tester) async {
    final api = FakeRecitationApi()..loadError = const AuthException('Not found', statusCode: 404);
    final audio = FakeRecitationAudio();
    await openRecitation(tester, api, audio);
    await tester.enterText(key('recitation-surah'), '115');
    await tap(tester, 'recitation-load');
    expect(api.loads, 0);
    expect(key('recitation-error'), findsOneWidget);
    await tester.enterText(key('recitation-surah'), '1');
    await tap(tester, 'recitation-load');
    expect(api.loads, 1);
    expect(find.textContaining('That ayah was not found'), findsOneWidget);
    expect(key('recitation-record'), findsNothing);
    expect(audio.starts, 0);
  });

  testWidgets('Denied microphone permission is recoverable', (tester) async {
    final api = FakeRecitationApi();
    final audio = FakeRecitationAudio()
      ..startError = const AuthException('Microphone permission is required.');
    await openRecitation(tester, api, audio);
    await tap(tester, 'recitation-load');
    await tap(tester, 'recitation-record');
    expect(find.text('Microphone permission is required.'), findsOneWidget);
    expect(key('recitation-consent'), findsNothing);
    expect(api.uploads, 0);
  });

  testWidgets('Auto-stop bounds recording time', (tester) async {
    final audio = FakeRecitationAudio();
    await openRecitation(tester, FakeRecitationApi(), audio);
    await tap(tester, 'recitation-load');
    await tap(tester, 'recitation-record');
    await tester.pump(const Duration(seconds: 55));
    await tester.pumpAndSettle();
    expect(audio.stops, 1);
    expect(key('recitation-play'), findsOneWidget);
    expect(key('recitation-stop'), findsNothing);
  });

  testWidgets('Changing verse removes audio and feedback', (tester) async {
    final api = FakeRecitationApi();
    final audio = FakeRecitationAudio();
    await openRecitation(tester, api, audio);
    await recordVerse(tester);
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-analyze');
    await tap(tester, 'recitation-change');
    expect(audio.discards, 1);
    expect(key('recitation-load'), findsOneWidget);
    expect(key('recitation-score'), findsNothing);
    expect(key('recitation-analyze'), findsNothing);
  });

  testWidgets('No transcript never displays fabricated score', (tester) async {
    final api = FakeRecitationApi()..result = noTranscriptFixture;
    await openRecitation(tester, api, FakeRecitationAudio());
    await recordVerse(tester);
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-analyze');
    expect(key('recitation-no-transcript'), findsOneWidget);
    expect(key('recitation-score'), findsNothing);
  });

  testWidgets('Provider failure retains recording and retry needs renewed consent', (tester) async {
    final api = FakeRecitationApi()..uploadError = const AuthException('Unavailable.', statusCode: 503);
    await openRecitation(tester, api, FakeRecitationAudio());
    await recordVerse(tester);
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-analyze');
    expect(key('recitation-error'), findsOneWidget);
    expect(key('recitation-play'), findsOneWidget);
    expect(analyzeEnabled(tester), isFalse);
    api.uploadError = null;
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-analyze');
    expect(api.uploads, 2);
    expect(key('recitation-score'), findsOneWidget);
  });

  testWidgets('Expired session clears private audio and signs out', (tester) async {
    final api = FakeRecitationApi()..uploadError = const AuthException('Expired', statusCode: 401);
    final audio = FakeRecitationAudio();
    var expired = 0;
    await openRecitation(tester, api, audio, onUnauthorized: () => expired++);
    await recordVerse(tester);
    await tap(tester, 'recitation-consent');
    await tap(tester, 'recitation-analyze');
    expect(expired, 1);
    expect(audio.discards, 1);
    expect(key('recitation-play'), findsNothing);
  });

  testWidgets('Pending analysis blocks duplicates and late response is ignored', (tester) async {
    final api = FakeRecitationApi()..gate = Completer<RecitationResult>();
    final audio = FakeRecitationAudio();
    await openRecitation(tester, api, audio);
    await recordVerse(tester);
    await tap(tester, 'recitation-consent');
    await tester.ensureVisible(key('recitation-analyze'));
    await tester.pumpAndSettle();
    await tester.tap(key('recitation-analyze').hitTestable());
    await tester.pump();
    expect(api.uploads, 1);
    expect(analyzeEnabled(tester), isFalse);
    expect(key('recitation-loading'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Home'))));
    api.gate!.complete(resultFixture);
    await tester.pumpAndSettle();
    expect(audio.disposals, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Leaving while recording cancels timer and disposes audio', (tester) async {
    final audio = FakeRecitationAudio();
    await openRecitation(tester, FakeRecitationApi(), audio);
    await tap(tester, 'recitation-load');
    await tap(tester, 'recitation-record');
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Home'))));
    await tester.pump(const Duration(seconds: 60));
    expect(audio.disposals, 1);
    expect(audio.stops, 0);
    expect(tester.takeException(), isNull);
  });
}

