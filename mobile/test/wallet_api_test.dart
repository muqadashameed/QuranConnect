import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/api/json_api_client.dart';
import 'package:quranconnect/wallet/wallet_api.dart';

const _base = 'https://example.com/api/v1/auth/';
const _summary = {
  'currency': 'USD', 'available_balance': '25.50',
  'held_balance': '12.25', 'can_add_test_funds': true,
};
const _entry = {
  'id': 7, 'transaction_type': 'credit', 'amount': '25.50',
  'note': 'Simulated test deposit', 'created_at': '2026-12-20T12:00:00Z',
};
const _key = '15cc9a4b-7f9b-4775-80f1-3e907fcda854';

DepositResult _result() => DepositResult(
  wallet: WalletSummary.fromJson(_summary),
  entry: WalletEntry.fromJson(_entry), replayed: false,
);

class _DepositApi implements WalletApi {
  final requests = <({String amount, String requestId})>[];
  AuthException? error;
  Completer<DepositResult>? completer;

  @override
  Future<WalletSummary> getWallet(String token) async => WalletSummary.fromJson(_summary);

  @override
  Future<WalletHistory> listTransactions(String token, {int page = 1}) async =>
      const WalletHistory(entries: [], hasNext: false);

  @override
  Future<DepositResult> addTestFunds(
    String token, {
    required String amount,
    required String requestId,
  }) async {
    requests.add((amount: amount, requestId: requestId));
    if (error != null) throw error!;
    if (completer != null) return completer!.future;
    return _result();
  }
}

void main() {
  test('Test amount validation uses exact cents and bounded values', () {
    expect(normalizeTestDeposit(' 25.5 '), '25.50');
    expect(normalizeTestDeposit('0.01'), '0.01');
    expect(normalizeTestDeposit('1000'), '1000.00');
    for (final invalid in ['', '0', '-1', '1000.01', '1.001', '1e2', 'NaN', '1,000']) {
      expect(normalizeTestDeposit(invalid), isNull);
    }
    final pattern = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    expect(newDepositRequestId(), matches(pattern));
  });

  test('Wallet summary uses authorized sibling endpoint', () async {
    final api = DjangoWalletApi(baseUrl: _base,
      transport: (method, uri, headers, body) async {
        expect(method, 'GET');
        expect(uri.toString(), 'https://example.com/api/v1/wallet/');
        expect(headers['Authorization'], 'Token test-token');
        expect(body, isNull);
        return AuthResponse(200, jsonEncode(_summary));
      },
    );
    final wallet = await api.getWallet('test-token');
    expect(wallet.availableBalance, '25.50');
    expect(wallet.heldBalance, '12.25');
    expect(wallet.canAddTestFunds, isTrue);
  });

  test('Transaction history uses a local page number, not a server next URL', () async {
    final api = DjangoWalletApi(baseUrl: _base,
      transport: (method, uri, headers, body) async {
        expect(uri.toString(), 'https://example.com/api/v1/wallet/transactions/?page=2');
        return AuthResponse(200, jsonEncode({'results': [_entry], 'next': 'https://untrusted.example/next'}));
      },
    );
    final history = await api.listTransactions('test-token', page: 2);
    expect(history.entries.single.id, 7);
    expect(history.hasNext, isTrue);
  });

  test('Test deposit accepts both first credit and idempotent replay status', () async {
    for (final code in [201, 200]) {
      final api = DjangoWalletApi(baseUrl: _base,
        transport: (method, uri, headers, body) async {
          expect(method, 'POST');
          expect(uri.toString(), 'https://example.com/api/v1/wallet/test-deposits/');
          expect(headers['Authorization'], 'Token test-token');
          expect(jsonDecode(body!), {'amount': '25.50', 'request_id': _key});
          return AuthResponse(code, jsonEncode({
            'wallet': _summary, 'transaction': _entry, 'replayed': code == 200,
          }));
        },
      );
      final result = await api.addTestFunds('test-token', amount: '25.5', requestId: _key);
      expect(result.replayed, code == 200);
      expect(result.entry.amount, '25.50');
    }
  });

  test('Invalid test amount does not reach the network', () async {
    final api = DjangoWalletApi(baseUrl: _base,
      transport: (_, _, _, _) async => throw StateError('Unexpected request'),
    );
    await expectLater(api.addTestFunds('test-token', amount: '1001', requestId: _key),
      throwsA(isA<AuthException>()));
  });

  test('Malformed wallet response is rejected instead of inventing a balance', () async {
    final api = DjangoWalletApi(baseUrl: _base,
      transport: (_, _, _, _) async => AuthResponse(200, jsonEncode({
        ..._summary, 'available_balance': 'not a balance',
      })),
    );
    await expectLater(api.getWallet('test-token'), throwsA(isA<AuthException>()));
  });

  test('Ambiguous deposit reuses request ID and disallows a different amount', () async {
    final api = _DepositApi()..error = const AuthException('Network unavailable');
    final session = WalletDepositSession(requestIdFactory: () => _key);
    await expectLater(session.submit(api, 'token', '25.50'), throwsA(isA<AuthException>()));
    expect(session.pendingAmount, '25.50');
    await expectLater(session.submit(api, 'token', '30'), throwsA(isA<AuthException>()));
    expect(api.requests.length, 1);
    api.error = const AuthException('Temporarily forbidden', statusCode: 403);
    await expectLater(session.submit(api, 'token', '25.50'), throwsA(isA<AuthException>()));
    expect(session.pendingAmount, '25.50');
    api.error = null;
    await session.submit(api, 'token', '25.5');
    expect(api.requests.map((r) => r.requestId), everyElement(_key));
    expect(session.pendingAmount, isNull);
  });

  test('First definitive validation error allows a new logical request', () async {
    var next = 0;
    final session = WalletDepositSession(requestIdFactory: () => 'key-${++next}');
    final api = _DepositApi()..error = const AuthException('Invalid amount', statusCode: 400);
    await expectLater(session.submit(api, 'token', '25.50'), throwsA(isA<AuthException>()));
    expect(session.pendingAmount, isNull);
    api.error = null;
    await session.submit(api, 'token', '10');
    expect(api.requests.map((r) => r.requestId).toList(), ['key-1', 'key-2']);
  });

  test('The session blocks a simultaneous duplicate tap', () async {
    final session = WalletDepositSession(requestIdFactory: () => _key);
    final api = _DepositApi()..completer = Completer<DepositResult>();
    final first = session.submit(api, 'token', '25.50');
    await expectLater(session.submit(api, 'token', '25.50'), throwsA(isA<AuthException>()));
    expect(api.requests.length, 1);
    api.completer!.complete(_result());
    await first;
    expect(session.busy, isFalse);
  });
}
