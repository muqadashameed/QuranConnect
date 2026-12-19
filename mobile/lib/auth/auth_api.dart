import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

class Account {
  const Account({
    required this.id,
    required this.username,
    required this.firstName,
    required this.lastName,
    required this.email,
    required this.role,
    required this.requiresVerification,
    this.verificationStatus,
  });

  factory Account.fromJson(Map<String, dynamic> json) {
    final role = json['role'] as String;
    if (role != 'student' && role != 'tutor') {
      throw const FormatException('Unsupported account role');
    }
    return Account(
      id: json['id'] as int,
      username: json['username'] as String,
      firstName: json['first_name'] as String,
      lastName: json['last_name'] as String,
      email: json['email'] as String,
      role: role,
      requiresVerification: json['requires_verification'] as bool,
      verificationStatus: json['verification_status'] as String?,
    );
  }

  final int id;
  final String username;
  final String firstName;
  final String lastName;
  final String email;
  final String role;
  final bool requiresVerification;
  final String? verificationStatus;
}

class AuthSession {
  const AuthSession({
    required this.account,
    required this.token,
    required this.expiresAt,
  });

  final Account account;
  final String token;
  final DateTime expiresAt;
}

class AuthException implements Exception {
  const AuthException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;
}

class Registration {
  const Registration({
    required this.firstName,
    required this.lastName,
    required this.username,
    required this.email,
    required this.gender,
    required this.role,
    required this.password,
    required this.confirmPassword,
  });

  final String firstName;
  final String lastName;
  final String username;
  final String email;
  final String gender;
  final String role;
  final String password;
  final String confirmPassword;

  Map<String, String> toJson() => {
    'first_name': firstName,
    'last_name': lastName,
    'username': username,
    'email': email,
    'gender': gender,
    'role': role,
    'password1': password,
    'password2': confirmPassword,
  };
}

abstract interface class AuthApi {
  Future<Account> register(Registration registration);
  Future<AuthSession> login(String username, String password);
  Future<Account> me(String token);
  Future<void> logout(String token);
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

class DjangoAuthApi implements AuthApi {
  const DjangoAuthApi({this.baseUrl, this.transport = _ioTransport});

  final String? baseUrl;
  final AuthTransport transport;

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
    return base.resolve(endpoint);
  }

  static Future<AuthResponse> _ioTransport(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      return await (() async {
        final request = await client.openUrl(method, uri);
        request.followRedirects = false;
        headers.forEach((name, value) => request.headers.set(name, value));

        // Django's WSGI development server needs the byte length of JSON
        // bodies. Do not send the payload using chunked transfer encoding.
        final bytes = body == null ? <int>[] : utf8.encode(body);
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
      })().timeout(const Duration(seconds: 18));
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String endpoint, {
    required int expectedStatus,
    Map<String, String>? data,
    String? token,
  }) async {
    final uri = _endpoint(endpoint);
    final AuthResponse response;
    try {
      response = await transport(
        method,
        uri,
        {
          'Accept': 'application/json',
          if (data != null) 'Content-Type': 'application/json; charset=utf-8',
          if (token != null) 'Authorization': 'Token $token',
        },
        data == null ? null : jsonEncode(data),
      ).timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const AuthException('The server took too long to respond. Try again.');
    } on IOException {
      throw const AuthException('Cannot connect to QuranConnect. Check your connection and try again.');
    } on FormatException {
      throw const AuthException('The server returned an invalid response.');
    }
    if (response.statusCode != expectedStatus) {
      throw AuthException(
        _errorMessage(response),
        statusCode: response.statusCode,
      );
    }
    if (expectedStatus == 204) return {};
    try {
      return jsonDecode(response.body) as Map<String, dynamic>;
    } on FormatException {
      throw const AuthException('The server returned an invalid response.');
    } on TypeError {
      throw const AuthException('The server returned an invalid response.');
    }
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

  Account _account(Map<String, dynamic> response) {
    try {
      return Account.fromJson(response['user'] as Map<String, dynamic>);
    } on TypeError {
      throw const AuthException('The server returned an invalid account.');
    } on FormatException {
      throw const AuthException('The server returned an invalid account.');
    }
  }

  @override
  Future<Account> register(Registration registration) async {
    final response = await _request(
      'POST', 'register/', expectedStatus: 201, data: registration.toJson(),
    );
    return _account(response);
  }

  @override
  Future<AuthSession> login(String username, String password) async {
    final response = await _request(
      'POST', 'login/', expectedStatus: 200,
      data: {'username': username, 'password': password},
    );
    try {
      final token = response['token'] as String;
      final expiry = DateTime.parse(response['expires_at'] as String);
      if (token.isEmpty || !expiry.isAfter(DateTime.now())) {
        throw const FormatException('Invalid session');
      }
      return AuthSession(
        account: _account(response), token: token, expiresAt: expiry,
      );
    } on TypeError {
      throw const AuthException('The server returned an invalid session.');
    } on FormatException {
      throw const AuthException('The server returned an invalid session.');
    }
  }

  @override
  Future<Account> me(String token) async =>
      _account(await _request('GET', 'me/', expectedStatus: 200, token: token));

  @override
  Future<void> logout(String token) async {
    await _request('POST', 'logout/', expectedStatus: 204, token: token);
  }
}
