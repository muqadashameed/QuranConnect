import 'package:material_ui/material_ui.dart';

import 'auth/auth_api.dart';
import 'screens/onboarding.dart';
import 'theme.dart';

void main() {
  runApp(const QuranConnectApp());
}

class QuranConnectApp extends StatelessWidget {
  const QuranConnectApp({super.key, this.api = const DjangoAuthApi()});

  final AuthApi api;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'QuranConnect',
      debugShowCheckedModeBanner: false,
      theme: buildQuranTheme(),
      home: WelcomeScreen(api: api),
    );
  }
}
