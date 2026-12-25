import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

class AuthException implements Exception {
  const AuthException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;
  final String? code;
}

class AuthResponse {
  const AuthResponse(this.statusCode, this.body);
  final int statusCode;
  final String body;
}

typedef AuthTransport = Future<AuthResponse> Function(
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
);

typedef ByteTransport = Future<AuthResponse> Function(
  String method,
  Uri uri,
  Map<String, String> headers,
  List<int> body,
);

/// Shared transport for versioned QuranConnect API modules.
class JsonApiClient {
  const JsonApiClient({
    this.baseUrl,
    this.transport = ioTransport,
    this.requestTimeout = const Duration(seconds: 20),
  });

  final String? baseUrl;
  final AuthTransport transport;
  final Duration requestTimeout;

  static const _configuredUrl = String.fromEnvironment(
    'QURANCONNECT_API_BASE_URL',
  );

  Uri _endpoint(String endpoint) {
    final configured = baseUrl ?? _configuredUrl;
    final String url;
    if (configured.isNotEmpty) {
      url = configured;
    } else if (kDebugMode) {
      final host = Platform.isAndroid ? '10.0.2.2' : '127.0.0.1';
      url = 'http://$host:8000/api/v1/auth/';
    } else {
      throw const AuthException('The secure API address is not configured.');
    }
    final base = Uri.tryParse(url.endsWith('/') ? url : '$url/');
    if (base == null || base.host.isEmpty || base.userInfo.isNotEmpty ||
        base.hasQuery || base.hasFragment) {
      throw const AuthException('The API address is invalid.');
    }
    final localDebug = kDebugMode && base.scheme == 'http' &&
        const ['10.0.2.2', '127.0.0.1', 'localhost'].contains(base.host);
    if (base.scheme != 'https' && !localDebug) {
      throw const AuthException('A secure HTTPS API address is required.');
    }
    final target = base.resolve(endpoint);
    if (target.origin != base.origin) {
      throw const AuthException('The API endpoint must use the configured server.');
    }
    return target;
  }

  static Future<AuthResponse> ioTransport(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body, {
    Duration timeout = const Duration(seconds: 18),
  }) => ioBytesTransport(
    method, uri, headers, body == null ? <int>[] : utf8.encode(body),
    timeout: timeout,
  );

  static Future<AuthResponse> ioBytesTransport(
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int> bytes, {
    Duration timeout = const Duration(seconds: 18),
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      return await (() async {
        final request = await client.openUrl(method, uri);
        request.followRedirects = false;
        headers.forEach((name, value) => request.headers.set(name, value));

        // Django's WSGI development server needs the byte length of JSON
        // bodies. Do not send the payload using chunked transfer encoding.
        request.contentLength = bytes.length;
        if (bytes.isNotEmpty) request.add(bytes);

        final response = await request.close();
        final buffer = <int>[];
        await for (final chunk in response) {
          buffer.addAll(chunk);
          if (buffer.length > 1024 * 1024) {
            throw const AuthException('The server response is too large.');
          }
        }
        return AuthResponse(response.statusCode, utf8.decode(buffer));
      })().timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> request(
    String method,
    String endpoint, {
    required int expectedStatus,
    Set<int> additionalExpectedStatuses = const {},
    Map<String, Object?>? data,
    String? token,
  }) async {
    final uri = _endpoint(endpoint);
    return _send(
      () => transport(
        method,
        uri,
        {
          'Accept': 'application/json',
          if (data != null) 'Content-Type': 'application/json; charset=utf-8',
          if (token != null) 'Authorization': 'Token $token',
        },
        data == null ? null : jsonEncode(data),
      ),
      expectedStatus,
      additionalExpectedStatuses: additionalExpectedStatuses,
    );
  }

  Future<Map<String, dynamic>> requestMultipart(
    String endpoint, {
    required String token,
    required String boundary,
    required List<int> bytes,
    required ByteTransport byteTransport,
    int expectedStatus = 201,
  }) {
    final uri = _endpoint(endpoint);
    return _send(
      () => byteTransport('POST', uri, {
        'Accept': 'application/json',
        'Authorization': 'Token $token',
        'Content-Type': 'multipart/form-data; boundary=$boundary',
      }, bytes),
      expectedStatus,
    );
  }

  Future<Map<String, dynamic>> _send(
    Future<AuthResponse> Function() send,
    int expectedStatus, {
    Set<int> additionalExpectedStatuses = const {},
  }) async {
    final AuthResponse response;
    try {
      response = await send().timeout(requestTimeout);
    } on TimeoutException {
      throw const AuthException('The server took too long to respond. Try again.');
    } on IOException {
      throw const AuthException('Cannot connect to QuranConnect. Check your connection and try again.');
    } on FormatException {
      throw const AuthException('The server returned an invalid response.');
    }
    if (response.statusCode != expectedStatus &&
        !additionalExpectedStatuses.contains(response.statusCode)) {
      throw AuthException(
        _errorMessage(response),
        statusCode: response.statusCode,
        code: _errorCode(response),
      );
    }
    if (response.statusCode == 204) return {};
    try {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on FormatException {
      throw const AuthException('The server returned an invalid response.');
    } on TypeError {
      throw const AuthException('The server returned an invalid response.');
    }
  }

  // Only recognize known machine-readable conflict codes, never arbitrary
  // server text. Other modules retain their existing generic error messages.
  static String? _errorCode(AuthResponse response) {
    if (response.statusCode != 409) return null;
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic>) {
        final code = body['code'];
        if (code is String && const {
          'insufficient_funds', 'scholar_unavailable', 'invalid_rate', 'award_conflict',
          'completion_conflict', 'not_awarded', 'escrow_inconsistent', 'award_inconsistent',
          'reservation_inconsistent', 'completion_inconsistent', 'escrow_frozen',
          'escrow_refunded', 'escrow_released', 'wallet_limit', 'already_completed',
          'simulation_disabled', 'student_confirmation_required', 'lesson_not_completed', 'already_reviewed',
          'schedule_conflict', 'time_conflict', 'outside_availability', 'stale_schedule',
          'proposal_pending', 'invalid_time', 'availability_overlap', 'escrow_unavailable',
          'live_upcoming', 'live_ended', 'live_not_scheduled', 'live_already_joined',
          'live_session_expired', 'stale_live_room', 'stale_live_generation',
          'live_peer_absent', 'live_offer_missing', 'live_signal_exists',
        }.contains(code)) {
          return code;
        }
      }
    } on FormatException {
      // A non-JSON conflict receives the generic message instead.
    }
    return null;
  }

  static String _errorMessage(AuthResponse response) {
    if (response.statusCode == 429) {
      return 'Too many attempts. Please wait a moment and try again.';
    }
    if (response.statusCode >= 500) {
      return 'QuranConnect is currently unavailable. Please try again.';
    }
    if (response.statusCode == 401) {
      return 'Your credentials or session are invalid. Please sign in again.';
    }
    if (response.statusCode == 403) {
      return 'Your account does not have permission to perform this action.';
    }
    if (response.statusCode == 404) {
      return 'This item is no longer available.';
    }
    if (response.statusCode == 409) {
      return 'This action conflicts with the current status. Refresh and try again.';
    }
    if (response.statusCode == 413) {
      return 'Each document must be 5 MB or smaller.';
    }
    if (response.statusCode == 400) {
      try {
        final body = jsonDecode(response.body);
        if (body is Map<String, dynamic>) {
          const labels = {
            'username': 'Username',
            'email': 'Email',
            'first_name': 'First name',
            'last_name': 'Last name',
            'gender': 'Gender',
            'role': 'Role',
            'password1': 'Password',
            'password2': 'Confirm password',
            'password': 'Password',
            'title': 'Title',
            'course': 'Course',
            'description': 'Description',
            'preferred_gender': 'Scholar preference',
            'start_time': 'Start time',
            'end_time': 'End time',
            'budget_min': 'Minimum budget',
            'budget_max': 'Maximum budget',
            'hourly_rate': 'Hourly rate',
            'proposal_text': 'Proposal',
            'availability': 'Availability',
            'higher_qualification': 'Higher qualification',
            'institute_name': 'Institute',
            'teaching_experience': 'Teaching experience',
            'subjects': 'Subjects',
            'certification': 'Certificate',
            'cnic_image': 'Identity image',
            'amount': 'Amount',
            'request_id': 'Deposit request',
            'rating': 'Rating',
            'comment': 'Review',
            'surah': 'Surah',
            'ayah': 'Ayah',
            'consent': 'Consent',
            'audio_file': 'Recording',
            'detection_token': 'Verse detection',
          };
          for (final entry in labels.entries) {
            final value = body[entry.key];
            // Display only expected validation fields, never arbitrary server output.
            final message = value is List && value.isNotEmpty
                ? value.first
                : value;
            if (message is String && message.isNotEmpty && message.length <= 240) {
              return '${entry.value}: $message';
            }
          }
        }
      } on FormatException {
        // Fall back to a generic validation message.
      }
      return 'Please check the information you entered and try again.';
    }
    return 'The request could not be completed. Please try again.';
  }

}
