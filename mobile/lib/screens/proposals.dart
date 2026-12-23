import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../learning/learning_api.dart';
import '../theme.dart';
import 'lesson_completion.dart';

/// With a request ID, displays the role-scoped list for that request.
/// Without a request ID, displays the signed-in scholar's submissions.
class ProposalsScreen extends StatefulWidget {
  const ProposalsScreen({
    super.key,
    required this.api,
    required this.token,
    required this.scholar,
    required this.onUnauthorized,
    this.request,
    this.requiresVerification = false,
    this.onReview,
    this.onSchedule,
  }) : assert(scholar || request != null);

  final LearningApi api;
  final String token;
  final bool scholar;
  final LearningRequest? request;
  final bool requiresVerification;
  final VoidCallback onUnauthorized;
  final Future<void> Function(int)? onReview;
  final Future<void> Function(int)? onSchedule;

  @override
  State<ProposalsScreen> createState() => _ProposalsScreenState();
}

class _ProposalsScreenState extends State<ProposalsScreen> {
  List<Proposal> _proposals = [];
  int _count = 0;
  int _page = 0;
  bool _busy = false;
  bool _hasNext = false;
  String? _error;
  final _scroll = ScrollController();
  bool _confirming = false;
  bool _awarding = false;
  String? _awardError;
  ProposalAwardResult? _awardResult;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int page) async {
    if (_busy || _awarding || _confirming) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.listProposals(
        widget.token, requestId: widget.request?.id, page: page,
      );
      if (!mounted) return;
      setState(() {
        final items = <int, Proposal>{
          if (page > 1) for (final item in _proposals) item.id: item,
          for (final item in result.proposals) item.id: item,
        };
        _proposals = items.values.toList();
        _count = result.count;
        _page = page;
        _hasNext = result.hasNext;
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _canSubmit =>
      widget.scholar && widget.request?.status == 'Open' &&
      !widget.requiresVerification && _page > 0 && _count == 0 &&
      !_busy && _error == null;

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final submitted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ProposalFormScreen(
        api: widget.api,
        token: widget.token,
        request: widget.request!,
        onUnauthorized: widget.onUnauthorized,
      )),
    );
    if (!mounted) return;
    await _load(1);
    if (mounted && submitted == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Proposal submitted successfully.')),
      );
    }
  }

  bool _hasCompletion(Proposal proposal) => proposal.status == 'Awarded' &&
      const {'Awarded', 'Closed'}.contains(proposal.jobStatus);

  Future<void> _openCompletion(Proposal proposal) async {
    if (!_hasCompletion(proposal) || _busy || _awarding || _confirming) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => LessonCompletionScreen(
      api: widget.api, token: widget.token, requestId: proposal.jobId,
      scholar: widget.scholar, onUnauthorized: widget.onUnauthorized,
      onReview: widget.onReview,
    )));
    if (!mounted) return;
    // The acceptance receipt describes the earlier reservation, not the
    // current escrow. Reload authoritative proposal/job state after the route.
    setState(() => _awardResult = null);
    await _load(1);
  }

  bool _canAccept(Proposal proposal) =>
      !widget.scholar && widget.request?.id == proposal.jobId &&
      proposal.status == 'Pending' && proposal.jobStatus == 'Open' &&
      _awardResult == null &&
      !_proposals.any((item) => item.jobStatus != 'Open');

  Future<void> _accept(Proposal proposal) async {
    if (!_canAccept(proposal) || _busy || _awarding || _confirming || _error != null) {
      return;
    }
    _confirming = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Accept proposal?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(proposal.scholarName, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              const Text('Escrow reservation (one hourly rate)'),
              Text('USD ${proposal.hourlyRate}', style: const TextStyle(
                color: quranBlue, fontSize: 24, fontWeight: FontWeight.w800,
              )),
              const SizedBox(height: 12),
              const Text(
                'This amount will be held from your test wallet. The scholar will be notified '
                'and other pending proposals will be rejected. The funds will not be released yet.',
              ),
              const SizedBox(height: 8),
              const Text('Simulated funds only.', style: TextStyle(color: quranMuted)),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('proposal-award-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('proposal-award-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Accept and reserve'),
          ),
        ],
      ),
    );
    _confirming = false;
    if (!mounted || confirmed != true || !_canAccept(proposal) || _busy) return;

    setState(() {
      _awarding = true;
      _awardError = null;
    });
    var refresh = false;
    try {
      final result = await widget.api.awardProposal(
        widget.token, proposal.jobId, proposal.id,
      );
      if (!mounted) return;
      setState(() {
        _awardResult = result;
        // The atomic response confirms that all other pending proposals
        // are rejected. Refresh the paginated list for authoritative data.
        _proposals = _proposals.map((item) => item.id == result.proposal.id
            ? result.proposal
            : item.withStatuses(
                status: item.status == 'Pending' ? 'Rejected' : item.status,
                jobStatus: 'Awarded',
              )).toList();
      });
      refresh = true;
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
        return;
      }
      setState(() {
        _awardError = switch (error.code) {
          'insufficient_funds' =>
            'Not enough test funds. Open Wallet from Home, add test funds, and return to this proposal.',
          'scholar_unavailable' => 'This scholar is no longer available or verified.',
          'invalid_rate' => 'This proposal has an invalid hourly rate and cannot be accepted.',
          _ => switch (error.statusCode) {
            403 => 'Your account cannot accept proposals in this environment.',
            404 || 409 => 'This proposal or request has changed. Review the refreshed list.',
            _ => 'Could not confirm acceptance. Check the refreshed proposals and wallet before retrying.',
          },
        };
      });
      // An ambiguous response may have committed on the server. Reload
      // the list before enabling another acceptance, rather than guessing.
      refresh = error.code != 'insufficient_funds' && error.statusCode != 403;
    } finally {
      if (mounted) {
        setState(() => _awarding = false);
        if (_scroll.hasClients) _scroll.jumpTo(0);
      }
    }
    if (mounted && refresh) await _load(1);
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final title = !widget.scholar
        ? 'Received proposals'
        : request == null ? 'My proposals' : 'Your proposal';
    return PopScope<void>(
      canPop: !_awarding,
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          actions: [
            IconButton(
              key: const Key('proposal-refresh'),
              tooltip: 'Refresh proposals',
              onPressed: _busy || _awarding ? null : () => _load(1),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: _busy && _page == 0
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () => _load(1),
                  child: ListView(
                    key: const Key('proposal-list'),
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    children: [
                      if (request != null) ...[
                        Text(request.title, style: const TextStyle(
                          color: quranInk, fontSize: 24, fontWeight: FontWeight.w800,
                        )),
                        const SizedBox(height: 6),
                        Text('Budget: ${request.budget} USD',
                          style: const TextStyle(color: quranMuted)),
                        const SizedBox(height: 20),
                      ],
                      if (_busy || _awarding) const LinearProgressIndicator(),
                      if (_awarding) ...[
                        const SizedBox(height: 8),
                        const Text('Confirming acceptance…', style: TextStyle(color: quranMuted)),
                      ],
                      if (_awardResult != null) ...[
                        _AwardSummary(result: _awardResult!),
                        const SizedBox(height: 16),
                      ],
                      if (_awardError != null) ...[
                        Text(_awardError!, key: const Key('proposal-award-error'),
                          style: TextStyle(color: Theme.of(context).colorScheme.error)),
                        const SizedBox(height: 12),
                      ],
                      if (_error != null) ...[
                        Text(_error!, key: const Key('proposal-list-error'),
                          style: TextStyle(color: Theme.of(context).colorScheme.error)),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _load(1),
                          child: const Text('Try again'),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_page > 0) ...[
                        Text('$_count ${_count == 1 ? 'proposal' : 'proposals'}',
                          style: const TextStyle(color: quranMuted)),
                        const SizedBox(height: 12),
                      ],
                      if (_page > 0 && _proposals.isEmpty && _error == null) ...[
                        _EmptyProposals(scholar: widget.scholar, request: request),
                        if (widget.scholar && request != null && widget.requiresVerification)
                          const Padding(
                            padding: EdgeInsets.only(top: 16),
                            child: Text(
                              'Scholar verification is required before submitting proposals.',
                              key: Key('proposal-verification-required'),
                              style: TextStyle(color: quranMuted, height: 1.5),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        if (_canSubmit) ...[
                          const SizedBox(height: 22),
                          FilledButton.icon(
                            key: const Key('proposal-create'),
                            onPressed: _submit,
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Write a proposal'),
                          ),
                        ],
                      ],
                      for (final proposal in _proposals) ...[
                        _ProposalCard(
                          proposal: proposal,
                          scholar: widget.scholar,
                          showAccept: _canAccept(proposal),
                          onAccept: _busy || _awarding || _error != null
                              ? null : () => _accept(proposal),
                          onSchedule: _hasCompletion(proposal) && widget.onSchedule != null &&
                              !_busy && !_awarding && _error == null
                              ? () => widget.onSchedule!(proposal.jobId) : null,
                          showCompletion: _hasCompletion(proposal),
                          onCompletion: _busy || _awarding || _error != null
                              ? null : () => _openCompletion(proposal),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_hasNext)
                        OutlinedButton(
                          key: const Key('proposal-next-page'),
                          onPressed: _busy || _awarding ? null : () => _load(_page + 1),
                          child: const Text('Load more proposals'),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _AwardSummary extends StatelessWidget {
  const _AwardSummary({required this.result});
  final ProposalAwardResult result;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('proposal-award-success'),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: quranTint,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Proposal accepted', style: TextStyle(
          color: quranInk, fontSize: 19, fontWeight: FontWeight.w800,
        )),
        const SizedBox(height: 8),
        Text(result.proposal.scholarName, style: const TextStyle(color: quranInk)),
        const SizedBox(height: 12),
        Text('USD ${result.lockedAmount} reserved in escrow',
          style: const TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text('Available balance after acceptance: USD ${result.wallet.availableBalance}',
          style: const TextStyle(color: quranInk)),
        const SizedBox(height: 4),
        Text('Total in escrow after acceptance: USD ${result.wallet.heldBalance}',
          style: const TextStyle(color: quranMuted)),
        const SizedBox(height: 8),
        Text(
          result.escrowState == 'frozen'
              ? 'The reservation is frozen and has not been released.'
              : 'Test funds are held, not paid to the scholar yet.',
          style: const TextStyle(color: quranMuted),
        ),
      ],
    ),
  );
}

class _EmptyProposals extends StatelessWidget {
  const _EmptyProposals({required this.scholar, required this.request});

  final bool scholar;
  final LearningRequest? request;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Column(
      children: [
        const Icon(Icons.assignment_outlined, color: quranBlue, size: 48),
        const SizedBox(height: 12),
        Text(
          !scholar ? 'No proposals received yet'
              : request == null ? 'No proposals submitted yet' : 'No application submitted',
          textAlign: TextAlign.center,
          style: const TextStyle(color: quranInk, fontSize: 19, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          !scholar ? 'Applications from scholars will appear here.'
              : request == null ? 'Browse active jobs to find teaching opportunities.'
              : request!.status == 'Open'
                  ? 'Introduce yourself and explain how you can help with this request.'
                  : 'This request is no longer open for applications.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: quranMuted, height: 1.4),
        ),
      ],
    ),
  );
}

class _ProposalCard extends StatelessWidget {
  const _ProposalCard({
    required this.proposal,
    required this.scholar,
    required this.showAccept,
    required this.onAccept,
    required this.showCompletion,
    required this.onCompletion,
    this.onSchedule,
  });

  final Proposal proposal;
  final bool scholar;
  final bool showAccept;
  final VoidCallback? onAccept;
  final bool showCompletion;
  final VoidCallback? onCompletion;
  final VoidCallback? onSchedule;

  @override
  Widget build(BuildContext context) {
    final color = switch (proposal.status) {
      'Awarded' => const Color(0xFF176B55),
      'Pending' => const Color(0xFF875900),
      _ => quranMuted,
    };
    return Container(
      key: ValueKey('proposal-${proposal.id}'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFDCE6E9)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  scholar ? proposal.jobTitle : proposal.scholarName,
                  style: const TextStyle(
                    color: quranInk, fontSize: 18, fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(proposal.status, style: TextStyle(
                  color: color, fontSize: 12, fontWeight: FontWeight.w600,
                )),
              ),
            ],
          ),
          if (scholar) ...[
            const SizedBox(height: 6),
            Text('Request: ${proposal.jobStatus}', style: const TextStyle(color: quranMuted)),
          ],
          const SizedBox(height: 12),
          Text('${proposal.hourlyRate} USD / hour',
            style: const TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('Availability: ${proposal.availability}',
            style: const TextStyle(color: quranMuted)),
          const SizedBox(height: 14),
          Text(proposal.proposalText,
            style: const TextStyle(color: quranInk, height: 1.45)),
          if (showCompletion) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: ValueKey('proposal-completion-${proposal.id}'),
                onPressed: onCompletion,
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('View lesson status'),
              ),
            ),
          ],
          if (onSchedule != null) ...[
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: OutlinedButton.icon(
              key: ValueKey('proposal-schedule-${proposal.id}'), onPressed: onSchedule,
              icon: const Icon(Icons.event_available), label: const Text('Lesson schedule'))),
          ],
          if (showAccept) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: ValueKey('proposal-accept-${proposal.id}'),
                onPressed: onAccept,
                child: const Text('Accept proposal'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class ProposalFormScreen extends StatefulWidget {
  const ProposalFormScreen({
    super.key,
    required this.api,
    required this.token,
    required this.request,
    required this.onUnauthorized,
  });

  final LearningApi api;
  final String token;
  final LearningRequest request;
  final VoidCallback onUnauthorized;

  @override
  State<ProposalFormScreen> createState() => _ProposalFormScreenState();
}

class _ProposalFormScreenState extends State<ProposalFormScreen> {
  final _key = GlobalKey<FormState>();
  final _rate = TextEditingController();
  final _message = TextEditingController();
  final _availability = TextEditingController();
  bool _busy = false;
  bool _noLongerAvailable = false;
  String? _error;

  @override
  void dispose() {
    _rate.dispose();
    _message.dispose();
    _availability.dispose();
    super.dispose();
  }

  String? _validateRate(String? value) {
    final amount = value?.trim() ?? '';
    if (!RegExp(r'^[0-9]{1,7}(\.[0-9]{1,2})?$').hasMatch(amount) ||
        (double.tryParse(amount) ?? 0) <= 0) {
      return 'Enter a positive USD amount with up to two decimal places';
    }
    return null;
  }

  Future<void> _send() async {
    if (_busy || _noLongerAvailable || !_key.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.createProposal(
        widget.token,
        widget.request.id,
        ProposalDraft(
          hourlyRate: _rate.text.trim(),
          proposalText: _message.text.trim(),
          availability: _availability.text.trim(),
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() {
          _noLongerAvailable = error.statusCode == 409 || error.statusCode == 404;
          _error = switch (error.statusCode) {
            409 => 'You have already submitted a proposal. Go back to view it.',
            403 => 'Your account does not have permission to submit. Check your verification status.',
            404 => 'This request is no longer available for proposals.',
            _ => error.message,
          };
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Write a proposal')),
    body: SafeArea(
      child: Form(
        key: _key,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(widget.request.title, style: const TextStyle(
              color: quranInk, fontSize: 24, fontWeight: FontWeight.w800,
            )),
            const SizedBox(height: 8),
            Text('Student budget: ${widget.request.budget} USD',
              style: const TextStyle(color: quranMuted)),
            const SizedBox(height: 24),
            TextFormField(
              key: const Key('proposal-rate'),
              controller: _rate,
              enabled: !_busy,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Hourly rate (USD)', hintText: '12.50'),
              validator: _validateRate,
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('proposal-message'),
              controller: _message,
              enabled: !_busy,
              maxLength: 4000,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Your proposal',
                alignLabelWithHint: true,
                hintText: 'Describe your teaching experience and approach.',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter your proposal' : null,
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const Key('proposal-availability'),
              controller: _availability,
              enabled: !_busy,
              maxLength: 100,
              decoration: const InputDecoration(
                labelText: 'Availability (optional)',
                hintText: 'Weekday evenings',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, key: const Key('proposal-form-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('proposal-submit'),
              onPressed: _busy || _noLongerAvailable ? null : _send,
              child: _busy
                  ? const SizedBox(width: 22, height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Submit proposal'),
            ),
          ],
        ),
      ),
    ),
  );
}
