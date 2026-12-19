import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/main.dart';

void main() {
  testWidgets('Welcome offers both account paths', (tester) async {
    await tester.pumpWidget(const QuranConnectApp());
    expect(find.text('QuranConnect'), findsOneWidget);
    expect(find.text('Find, Learn, Connect'), findsOneWidget);
    expect(find.byKey(const Key('welcome-create')), findsOneWidget);
    expect(find.byKey(const Key('welcome-signin')), findsOneWidget);
  });

  testWidgets('Student and scholar selection map to registration', (tester) async {
    await tester.pumpWidget(const QuranConnectApp());
    await tester.ensureVisible(find.byKey(const Key('welcome-create')));
    await tester.tap(find.byKey(const Key('welcome-create')));
    await tester.pumpAndSettle();

    final continueButton = find.byKey(const Key('role-continue'));
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNull);

    await tester.ensureVisible(find.byKey(const Key('role-student')));
    await tester.tap(find.byKey(const Key('role-student')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNotNull);
    await tester.ensureVisible(continueButton);
    await tester.tap(continueButton);
    await tester.pumpAndSettle();
    expect(find.text('Create your student account'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('role-tutor')));
    await tester.tap(find.byKey(const Key('role-tutor')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(continueButton);
    await tester.tap(continueButton);
    await tester.pumpAndSettle();
    expect(find.text('Create your scholar account'), findsOneWidget);
  });

  testWidgets('Sign-in validates required fields', (tester) async {
    await tester.pumpWidget(const QuranConnectApp());
    await tester.ensureVisible(find.byKey(const Key('welcome-signin')));
    await tester.tap(find.byKey(const Key('welcome-signin')));
    await tester.pumpAndSettle();

    final submit = find.byKey(const Key('auth-submit'));
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(find.text('This field is required'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
  });
}
