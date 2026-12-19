import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/screens/verification.dart';
import 'package:quranconnect/verification/verification_api.dart';

class _FakeVerificationApi implements VerificationApi {
  VerificationStatus status = const VerificationStatus(
    status: 'unverified', verified: false, canSubmit: true,
  );
  VerificationDraft? submitted;
  AuthException? error;

  @override
  Future<VerificationStatus> getStatus(String token) async {
    if (error != null) throw error!;
    return status;
  }

  @override
  Future<VerificationStatus> submit(String token, VerificationDraft draft) async {
    submitted = draft;
    status = VerificationStatus(
      status: 'pending', verified: false, canSubmit: false,
      qualification: draft.qualification, institute: draft.institute,
      experience: draft.experience, subjects: draft.subjects,
      hasCertificate: true, hasIdentityImage: true,
    );
    return status;
  }
}

Future<void> _show(WidgetTester tester, _FakeVerificationApi api,
    {VoidCallback? onUnauthorized}) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: VerificationScreen(
    api: api, token: 'test-token', onUnauthorized: onUnauthorized ?? () {},
    picker: (certificate) async => VerificationDocument(
      name: certificate ? 'test.pdf' : 'test.png',
      bytes: Uint8List.fromList([1, 2, 3]),
    ),
  )));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.enterText(finder, text);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Scholar submits both documents then sees pending review', (tester) async {
    final api = _FakeVerificationApi();
    await _show(tester, api);
    await _enter(tester, 'verification-qualification', 'Test qualification');
    await _enter(tester, 'verification-institute', 'Test institute');
    await _enter(tester, 'verification-experience', '2');
    await _tap(tester, 'verification-certificate');
    await _tap(tester, 'verification-submit');
    expect(api.submitted, isNull);
    expect(find.text('Select both required documents.'), findsOneWidget);
    await _tap(tester, 'verification-identity');
    await _tap(tester, 'verification-submit');
    expect(api.submitted?.qualification, 'Test qualification');
    expect(api.submitted?.identityImage.name, 'test.png');
    expect(find.text('Awaiting admin review'), findsOneWidget);
    expect(find.byKey(const Key('verification-submit')), findsNothing);
    api.status = const VerificationStatus(
      status: 'approved', verified: true, canSubmit: false,
    );
    await _tap(tester, 'verification-refresh');
    expect(find.text('Verification approved'), findsOneWidget);
  });

  testWidgets('Rejected scholar sees feedback and can submit again', (tester) async {
    final api = _FakeVerificationApi()..status = const VerificationStatus(
      status: 'rejected', verified: false, canSubmit: true,
      reviewNote: 'Provide a clearer certificate.',
      qualification: 'Test qualification',
    );
    await _show(tester, api);
    expect(find.text('Verification rejected'), findsOneWidget);
    expect(find.text('Provide a clearer certificate.'), findsOneWidget);
    expect(find.text('Test qualification'), findsOneWidget);
    expect(find.byKey(const Key('verification-certificate')), findsOneWidget);
  });

  testWidgets('Pending scholar cannot overwrite uploaded documents', (tester) async {
    final api = _FakeVerificationApi()..status = const VerificationStatus(
      status: 'pending', verified: false, canSubmit: false,
      hasCertificate: true, hasIdentityImage: true,
    );
    await _show(tester, api);
    expect(find.text('Certificate received'), findsOneWidget);
    expect(find.byKey(const Key('verification-submit')), findsNothing);
  });

  testWidgets('Expired session invokes the signed-out handler', (tester) async {
    final api = _FakeVerificationApi()
      ..error = const AuthException('Expired', statusCode: 401);
    var signedOut = false;
    await _show(tester, api, onUnauthorized: () => signedOut = true);
    expect(signedOut, isTrue);
  });
}
