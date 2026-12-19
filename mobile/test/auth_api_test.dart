import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';

const _user = {
  'id': 1,
  'username': 'learner',
  'first_name': 'Test',
  'last_name': 'Learner',
  'email': 'learner@example.com',
  'role': 'student',
  'requires_verification': false,
  'verification_status': null,
};

void main() {
  const base = 'https://example.invalid/api/v1/auth/';
  const registration = Registration(
    firstName: 'Test',
    lastName: 'Learner',
    username: 'learner',
    email: 'learner@example.com',
    gender: 'other',
    role: 'student',
    password: 'Example-only!123',
    confirmPassword: 'Example-only!123',
  );

  test('Registration sends the Django field names', () async {
    final api = DjangoAuthApi(
      baseUrl: base,
      transport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.path, '/api/v1/auth/register/');
        expect(headers['Content-Type'], 'application/json; charset=utf-8');
        final json = jsonDecode(body!) as Map<String, dynamic>;
        expect(json['role'], 'student');
        expect(json['password1'], registration.password);
        expect(json['password2'], registration.confirmPassword);
        expect(json['first_name'], registration.firstName);
        expect(headers.containsKey('Authorization'), isFalse);
        return AuthResponse(201, jsonEncode({'user': _user}));
      },
    );
    expect((await api.register(registration)).username, 'learner');
  });

  test('Login returns a typed session and authorizes me and logout', () async {
    final methods = <String>[];
    final api = DjangoAuthApi(
      baseUrl: base,
      transport: (method, uri, headers, body) async {
        methods.add('${uri.path}:$method');
        if (uri.path.endsWith('/login/')) {
          return AuthResponse(200, jsonEncode({
            'user': _user,
            'token': 'fake-test-token',
            'expires_at': DateTime.now().toUtc()
                .add(const Duration(hours: 1)).toIso8601String(),
          }));
        }
        expect(headers['Authorization'], 'Token fake-test-token');
        if (uri.path.endsWith('/me/')) {
          return AuthResponse(200, jsonEncode({'user': _user}));
        }
        return const AuthResponse(204, '');
      },
    );
    final session = await api.login('learner', 'example-password');
    expect(session.account.role, 'student');
    expect((await api.me(session.token)).id, 1);
    await api.logout(session.token);
    expect(methods, [
      '/api/v1/auth/login/:POST',
      '/api/v1/auth/me/:GET',
      '/api/v1/auth/logout/:POST',
    ]);
  });

  test('Duplicate username is returned as a validation error', () async {
    final api = DjangoAuthApi(
      baseUrl: base,
      transport: (_, _, _, _) async =>
          const AuthResponse(400, '{"username":["This username is already in use."]}'),
    );
    await expectLater(
      api.register(registration),
      throwsA(isA<AuthException>()
          .having((e) => e.statusCode, 'status', 400)
          .having((e) => e.message, 'message', contains('Username:'))),
    );
  });

  test('Unauthenticated responses are not mistaken for a session', () async {
    final api = DjangoAuthApi(
      baseUrl: base,
      transport: (_, _, _, _) async =>
          const AuthResponse(401, '{"detail":"Invalid credentials."}'),
    );
    await expectLater(api.login('learner', 'wrong'),
        throwsA(isA<AuthException>().having((e) => e.statusCode, 'status', 401)));
  });

  test('Malformed successful response is rejected', () async {
    final api = DjangoAuthApi(
      baseUrl: base,
      transport: (_, _, _, _) async => const AuthResponse(200, '{}'),
    );
    await expectLater(api.login('learner', 'example-password'),
        throwsA(isA<AuthException>()));
  });

  test('Nonlocal HTTP is rejected before sending credentials', () async {
    var called = false;
    final api = DjangoAuthApi(
      baseUrl: 'http://example.invalid/api/v1/auth/',
      transport: (_, _, _, _) async {
        called = true;
        return const AuthResponse(200, '{}');
      },
    );
    await expectLater(api.login('learner', 'example-password'),
        throwsA(isA<AuthException>()));
    expect(called, isFalse);
  });
}
