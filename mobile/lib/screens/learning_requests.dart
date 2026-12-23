import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../learning/learning_api.dart';
import '../theme.dart';
import 'request_form.dart';
import 'proposals.dart';
import 'lesson_completion.dart';

class LearningRequestsScreen extends StatefulWidget {
  const LearningRequestsScreen({
    super.key,
    required this.api,
    required this.token,
    required this.scholar,
    required this.requiresVerification,
    required this.onUnauthorized,
    this.onReview,
    this.onSchedule,
    this.onRecommendScholars,
  });

  final LearningApi api;
  final String token;
  final bool scholar;
  final bool requiresVerification;
  final VoidCallback onUnauthorized;
  final Future<void> Function(int)? onReview;
  final Future<void> Function(int)? onSchedule;
  final Future<void> Function(int)? onRecommendScholars;

  @override
  State<LearningRequestsScreen> createState() => _LearningRequestsScreenState();
}

class _LearningRequestsScreenState extends State<LearningRequestsScreen> {
  List<LearningRequest> _requests = [];
  int _page = 0;
  int _count = 0;
  bool _hasNext = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int page) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.listRequests(widget.token, page: page);
      if (!mounted) return;
      setState(() {
        // De-duplicate IDs if new requests arrive between pages.
        final items = <int, LearningRequest>{
          if (page > 1) for (final request in _requests) request.id: request,
          for (final request in result.requests) request.id: request,
        };
        _requests = items.values.toList();
        _page = page;
        _count = result.count;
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

  Future<void> _create() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => RequestFormScreen(
        api: widget.api,
        token: widget.token,
        onUnauthorized: widget.onUnauthorized,
      )),
    );
    if (mounted && created == true) await _load(1);
  }

  Future<void> _detail(LearningRequest request) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => LearningRequestDetailScreen(
        api: widget.api,
        token: widget.token,
        requestId: request.id,
        scholar: widget.scholar,
        requiresVerification: widget.requiresVerification,
        onUnauthorized: widget.onUnauthorized,
        onReview: widget.onReview,
        onSchedule: widget.onSchedule,
        onRecommendScholars: widget.onRecommendScholars,
      )),
    );
    if (mounted) await _load(1);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            children: [
              Expanded(child: Text(
                widget.scholar ? 'Browse open learning requests' : 'Manage your learning requests',
                style: const TextStyle(color: quranMuted, fontSize: 15),
              )),
              IconButton(
                key: const Key('learning-refresh'),
                tooltip: 'Refresh requests',
                onPressed: _busy ? null : () => _load(1),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        if (!widget.scholar)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('learning-create'),
                onPressed: _busy ? null : _create,
                icon: const Icon(Icons.add),
                label: const Text('Post a learning request'),
              ),
            ),
          ),
        if (_busy && _requests.isNotEmpty) const LinearProgressIndicator(),
        Expanded(
          child: _busy && _requests.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () => _load(1),
                  child: ListView(
                    key: const Key('learning-list'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    children: [
                      if (_error != null) ...[
                        Text(_error!, key: const Key('learning-error'),
                            style: TextStyle(color: Theme.of(context).colorScheme.error)),
                        const SizedBox(height: 10),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _load(1),
                          child: const Text('Try again'),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (_page > 0) ...[
                        Text(
                          '$_count ${_count == 1 ? 'request' : 'requests'}',
                          style: const TextStyle(color: quranMuted, fontSize: 13),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_page > 0 && _requests.isEmpty && _error == null)
                        _EmptyRequests(scholar: widget.scholar),
                      for (final request in _requests) ...[
                        _RequestCard(
                          request: request,
                          onTap: () => _detail(request),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_hasNext)
                        OutlinedButton(
                          key: const Key('learning-next-page'),
                          onPressed: _busy ? null : () => _load(_page + 1),
                          child: const Text('Load more requests'),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _EmptyRequests extends StatelessWidget {
  const _EmptyRequests({required this.scholar});
  final bool scholar;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 36),
    child: Column(
      children: [
        const Icon(Icons.assignment_outlined, size: 48, color: quranBlue),
        const SizedBox(height: 16),
        Text(
          scholar ? 'No open jobs' : 'No learning requests yet',
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: quranInk),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          scholar
              ? 'New requests from students will appear here.'
              : 'Post your first request to find a Quran teacher.',
          style: const TextStyle(color: quranMuted, height: 1.4),
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.request, required this.onTap});

  final LearningRequest request;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFDCE6E9)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('learning-request-${request.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(
                    request.course,
                    style: const TextStyle(color: quranBlue, fontWeight: FontWeight.w700),
                  )),
                  _StatusLabel(status: request.status),
                ],
              ),
              const SizedBox(height: 10),
              Text(request.title, style: const TextStyle(
                color: quranInk, fontSize: 19, fontWeight: FontWeight.w700,
              )),
              const SizedBox(height: 8),
              Text(request.description, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: quranMuted, height: 1.4)),
              const SizedBox(height: 12),
              Text('${request.budget} USD', style: const TextStyle(
                color: quranInk, fontWeight: FontWeight.w700,
              )),
              const SizedBox(height: 6),
              Text(request.schedule, style: const TextStyle(color: quranMuted)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: Text(
                    '${request.proposalCount} ${request.proposalCount == 1 ? 'proposal' : 'proposals'}',
                    style: const TextStyle(color: quranMuted),
                  )),
                  const Icon(Icons.chevron_right, color: quranBlue),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final Color color;
    final Color background;
    if (status == 'Open') {
      color = const Color(0xFF176B55);
      background = const Color(0xFFE8F6EE);
    } else if (status == 'Awarded') {
      color = quranBlue;
      background = quranTint;
    } else {
      color = quranMuted;
      background = const Color(0xFFF0F3F5);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(20)),
      child: Text(status, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

class LearningRequestDetailScreen extends StatefulWidget {
  const LearningRequestDetailScreen({
    super.key,
    required this.api,
    required this.token,
    required this.requestId,
    required this.scholar,
    required this.requiresVerification,
    required this.onUnauthorized,
    this.onReview,
    this.onSchedule,
    this.onRecommendScholars,
  });

  final LearningApi api;
  final String token;
  final int requestId;
  final bool scholar;
  final bool requiresVerification;
  final VoidCallback onUnauthorized;
  final Future<void> Function(int)? onReview;
  final Future<void> Function(int)? onSchedule;
  final Future<void> Function(int)? onRecommendScholars;

  @override
  State<LearningRequestDetailScreen> createState() => _LearningRequestDetailScreenState();
}

class _LearningRequestDetailScreenState extends State<LearningRequestDetailScreen> {
  LearningRequest? _request;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final request = await widget.api.getRequest(widget.token, widget.requestId);
      if (mounted) setState(() => _request = request);
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = error.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final request = _request;
    return Scaffold(
      appBar: AppBar(title: Text(widget.scholar ? 'Job details' : 'Request details')),
      body: SafeArea(
        child: _error != null
            ? ListView(padding: const EdgeInsets.all(20), children: [
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: _load, child: const Text('Try again')),
              ])
            : request == null
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      Align(alignment: Alignment.centerLeft, child: _StatusLabel(status: request.status)),
                      const SizedBox(height: 14),
                      Text(request.title, style: const TextStyle(
                        fontSize: 26, fontWeight: FontWeight.w800, color: quranInk,
                      )),
                      const SizedBox(height: 8),
                      Text(request.course, style: const TextStyle(color: quranBlue, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 24),
                      _detail('Description', request.description),
                      _detail('Budget (USD)', request.budget),
                      _detail('Schedule', request.schedule),
                      _detail('Duration', request.duration),
                      _detail('Preferred scholar', request.preferredGender),
                      _detail('Proposals received', '${request.proposalCount}'),
                      const SizedBox(height: 12),
                      if (!widget.scholar && const {'Awarded', 'Closed'}.contains(request.status)) ...[
                        FilledButton.icon(
                          key: const Key('request-completion'),
                          onPressed: () => _openCompletion(request.id),
                          icon: const Icon(Icons.check_circle_outline),
                          label: Text(request.status == 'Closed' ? 'View lesson completion' : 'Lesson completion'),
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (!widget.scholar && const {'Awarded', 'Closed'}.contains(request.status) &&
                          widget.onSchedule != null) ...[
                        OutlinedButton.icon(key: const Key('request-schedule'),
                          onPressed: () => widget.onSchedule!(request.id),
                          icon: const Icon(Icons.event_available),
                          label: const Text('Lesson schedule')),
                        const SizedBox(height: 10),
                      ],
                      FilledButton.icon(
                        key: const Key('request-proposals'),
                        onPressed: () => _openProposals(request),
                        icon: const Icon(Icons.assignment_outlined),
                        label: Text(widget.scholar ? 'View or submit proposal' : 'Review proposals'),
                      ),
                      if (!widget.scholar && request.status == 'Open' && widget.onRecommendScholars != null) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          key: const Key('request-recommended-scholars'),
                          onPressed: () => widget.onRecommendScholars!(request.id),
                          icon: const Icon(Icons.school_outlined),
                          label: const Text('Find matching scholars'),
                        ),
                      ],
                    ],
                  ),
      ),
    );
  }

  Future<void> _openCompletion(int requestId) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => LessonCompletionScreen(
      api: widget.api, token: widget.token, requestId: requestId,
      scholar: widget.scholar, onUnauthorized: widget.onUnauthorized,
      onReview: widget.onReview,
    )));
    if (mounted) await _load();
  }

  Future<void> _openProposals(LearningRequest request) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => ProposalsScreen(
        api: widget.api,
        token: widget.token,
        scholar: widget.scholar,
        request: request,
        requiresVerification: widget.requiresVerification,
        onUnauthorized: widget.onUnauthorized,
        onReview: widget.onReview,
        onSchedule: widget.onSchedule,
      )),
    );
    if (mounted) await _load();
  }

  Widget _detail(String label, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: quranMuted, fontSize: 13)),
        const SizedBox(height: 4),
        Text(text, style: const TextStyle(color: quranInk, fontSize: 16, height: 1.4)),
      ],
    ),
  );
}
