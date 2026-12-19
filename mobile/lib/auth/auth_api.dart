import '../api/json_api_client.dart';

export '../api/json_api_client.dart' show AuthException, AuthResponse, AuthTransport;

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

class DjangoAuthApi implements AuthApi {
  const DjangoAuthApi({this.baseUrl, this.transport = JsonApiClient.ioTransport});

  final String? baseUrl;
  final AuthTransport transport;

  Future<Map<String, dynamic>> _request(
    String method,
    String endpoint, {
    required int expectedStatus,
    Map<String, String>? data,
    String? token,
  }) => JsonApiClient(baseUrl: baseUrl, transport: transport).request(
    method,
    endpoint,
    expectedStatus: expectedStatus,
    data: data,
    token: token,
  );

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
