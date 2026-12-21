import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/screens/wallet.dart';
import 'package:quranconnect/wallet/wallet_api.dart';

class _FakeWalletApi implements WalletApi {
  WalletSummary wallet = const WalletSummary(
    availableBalance: '0.00', heldBalance: '0.00', canAddTestFunds: true,
  );
  final List<WalletEntry> entries = [];
  final List<String> requestIds = [];
  AuthException? loadError;
  AuthException? depositError;
  bool hasNext = false;
  int lastPage = 0;

  @override
  Future<WalletSummary> getWallet(String token) async {
    if (loadError != null) throw loadError!;
    return wallet;
  }

  @override
  Future<WalletHistory> listTransactions(String token, {int page = 1}) async {
    lastPage = page;
    return WalletHistory(
      entries: hasNext ? entries.skip(page - 1).take(1).toList() : List.of(entries),
      hasNext: hasNext && page == 1,
    );
  }

  @override
  Future<DepositResult> addTestFunds(
    String token, {
    required String amount,
    required String requestId,
  }) async {
    requestIds.add(requestId);
    if (depositError != null) throw depositError!;
    final entry = WalletEntry(
      id: entries.length + 1, type: 'credit', amount: amount,
      note: 'Simulated test deposit', createdAt: DateTime(2026, 12, 20),
    );
    entries.insert(0, entry);
    wallet = WalletSummary(availableBalance: amount, heldBalance: '0.00', canAddTestFunds: true);
    return DepositResult(wallet: wallet, entry: entry, replayed: false);
  }
}

Future<void> _show(
  WidgetTester tester, _FakeWalletApi api, {
  bool scholar = false, WalletDepositSession? deposits, VoidCallback? onUnauthorized,
}) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: WalletScreen(
    api: api, token: 'test-token', scholar: scholar,
    deposits: deposits ?? WalletDepositSession(),
    onUnauthorized: onUnauthorized ?? () {},
  )));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _enterAmount(WidgetTester tester, String amount) async {
  final finder = find.byKey(const Key('wallet-deposit-amount'));
  await tester.ensureVisible(finder);
  await tester.enterText(finder, amount);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Student adds test funds, balance and history update', (tester) async {
    final api = _FakeWalletApi();
    await _show(tester, api);
    expect(find.text('No transactions yet.'), findsOneWidget);
    await _enterAmount(tester, '25.5');
    await _tap(tester, 'wallet-deposit-submit');
    expect(api.requestIds.length, 1);
    final balance = tester.widget<Text>(find.byKey(const Key('wallet-available-balance')));
    expect(balance.data, 'USD 25.50');
    expect(find.byKey(const Key('wallet-entry-1')), findsOneWidget);
    expect(find.text('USD 25.50 added to your test wallet.'), findsOneWidget);
  });

  testWidgets('Scholar can view earnings and escrow but cannot deposit', (tester) async {
    final api = _FakeWalletApi()..wallet = const WalletSummary(
      availableBalance: '12.50', heldBalance: '5.00', canAddTestFunds: false,
    );
    await _show(tester, api, scholar: true);
    expect(find.text('Available earnings'), findsOneWidget);
    expect(find.text('USD 12.50'), findsOneWidget);
    expect(find.text('USD 5.00'), findsOneWidget);
    expect(find.byKey(const Key('wallet-deposit-submit')), findsNothing);
  });

  testWidgets('Scholar history shows the project title and payment amount', (tester) async {
    final api = _FakeWalletApi()
      ..wallet = const WalletSummary(
        availableBalance: '7.00', heldBalance: '0.00', canAddTestFunds: false,
      )
      ..entries.add(WalletEntry(
        id: 1, type: 'credit', amount: '7.00',
        note: 'Escrow released for Learn Tajweed',
        createdAt: DateTime(2026, 12, 21),
      ));
    await _show(tester, api, scholar: true);
    expect(find.text('Escrow released for Learn Tajweed'), findsOneWidget);
    expect(find.text('+USD 7.00'), findsOneWidget);
    expect(find.textContaining('request #'), findsNothing);
  });

  testWidgets('Student does not see test funding when server disables it', (tester) async {
    final api = _FakeWalletApi()..wallet = const WalletSummary(
      availableBalance: '0.00', heldBalance: '0.00', canAddTestFunds: false,
    );
    await _show(tester, api);
    expect(find.byKey(const Key('wallet-deposit-submit')), findsNothing);
  });

  testWidgets('Invalid deposit is rejected locally', (tester) async {
    final api = _FakeWalletApi();
    await _show(tester, api);
    await _enterAmount(tester, '1000.01');
    await _tap(tester, 'wallet-deposit-submit');
    expect(api.requestIds, isEmpty);
    expect(find.byKey(const Key('wallet-deposit-error')), findsOneWidget);
  });

  testWidgets('Ambiguous retry keeps the same request ID', (tester) async {
    final api = _FakeWalletApi()..depositError = const AuthException('Connection lost');
    final deposits = WalletDepositSession();
    await _show(tester, api, deposits: deposits);
    await _enterAmount(tester, '25.50');
    await _tap(tester, 'wallet-deposit-submit');
    expect(find.text('Retry test deposit'), findsOneWidget);
    expect(deposits.pendingAmount, '25.50');
    final field = tester.widget<TextField>(find.byKey(const Key('wallet-deposit-amount')));
    expect(field.readOnly, isTrue);
    api.depositError = null;
    await _tap(tester, 'wallet-deposit-submit');
    expect(api.requestIds.length, 2);
    expect(api.requestIds.first, api.requestIds.last);
    expect(deposits.pendingAmount, isNull);
  });

  testWidgets('Wallet history supports loading another page', (tester) async {
    final api = _FakeWalletApi()
      ..hasNext = true
      ..entries.addAll([
        WalletEntry(id: 2, type: 'credit', amount: '20.00', note: 'Second credit', createdAt: DateTime(2026, 12, 20)),
        WalletEntry(id: 1, type: 'credit', amount: '10.00', note: 'First credit', createdAt: DateTime(2026, 12, 19)),
      ]);
    await _show(tester, api);
    await _tap(tester, 'wallet-next-page');
    expect(api.lastPage, 2);
    expect(find.byKey(const Key('wallet-entry-2')), findsOneWidget);
    expect(find.byKey(const Key('wallet-entry-1')), findsOneWidget);
    expect(find.byKey(const Key('wallet-next-page')), findsNothing);
  });

  testWidgets('Expired session calls the unauthorized handler', (tester) async {
    final api = _FakeWalletApi()..loadError = const AuthException('Expired', statusCode: 401);
    var signedOut = false;
    await _show(tester, api, onUnauthorized: () => signedOut = true);
    expect(signedOut, isTrue);
  });
}
