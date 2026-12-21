import 'package:material_ui/material_ui.dart';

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
  });

  final AuthApi api;
  final LearningApi learningApi;
  final MessagingApi messagingApi;
  final ReviewApi reviewApi;
  final ScholarApi scholarApi;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'QuranConnect',
      debugShowCheckedModeBanner: false,
      theme: buildQuranTheme(),
      home: WelcomeScreen(api: api, learningApi: learningApi, messagingApi: messagingApi, reviewApi: reviewApi, scholarApi: scholarApi),
    );
  }
}
