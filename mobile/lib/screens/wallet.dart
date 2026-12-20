import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../theme.dart';
import '../wallet/wallet_api.dart';

class WalletScreen extends StatefulWidget {
  const WalletScreen({
    super.key,
    required this.api,
    required this.token,
    required this.scholar,
    required this.deposits,
    required this.onUnauthorized,
  });

  final WalletApi api;
  final String token;
  final bool scholar;
  final WalletDepositSession deposits;
  final VoidCallback onUnauthorized;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  final _amount = TextEditingController();
  WalletSummary? _wallet;
  List<WalletEntry> _entries = [];
  int _page = 0;
  bool _hasNext = false;
  bool _loading = false;
  bool _depositing = false;
  String? _loadError;
  String? _depositError;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _amount.text = widget.deposits.pendingAmount ?? '';
    _load(1);
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _handleError(AuthException error, {required bool deposit}) {
    if (!mounted) return;
    if (error.statusCode == 401) {
      widget.onUnauthorized();
      return;
    }
    setState(() {
      if (deposit) {
        _depositError = error.message;
      } else {
        _loadError = error.message;
      }
    });
  }

  Future<void> _load(int page) async {
    if (_loading || _depositing) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      if (page == 1) {
        final wallet = await widget.api.getWallet(widget.token);
        if (!mounted) return;
        setState(() => _wallet = wallet);
      }
      final history = await widget.api.listTransactions(widget.token, page: page);
      if (!mounted) return;
      setState(() {
        final entries = <int, WalletEntry>{
          if (page > 1) for (final entry in _entries) entry.id: entry,
          for (final entry in history.entries) entry.id: entry,
        };
        _entries = entries.values.toList();
        _page = page;
        _hasNext = history.hasNext;
      });
    } on AuthException catch (error) {
      _handleError(error, deposit: false);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _deposit() async {
    if (_loading || _depositing || widget.deposits.busy ||
        widget.scholar || _wallet?.canAddTestFunds != true) {
      return;
    }
    final normalized = normalizeTestDeposit(_amount.text);
    if (normalized == null) {
      setState(() => _depositError = 'Enter a test amount from USD 0.01 to 1000.00.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _depositing = true;
      _depositError = null;
      _notice = null;
      _amount.text = normalized;
    });
    var confirmed = false;
    try {
      final result = await widget.deposits.submit(widget.api, widget.token, normalized);
      if (!mounted) return;
      setState(() {
        _wallet = result.wallet;
        _entries = [
          result.entry,
          ..._entries.where((entry) => entry.id != result.entry.id),
        ];
        _page = 1;
        _hasNext = false;
        _amount.clear();
        _notice = result.replayed
            ? 'Your existing test deposit was confirmed.'
            : 'USD ${result.entry.amount} added to your test wallet.';
      });
      confirmed = true;
    } on AuthException catch (error) {
      _handleError(error, deposit: true);
    } finally {
      if (mounted) setState(() => _depositing = false);
    }
    if (mounted && confirmed) await _load(1);
  }

  Widget _balances(WalletSummary wallet) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: quranBlue,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.scholar ? 'Available earnings' : 'Available balance',
          style: const TextStyle(color: Colors.white, fontSize: 15)),
        const SizedBox(height: 8),
        Text('USD ${wallet.availableBalance}',
          key: const Key('wallet-available-balance'),
          style: const TextStyle(
            color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800,
          )),
        const SizedBox(height: 20),
        const Divider(color: Colors.white54),
        const SizedBox(height: 8),
        Text(widget.scholar ? 'Pending earnings in escrow' : 'Reserved in escrow',
          style: const TextStyle(color: Colors.white, fontSize: 14)),
        const SizedBox(height: 4),
        Text('USD ${wallet.heldBalance}',
          key: const Key('wallet-held-balance'),
          style: const TextStyle(
            color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700,
          )),
      ],
    ),
  );

  Widget _depositForm() {
    final pending = widget.deposits.pendingAmount != null;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: quranTint,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Add test funds',
            style: TextStyle(fontSize: 19, color: quranInk, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('Simulated funds only. You will not be charged.',
            style: TextStyle(color: quranMuted, height: 1.35)),
          if (pending) ...[
            const SizedBox(height: 10),
            const Text('The previous deposit is not yet confirmed. Retry the same amount to avoid a duplicate credit.',
              key: Key('wallet-pending-deposit'),
              style: TextStyle(color: quranInk, height: 1.4)),
          ],
          const SizedBox(height: 14),
          TextField(
            key: const Key('wallet-deposit-amount'),
            controller: _amount,
            enabled: !_depositing && !_loading,
            readOnly: pending,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount (USD)', hintText: '25.00'),
          ),
          if (_depositError != null) ...[
            const SizedBox(height: 10),
            Text(_depositError!, key: const Key('wallet-deposit-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('wallet-deposit-submit'),
            onPressed: _loading || _depositing || widget.deposits.busy ? null : _deposit,
            child: Text(_depositing ? 'Confirming…' : pending ? 'Retry test deposit' : 'Add test funds'),
          ),
        ],
      ),
    );
  }

  Widget _transaction(WalletEntry entry) {
    final credit = entry.type == 'credit';
    final color = credit ? const Color(0xFF176B55) : quranInk;
    final time = entry.createdAt.toLocal();
    final date = MaterialLocalizations.of(context).formatShortDate(time);
    return Container(
      key: ValueKey('wallet-entry-${entry.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFDCE6E9)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: quranTint,
            foregroundColor: color,
            child: Icon(credit ? Icons.arrow_downward : Icons.arrow_upward),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.note.isEmpty ? (credit ? 'Credit' : 'Debit') : entry.note,
                  style: const TextStyle(color: quranInk, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(date, style: const TextStyle(color: quranMuted, fontSize: 13)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text('${credit ? '+' : '-'}USD ${entry.amount}',
              textAlign: TextAlign.end,
              style: TextStyle(color: color, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wallet = _wallet;
    return PopScope(
      canPop: !_depositing,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.scholar ? 'Earnings and wallet' : 'Wallet'),
          actions: [
            IconButton(
              key: const Key('wallet-refresh'),
              tooltip: 'Refresh wallet',
              onPressed: _loading || _depositing ? null : () => _load(1),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: wallet == null && _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () => _load(1),
                  child: ListView(
                    key: const Key('wallet-list'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    children: [
                      if (_loading || _depositing) const LinearProgressIndicator(),
                      if (wallet != null) ...[
                        _balances(wallet),
                        const SizedBox(height: 18),
                        if (!widget.scholar && wallet.canAddTestFunds) ...[
                          _depositForm(),
                          const SizedBox(height: 18),
                        ] else if (widget.deposits.pendingAmount != null) ...[
                          const Text('A prior test deposit is unconfirmed. Refresh your transaction history before starting another.'),
                          const SizedBox(height: 18),
                        ],
                      ],
                      if (_notice != null) ...[
                        Text(_notice!, key: const Key('wallet-notice'),
                          style: const TextStyle(color: Color(0xFF176B55), fontWeight: FontWeight.w600)),
                        const SizedBox(height: 12),
                      ],
                      if (_loadError != null) ...[
                        Text(_loadError!, key: const Key('wallet-load-error'),
                          style: TextStyle(color: Theme.of(context).colorScheme.error)),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: _loading || _depositing ? null : () => _load(1),
                          child: const Text('Try again'),
                        ),
                        const SizedBox(height: 16),
                      ],
                      const Text('Transaction history',
                        style: TextStyle(fontSize: 20, color: quranInk, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 12),
                      if (_page > 0 && _entries.isEmpty)
                        const Text('No transactions yet.',
                          key: Key('wallet-empty-history'),
                          style: TextStyle(color: quranMuted)),
                      for (final entry in _entries) _transaction(entry),
                      if (_hasNext)
                        OutlinedButton(
                          key: const Key('wallet-next-page'),
                          onPressed: _loading || _depositing ? null : () => _load(_page + 1),
                          child: const Text('Load more transactions'),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
