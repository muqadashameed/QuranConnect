import 'dart:async';

import 'package:quranconnect/ai_tutor/ai_tutor_api.dart';
import 'package:quranconnect/auth/auth_api.dart';

// Test-only synthetic text; not an actual Quran translation or Hadith.
const tutorFixture = TutorAnswer(
  answered: true,
  answer: 'Fixture explanation about patience.',
  references: [
    TutorReference(id: 'quran:2:153', source: 'Quran', label: 'Quran 2:153',
      excerpt: 'Fixture Quran excerpt', arabic: 'Fixture Arabic'),
    TutorReference(id: 'hadith:sahih-bukhari_1', source: 'Hadith',
      label: 'Sahih al-Bukhari, Hadith 1', excerpt: 'Fixture Hadith excerpt',
      arabic: '', grade: 'Sahih'),
  ],
  disclaimer: 'Educational guidance, not a fatwa.',
);

const noSourcesFixture = TutorAnswer(
  answered: false,
  answer: 'I could not find sufficient references for that question.',
  references: [],
  disclaimer: 'Educational guidance, not a fatwa.',
);

class FakeAiTutorApi implements AiTutorApi {
  TutorAnswer answer = tutorFixture;
  AuthException? error;
  Completer<TutorAnswer>? gate;
  final questions = <String>[];
  String? lastToken;

  @override
  Future<TutorAnswer> ask(String token, String question) async {
    lastToken = token;
    questions.add(question);
    if (error != null) throw error!;
    if (gate != null) return gate!.future;
    return answer;
  }
}
