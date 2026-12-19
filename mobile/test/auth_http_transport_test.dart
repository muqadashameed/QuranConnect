import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/auth/auth_api.dart';

void main() {
  test('Real HTTP client sends complete UTF-8 JSON with Content-Length', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    int? observedLength;
    String? transferEncoding;
    String? observedBody;
    server.listen((request) async {
      observedLength = request.headers.contentLength;
      transferEncoding = request.headers.value(HttpHeaders.transferEncodingHeader);
      observedBody = await utf8.decoder.bind(request).join();
      // Simulate the Django API's successful registration response.
      request.response.statusCode = HttpStatus.created;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'user': {
          'id': 1,
          'username': 'test_learner',
          'first_name': 'زینب',
          'last_name': 'Test',
          'email': 'learner@example.com',
          'role': 'student',
          'requires_verification': false,
          'verification_status': null,
        },
      }));
      await request.response.close();
    });
    try {
      final api = DjangoAuthApi(
        baseUrl: 'http://127.0.0.1:${server.port}/api/v1/auth/',
      );
      final account = await api.register(const Registration(
        firstName: 'زینب',
        lastName: 'Test',
        username: 'test_learner',
        email: 'learner@example.com',
        gender: 'other',
        role: 'student',
        password: 'Example-only!123',
        confirmPassword: 'Example-only!123',
      ));
      expect(account.username, 'test_learner');
      expect(observedBody, isNotNull);
      expect(observedLength, utf8.encode(observedBody!).length);
      expect(transferEncoding, isNull);
      final decoded = jsonDecode(observedBody!) as Map<String, dynamic>;
      expect(decoded['username'], 'test_learner');
      expect(decoded['first_name'], 'زینب');
      expect(decoded['password1'], 'Example-only!123');
    } finally {
      await server.close(force: true);
    }
  });
}
