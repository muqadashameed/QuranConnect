import 'package:material_ui/material_ui.dart';

import 'ai_tutor/ai_tutor_api.dart';
import 'recitation/recitation_api.dart';
import 'scheduling/scheduling_api.dart';
import 'auth/auth_api.dart';
import 'learning/learning_api.dart';
import 'messaging/messaging_api.dart';
import 'reviews/review_api.dart';
import 'scholars/scholar_api.dart';
import 'screens/onboarding.dart';
import 'theme.dart';

void main() {
  runApp(const QuranConnectApp());
}

class QuranConnectApp extends StatelessWidget {
  const QuranConnectApp({
    super.key,
    this.api = const DjangoAuthApi(),
    this.learningApi = const DjangoLearningApi(),
    this.messagingApi = const DjangoMessagingApi(),
    this.reviewApi = const DjangoReviewApi(),
    this.scholarApi = const DjangoScholarApi(),
    this.aiTutorApi = const DjangoAiTutorApi(),
    this.recitationApi = const DjangoRecitationApi(),
    this.schedulingApi = const DjangoSchedulingApi(),
  });

  final AuthApi api;
  final LearningApi learningApi;
  final MessagingApi messagingApi;
  final ReviewApi reviewApi;
  final ScholarApi scholarApi;
  final AiTutorApi aiTutorApi;
  final RecitationApi recitationApi;
  final SchedulingApi schedulingApi;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'QuranConnect',
      debugShowCheckedModeBanner: false,
      theme: buildQuranTheme(),
      home: WelcomeScreen(api: api, learningApi: learningApi, messagingApi: messagingApi, reviewApi: reviewApi, scholarApi: scholarApi, aiTutorApi: aiTutorApi, recitationApi: recitationApi, schedulingApi: schedulingApi),
    );
  }
}
