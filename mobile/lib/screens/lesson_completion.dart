import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../learning/completion.dart';
import '../theme.dart';

class LessonCompletionScreen extends StatefulWidget {
  const LessonCompletionScreen({
    super.key,
    required this.api,
    required this.token,
    required this.requestId,
    required this.scholar,
    required this.onUnauthorized,
    this.onReview,
  });

  final LessonCompletionApi api;
  final String token;
  final int requestId;
  final bool scholar;
  final VoidCallback onUnauthorized;
  final Future<void> Function(int)? onReview;

  @override
  State<LessonCompletionScreen> createState() => _LessonCompletionScreenState();
}

class _LessonCompletionScreenState extends State<LessonCompletionScreen> {
  LessonCompletion? _status;
  bool _loading = false, _submitting = false, _confirming = false, _fresh = false;
  String? _error, _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _mayConfirm => !widget.scholar && _fresh &&
      _status?.canComplete == true && !_loading && !_submitting && !_confirming;

  Future<void> _load({bool afterWriteFailure = false}) async {
    if (_loading || _submitting || _confirming) return;
    setState(() {
      _loading = true;
      _fresh = false;
      _error = null;
      if (!afterWriteFailure) _notice = null;
    });
    try {
      final status = await widget.api.getCompletion(widget.token, widget.requestId);
      if (!mounted) return;
      setState(() {
        _status = status;
        _fresh = true;
        if (afterWriteFailure && status.isCompleted) {
          _notice = 'Completion confirmed after refreshing.';
        }
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirm() async {
    if (!_mayConfirm) return;
    final preview = _status!;
    setState(() => _confirming = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm lesson completion?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Confirm only if your agreed lesson has finished.'),
              const SizedBox(height: 16),
              Text(preview.scholarName, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('USD ${preview.lockedAmount}', key: const Key('completion-confirm-amount'),
                style: const TextStyle(color: quranBlue, fontSize: 26, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              const Text('This releases the funds already held in escrow to your scholar. '
                'Your wallet will not be charged again.'),
              const SizedBox(height: 12),
              const Text('The request will close and its chat will become read-only. '
                'You cannot undo this confirmation here. Simulated funds only.',
                style: TextStyle(color: quranMuted)),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('completion-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('completion-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Complete and release'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (confirmed != true || !_mayConfirm) return;

    setState(() {
      _submitting = true;
      _fresh = false;
      _error = null;
      _notice = null;
    });
    var refresh = false;
    try {
      final result = await widget.api.completeLesson(widget.token, widget.requestId);
      if (!mounted) return;
      if (!result.isCompleted || result.requestId != preview.requestId ||
          result.escrowId != preview.escrowId || result.lockedAmount != preview.lockedAmount) {
        throw const AuthException('The completion response needs verification.');
      }
      setState(() {
        _status = result;
        _fresh = true;
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() {
          _notice = switch (error.code) {
            'wallet_limit' => 'The scholar wallet cannot receive this amount. The release needs review.',
            'escrow_frozen' => 'The escrow is frozen. No new release is allowed.',
            'reservation_inconsistent' || 'completion_inconsistent' || 'escrow_inconsistent' ||
              'award_inconsistent' => 'The escrow records need review before release.',
            _ => 'Could not confirm the release response. Check the refreshed status before trying again.',
          };
        });
        // A response can be lost after the transaction committed. Do not
        // optimistically mark complete or enable another confirmation from
        // the outdated preview. Reconcile by fetching the authoritative state.
        refresh = true;
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
    if (mounted && refresh) await _load(afterWriteFailure: true);
  }

  String _heading(LessonCompletion status) {
    if (status.isCompleted) return 'Lesson completed';
    return switch (status.escrowState) {
      'frozen' => 'Escrow frozen',
      'refunded' => 'Escrow refunded',
      'released' => 'Escrow released',
      _ => status.requestStatus == 'Closed' ? 'Request closed' : 'Awaiting confirmation',
    };
  }

  Widget _summary(LessonCompletion status) {
    final completed = status.isCompleted;
    return Container(
      key: const Key('completion-status'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: completed ? const Color(0xFFE8F6EE) : quranTint,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(completed ? Icons.check_circle_outline : Icons.lock_outline,
              color: completed ? const Color(0xFF176B55) : quranBlue, size: 26),
            const SizedBox(width: 10),
            Expanded(child: Text(_heading(status),
              style: const TextStyle(fontSize: 20, color: quranInk, fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 18),
          Text(completed || status.escrowState == 'released'
              ? 'Released from escrow' : 'Reserved lesson amount',
            style: const TextStyle(color: quranMuted)),
          const SizedBox(height: 5),
          Text('USD ${status.lockedAmount}', key: const Key('completion-amount'),
            style: const TextStyle(color: quranInk, fontSize: 31, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          Text('Scholar: ${status.scholarName}', style: const TextStyle(color: quranInk)),
          const SizedBox(height: 6),
          Text('Request: ${status.requestStatus}', style: const TextStyle(color: quranMuted)),
          if (status.completedAt != null) ...[
            const SizedBox(height: 6),
            Text('Completed: ${MaterialLocalizations.of(context).formatShortDate(status.completedAt!.toLocal())}',
              style: const TextStyle(color: quranMuted)),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return PopScope<void>(
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Lesson completion'),
          actions: [
            IconButton(
              key: const Key('completion-refresh'), tooltip: 'Refresh completion',
              onPressed: _loading || _submitting || _confirming ? null : () => _load(),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: _loading && status == null
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                key: const Key('completion-list'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                children: [
                  if (_loading || _submitting) const LinearProgressIndicator(),
                  if (_submitting) const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10),
                    child: Text('Confirming release…', style: TextStyle(color: quranMuted)),
                  ),
                  if (_error != null) ...[
                    Text(_error!, key: const Key('completion-error'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: _loading || _submitting ? null : () => _load(),
                      child: const Text('Try again'),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_notice != null) ...[
                    Text(_notice!, key: const Key('completion-notice'),
                      style: const TextStyle(color: quranMuted)),
                    const SizedBox(height: 14),
                  ],
                  if (status != null) ...[
                    Text(status.requestTitle, style: const TextStyle(
                      color: quranInk, fontSize: 24, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 16),
                    _summary(status),
                    const SizedBox(height: 20),
                    Text(widget.scholar ? 'Your earnings' : 'Your wallet',
                      style: const TextStyle(color: quranInk, fontSize: 19, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    Text('Available ${widget.scholar ? 'earnings' : 'balance'}: USD ${status.wallet.availableBalance}',
                      key: const Key('completion-wallet-available'), style: const TextStyle(color: quranInk)),
                    const SizedBox(height: 6),
                    Text('Total held in escrow: USD ${status.wallet.heldBalance}',
                      key: const Key('completion-wallet-held'), style: const TextStyle(color: quranMuted)),
                    const SizedBox(height: 18),
                    if (status.isCompleted)
                      Text(widget.scholar
                          ? 'The student confirmed the lesson. The released amount is included in your available earnings.'
                          : 'Your scholar received the reserved amount. Your available balance was not charged again.',
                        style: const TextStyle(color: quranInk, height: 1.45))
                    else if (!status.canComplete)
                      Text(status.blockerMessage ?? 'This request cannot be completed.',
                        key: const Key('completion-blocker'), style: const TextStyle(color: quranMuted, height: 1.45))
                    else if (widget.scholar)
                      const Text('Only the student can confirm lesson completion.',
                        style: TextStyle(color: quranMuted))
                    else ...[
                      const Text('After the agreed lesson ends, confirm completion to release the reserved funds.',
                        style: TextStyle(color: quranMuted, height: 1.45)),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        key: const Key('completion-start'),
                        onPressed: _mayConfirm ? _confirm : null,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('Confirm lesson completion'),
                      ),
                    ],
                    if (status.isCompleted && widget.onReview != null) ...[
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        key: const Key('completion-review'),
                        onPressed: _loading || _submitting || !_fresh
                            ? null : () => widget.onReview!(widget.requestId),
                        icon: const Icon(Icons.star_outline),
                        label: Text(widget.scholar ? 'View lesson review' : 'Rate or view review'),
                      ),
                    ],
                    const SizedBox(height: 18),
                    const Text('Simulated funds only. No real payment is processed.',
                      style: TextStyle(color: quranMuted, fontSize: 12)),
                  ],
                ],
              ),
            ),
        ),
      ),
    );
  }
}
