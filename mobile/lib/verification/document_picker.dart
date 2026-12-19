import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import '../api/json_api_client.dart';
import 'verification_api.dart';

typedef DocumentPicker = Future<VerificationDocument?> Function(bool allowPdf);

Future<VerificationDocument?> pickVerificationDocument(bool allowPdf) async {
  try {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', if (allowPdf) 'pdf'],
      allowMultiple: false,
      withData: false,
    );
    if (result == null) return null;
    final selected = result.files.single;
    final path = selected.path;
    if (path == null || selected.size > maxVerificationDocumentBytes) {
      throw const AuthException('Choose an accessible file no larger than 5 MB.');
    }
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in File(path).openRead()) {
      if (buffer.length + chunk.length > maxVerificationDocumentBytes) {
        throw const AuthException('Each document must be 5 MB or smaller.');
      }
      buffer.add(chunk);
    }
    final document = VerificationDocument(
      name: selected.name,
      bytes: buffer.takeBytes(),
    );
    document.validate(allowPdf: allowPdf);
    return document;
  } on PlatformException {
    throw const AuthException('Could not open the file picker. Try again.');
  } on IOException {
    throw const AuthException('Could not read the selected document.');
  }
}
