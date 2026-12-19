import 'package:material_ui/material_ui.dart';

import 'screens/onboarding.dart';
import 'theme.dart';

void main() {
  runApp(const QuranConnectApp());
}

class QuranConnectApp extends StatelessWidget {
  const QuranConnectApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'QuranConnect',
      debugShowCheckedModeBanner: false,
      theme: buildQuranTheme(),
      home: const WelcomeScreen(),
    );
  }
}
