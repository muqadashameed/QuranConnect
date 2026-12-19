import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/api/json_api_client.dart';
import 'package:quranconnect/verification/verification_api.dart';

const _base = 'https://example.com/api/v1/auth/';
const _statusJson = {
  'verification_status': 'pending',
  'verified': false,
  'can_submit': false,
  'higher_qualification': 'Test qualification',
  'institute_name': 'Test institute',
  'teaching_experience': 2,
  'subjects': 'Tajweed',
  'has_certificate': true,
  'has_identity_image': true,
  'review_note': '',
};

VerificationDocument _file(String name) => VerificationDocument(
  name: name, bytes: Uint8List.fromList([37, 80, 68, 70, 255, 0]),
);

VerificationDraft _draft({VerificationDocument? identity}) => VerificationDraft(
  qualification: 'Test qualification',
  institute: 'Test institute',
  experience: 2,
  subjects: 'Tajweed',
  certificate: _file('example.pdf'),
  identityImage: identity ?? _file('example.png'),
);

void main() {
  test('GET verification uses the configured sibling endpoint and token', () async {
    final api = DjangoVerificationApi(baseUrl: _base,
      transport: (method, uri, headers, body) async {
        expect(method, 'GET');
        expect(uri.toString(), 'https://example.com/api/v1/verification/');
        expect(headers['Authorization'], 'Token test-token');
        expect(body, isNull);
        return AuthResponse(200, jsonEncode(_statusJson));
      },
    );
    final status = await api.getStatus('test-token');
    expect(status.status, 'pending');
    expect(status.canSubmit, isFalse);
    expect(status.hasIdentityImage, isTrue);
  });

  test('multipart submission includes fields, both files, token and raw bytes', () async {
    final api = DjangoVerificationApi(baseUrl: _base,
      byteTransport: (method, uri, headers, body) async {
        expect(method, 'POST');
        expect(uri.toString(), 'https://example.com/api/v1/verification/');
        expect(headers['Authorization'], 'Token test-token');
        final header = headers['Content-Type']!;
        expect(header, startsWith('multipart/form-data; boundary='));
        final boundary = header.split('boundary=').last;
        final payload = latin1.decode(body);
        for (final field in ['higher_qualification', 'institute_name',
          'teaching_experience', 'subjects', 'certification', 'cnic_image']) {
          expect(payload, contains('name="$field"'));
        }
        expect(payload, contains('filename="certification.pdf"'));
        expect(payload, contains('filename="cnic_image.png"'));
        expect(payload, contains(latin1.decode([37, 80, 68, 70, 255, 0])));
        expect(payload, endsWith('--$boundary--\r\n'));
        return AuthResponse(201, jsonEncode(_statusJson));
      },
    );
    expect((await api.submit('test-token', _draft())).status, 'pending');
  });

  test('identity PDF and oversized documents never reach the transport', () async {
    final api = DjangoVerificationApi(baseUrl: _base,
      byteTransport: (_, _, _, _) async => throw StateError('Unexpected send'),
    );
    await expectLater(api.submit('test-token', _draft(identity: _file('id.pdf'))),
      throwsA(isA<AuthException>()));
    await expectLater(api.submit('test-token', _draft(identity: VerificationDocument(
      name: 'id.png', bytes: Uint8List(maxVerificationDocumentBytes + 1),
    ))), throwsA(isA<AuthException>()));
  });

  test('server validation and submission conflicts are surfaced safely', () async {
    for (final code in [400, 409, 413]) {
      final api = DjangoVerificationApi(baseUrl: _base,
        byteTransport: (_, _, _, _) async => AuthResponse(
          code, '{"certification":["Choose a valid document."]}',
        ),
      );
      await expectLater(api.submit('test-token', _draft()), throwsA(
        isA<AuthException>().having((error) => error.statusCode, 'status', code),
      ));
    }
  });

  test('invalid status payload is not treated as approved', () async {
    final api = DjangoVerificationApi(baseUrl: _base,
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode({
        ..._statusJson, 'verification_status': 'unexpected',
      })),
    );
    await expectLater(api.getStatus('test-token'), throwsA(isA<AuthException>()));
  });
}
