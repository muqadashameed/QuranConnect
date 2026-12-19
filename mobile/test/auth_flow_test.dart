import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/main.dart';

class _FakeAuthApi implements AuthApi {
  _FakeAuthApi({this.rejectLogin = false});
  final bool rejectLogin;
  String? signedInUsername;
  bool signedOut = false;
  Registration? registered;

  static const account = Account(
    id: 1,
    username: 'learner',
    firstName: 'Test',
    lastName: 'Learner',
    email: 'learner@example.com',
    role: 'student',
    requiresVerification: false,
  );

  @override
  Future<Account> register(Registration registration) async {
    registered = registration;
    return account;
  }

  @override
  Future<AuthSession> login(String username, String password) async {
    signedInUsername = username;
    if (rejectLogin) throw const AuthException('Invalid credentials.', statusCode: 401);
    return AuthSession(
      account: account,
      token: 'fake-test-token',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
  }

  @override
  Future<Account> me(String token) async => account;

  @override
  Future<void> logout(String token) async {
    signedOut = true;
  }
}

Future<void> _enterSignIn(WidgetTester tester) async {
  final signIn = find.byKey(const Key('welcome-signin'));
  await tester.ensureVisible(signIn);
  await tester.tap(signIn);
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('username')), 'learner');
  await tester.enterText(find.byKey(const Key('password')), 'example-password');
  final submit = find.byKey(const Key('auth-submit'));
  await tester.ensureVisible(submit);
  await tester.tap(submit);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Student registration submits details and opens sign-in', (tester) async {
    final api = _FakeAuthApi();
    await tester.pumpWidget(QuranConnectApp(api: api));
    Future<void> tapKey(String key) async {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    Future<void> enter(String key, String text) async {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.enterText(finder, text);
      await tester.pump();
    }
    await tapKey('welcome-create');
    await tapKey('role-student');
    await tapKey('role-continue');
    await enter('first-name', 'Test');
    await enter('last-name', 'Learner');
    await enter('username', 'learner');
    await enter('email', 'learner@example.com');
    await tapKey('gender');
    await tester.tap(find.text('Other').last);
    await tester.pumpAndSettle();
    await enter('password', 'Example-only!123');
    await enter('confirm-password', 'Example-only!123');
    await tapKey('auth-submit');
    expect(api.registered?.role, 'student');
    expect(api.registered?.gender, 'other');
    expect(api.registered?.username, 'learner');
    expect(find.text('Your account has been created. Sign in to continue.'),
        findsOneWidget);
    expect(find.byKey(const Key('confirm-password')), findsNothing);
  });

  testWidgets('Successful login opens the account and signs out', (tester) async {
    final api = _FakeAuthApi();
    await tester.pumpWidget(QuranConnectApp(api: api));
    await _enterSignIn(tester);
    expect(api.signedInUsername, 'learner');
    expect(find.text('Student account'), findsOneWidget);
    final logout = find.byKey(const Key('account-logout'));
    await tester.ensureVisible(logout);
    await tester.tap(logout);
    await tester.pumpAndSettle();
    expect(api.signedOut, isTrue);
    expect(find.byKey(const Key('welcome-signin')), findsOneWidget);
  });

  testWidgets('Invalid login stays on the sign-in form', (tester) async {
    final api = _FakeAuthApi(rejectLogin: true);
    await tester.pumpWidget(QuranConnectApp(api: api));
    await _enterSignIn(tester);
    expect(find.byKey(const Key('auth-error')), findsOneWidget);
    expect(find.text('Invalid credentials.'), findsOneWidget);
    expect(find.byKey(const Key('auth-submit')), findsOneWidget);
    expect(find.text('Student account'), findsNothing);
  });
}
