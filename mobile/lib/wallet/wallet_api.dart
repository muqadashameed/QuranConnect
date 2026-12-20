import 'dart:math';

import '../api/json_api_client.dart';

String _money(Object? value) {
  if (value is! String || !RegExp(r'^\d+\.\d{2}$').hasMatch(value)) {
    throw const FormatException('Invalid monetary value');
  }
  return value;
}

/// Parse user-entered USD exactly as cents, without floating-point arithmetic.
String? normalizeTestDeposit(String input) {
  final value = input.trim();
  if (!RegExp(r'^\d{1,4}(\.\d{1,2})?$').hasMatch(value)) return null;
  final parts = value.split('.');
  final cents = int.parse(parts[0]) * 100 +
      (parts.length == 2 ? int.parse(parts[1].padRight(2, '0')) : 0);
  if (cents < 1 || cents > 100000) return null;
  return '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
}

String newDepositRequestId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class WalletSummary {
  const WalletSummary({
    required this.availableBalance,
    required this.heldBalance,
    required this.canAddTestFunds,
  });

  factory WalletSummary.fromJson(Map<String, dynamic> data) {
    if (data['currency'] != 'USD') throw const FormatException('Unsupported currency');
    return WalletSummary(
      availableBalance: _money(data['available_balance']),
      heldBalance: _money(data['held_balance']),
      canAddTestFunds: data['can_add_test_funds'] as bool,
    );
  }

  final String availableBalance;
  final String heldBalance;
  final bool canAddTestFunds;
}

class WalletEntry {
  const WalletEntry({
    required this.id,
    required this.type,
    required this.amount,
    required this.note,
    required this.createdAt,
  });

  factory WalletEntry.fromJson(Map<String, dynamic> data) {
    final type = data['transaction_type'] as String;
    if (type != 'credit' && type != 'debit') {
      throw const FormatException('Unknown transaction type');
    }
    return WalletEntry(
      id: data['id'] as int,
      type: type,
      amount: _money(data['amount']),
      note: data['note'] as String,
      createdAt: DateTime.parse(data['created_at'] as String),
    );
  }

  final int id;
  final String type;
  final String amount;
  final String note;
  final DateTime createdAt;
}

class WalletHistory {
  const WalletHistory({required this.entries, required this.hasNext});
  final List<WalletEntry> entries;
  final bool hasNext;
}

class DepositResult {
  const DepositResult({
    required this.wallet,
    required this.entry,
    required this.replayed,
  });
  final WalletSummary wallet;
  final WalletEntry entry;
  final bool replayed;
}

abstract interface class WalletApi {
  Future<WalletSummary> getWallet(String token);
  Future<WalletHistory> listTransactions(String token, {int page = 1});
  Future<DepositResult> addTestFunds(
    String token, {
    required String amount,
    required String requestId,
  });
}

class DjangoWalletApi implements WalletApi {
  const DjangoWalletApi({this.baseUrl, this.transport = JsonApiClient.ioTransport});

  final String? baseUrl;
  final AuthTransport transport;

  JsonApiClient get _client => JsonApiClient(baseUrl: baseUrl, transport: transport);

  T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      throw const AuthException('The server returned invalid wallet data.');
    } on TypeError {
      throw const AuthException('The server returned invalid wallet data.');
    }
  }

  @override
  Future<WalletSummary> getWallet(String token) async {
    final data = await _client.request(
      'GET', '../wallet/', expectedStatus: 200, token: token,
    );
    return _parse(() => WalletSummary.fromJson(data));
  }

  @override
  Future<WalletHistory> listTransactions(String token, {int page = 1}) async {
    if (page < 1) throw const AuthException('Invalid transaction page.');
    final data = await _client.request(
      'GET', '../wallet/transactions/?page=$page', expectedStatus: 200, token: token,
    );
    return _parse(() => WalletHistory(
      entries: (data['results'] as List<dynamic>).map(
        (item) => WalletEntry.fromJson(item as Map<String, dynamic>),
      ).toList(),
      hasNext: (data['next'] as String?) != null,
    ));
  }

  @override
  Future<DepositResult> addTestFunds(
    String token, {
    required String amount,
    required String requestId,
  }) async {
    final normalized = normalizeTestDeposit(amount);
    if (normalized == null) {
      throw const AuthException('Enter an amount from USD 0.01 to 1000.00.');
    }
    final data = await _client.request(
      'POST', '../wallet/test-deposits/', expectedStatus: 201,
      additionalExpectedStatuses: const {200}, token: token,
      data: {'amount': normalized, 'request_id': requestId},
    );
    return _parse(() => DepositResult(
      wallet: WalletSummary.fromJson(data['wallet'] as Map<String, dynamic>),
      entry: WalletEntry.fromJson(data['transaction'] as Map<String, dynamic>),
      replayed: data['replayed'] as bool,
    ));
  }
}

/// Keeps the logical deposit request in the signed-in session when an outcome
/// is uncertain. Reopening the wallet must not create a new credit on retry.
class WalletDepositSession {
  WalletDepositSession({String Function()? requestIdFactory})
      : _requestIdFactory = requestIdFactory ?? newDepositRequestId;

  final String Function() _requestIdFactory;
  String? _pendingAmount;
  String? _requestId;
  bool _uncertain = false;
  bool _busy = false;

  String? get pendingAmount => _pendingAmount;
  bool get busy => _busy;

  void _clear() {
    _pendingAmount = null;
    _requestId = null;
    _uncertain = false;
  }

  Future<DepositResult> submit(WalletApi api, String token, String rawAmount) async {
    if (_busy) throw const AuthException('A test deposit is already in progress.');
    final amount = normalizeTestDeposit(rawAmount);
    if (amount == null) throw const AuthException('Enter an amount from USD 0.01 to 1000.00.');
    if (_pendingAmount != null && _pendingAmount != amount) {
      throw const AuthException('Retry the existing deposit before starting another.');
    }
    _pendingAmount = amount;
    _requestId ??= _requestIdFactory();
    _busy = true;
    try {
      final result = await api.addTestFunds(
        token, amount: amount, requestId: _requestId!,
      );
      _clear();
      return result;
    } on AuthException catch (error) {
      // A first, definitive rejection means nothing was credited. If a prior
      // attempt was ambiguous, keep its ID even if this retry is rejected.
      if (!_uncertain && const {400, 403, 409}.contains(error.statusCode)) {
        _clear();
      } else {
        _uncertain = true;
      }
      rethrow;
    } finally {
      _busy = false;
    }
  }
}
