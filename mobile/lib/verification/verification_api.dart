import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../api/json_api_client.dart';

const maxVerificationDocumentBytes = 5 * 1024 * 1024;

class VerificationStatus {
  const VerificationStatus({
    required this.status,
    required this.verified,
    required this.canSubmit,
    this.qualification = '',
    this.institute = '',
    this.experience,
    this.subjects = '',
    this.hasCertificate = false,
    this.hasIdentityImage = false,
    this.reviewNote = '',
  });

  factory VerificationStatus.fromJson(Map<String, dynamic> json) {
    final status = json['verification_status'] as String;
    if (!const ['unverified', 'pending', 'approved', 'rejected'].contains(status)) {
      throw const FormatException('Unknown verification status');
    }
    return VerificationStatus(
      status: status,
      verified: json['verified'] as bool,
      canSubmit: json['can_submit'] as bool,
      qualification: json['higher_qualification'] as String? ?? '',
      institute: json['institute_name'] as String? ?? '',
      experience: json['teaching_experience'] as int?,
      subjects: json['subjects'] as String? ?? '',
      hasCertificate: json['has_certificate'] as bool,
      hasIdentityImage: json['has_identity_image'] as bool,
      reviewNote: json['review_note'] as String? ?? '',
    );
  }

  final String status;
  final bool verified;
  final bool canSubmit;
  final String qualification;
  final String institute;
  final int? experience;
  final String subjects;
  final bool hasCertificate;
  final bool hasIdentityImage;
  final String reviewNote;
}

class VerificationDocument {
  const VerificationDocument({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;

  String get extension => name.split('.').last.toLowerCase();

  void validate({required bool allowPdf}) {
    if (bytes.isEmpty || bytes.length > maxVerificationDocumentBytes) {
      throw const AuthException('Choose a non-empty file no larger than 5 MB.');
    }
    if (!['jpg', 'jpeg', 'png', if (allowPdf) 'pdf'].contains(extension)) {
      throw AuthException(allowPdf
          ? 'Choose a PDF, JPEG or PNG certificate.'
          : 'Choose a JPEG or PNG identity image.');
    }
  }

  String get contentType => switch (extension) {
    'pdf' => 'application/pdf',
    'png' => 'image/png',
    _ => 'image/jpeg',
  };
}

class VerificationDraft {
  const VerificationDraft({
    required this.qualification,
    required this.institute,
    required this.experience,
    required this.subjects,
    required this.certificate,
    required this.identityImage,
  });

  final String qualification;
  final String institute;
  final int experience;
  final String subjects;
  final VerificationDocument certificate;
  final VerificationDocument identityImage;
}

abstract interface class VerificationApi {
  Future<VerificationStatus> getStatus(String token);
  Future<VerificationStatus> submit(String token, VerificationDraft draft);
}

class DjangoVerificationApi implements VerificationApi {
  const DjangoVerificationApi({
    this.baseUrl,
    this.transport = JsonApiClient.ioTransport,
    this.byteTransport = JsonApiClient.ioBytesTransport,
  });

  final String? baseUrl;
  final AuthTransport transport;
  final ByteTransport byteTransport;

  JsonApiClient get _client =>
      JsonApiClient(baseUrl: baseUrl, transport: transport);

  VerificationStatus _parse(Map<String, dynamic> data) {
    try {
      return VerificationStatus.fromJson(data);
    } on FormatException {
      throw const AuthException('The server returned an invalid verification status.');
    } on TypeError {
      throw const AuthException('The server returned an invalid verification status.');
    }
  }

  @override
  Future<VerificationStatus> getStatus(String token) async => _parse(
    await _client.request(
      'GET', '../verification/', expectedStatus: 200, token: token,
    ),
  );

  @override
  Future<VerificationStatus> submit(String token, VerificationDraft draft) async {
    draft.certificate.validate(allowPdf: true);
    draft.identityImage.validate(allowPdf: false);
    final fields = {
      'higher_qualification': draft.qualification.trim(),
      'institute_name': draft.institute.trim(),
      'teaching_experience': draft.experience.toString(),
      'subjects': draft.subjects.trim(),
    };
    if (fields['higher_qualification']!.isEmpty ||
        fields['institute_name']!.isEmpty ||
        fields.values.any((value) => value.length > 255) ||
        draft.experience < 0 || draft.experience > 80) {
      throw const AuthException('Enter valid qualification details and experience.');
    }

    // Random boundary and fixed sanitized names prevent header injection.
    final random = Random.secure();
    final suffix = List.generate(24, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final boundary = 'quranconnect-$suffix';
    final body = BytesBuilder(copy: false);
    void append(String value) => body.add(utf8.encode(value));

    for (final field in fields.entries) {
      append('--$boundary\r\nContent-Disposition: form-data; name="${field.key}"\r\n\r\n${field.value}\r\n');
    }
    void file(String field, VerificationDocument document) {
      append('--$boundary\r\nContent-Disposition: form-data; name="$field"; filename="$field.${document.extension}"\r\n'
          'Content-Type: ${document.contentType}\r\n\r\n');
      body.add(document.bytes);
      append('\r\n');
    }
    file('certification', draft.certificate);
    file('cnic_image', draft.identityImage);
    append('--$boundary--\r\n');

    return _parse(await _client.requestMultipart(
      '../verification/',
      token: token,
      boundary: boundary,
      bytes: body.takeBytes(),
      byteTransport: byteTransport,
    ));
  }
}
