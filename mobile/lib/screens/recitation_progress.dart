import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/json_api_client.dart';
import '../recitation/recitation_progress_api.dart';
import '../theme.dart';

class RecitationProgressScreen extends StatefulWidget {
  const RecitationProgressScreen({
    super.key,
    required this.api,
    required this.token,
    required this.onUnauthorized,
    required this.onPractice,
    this.initialTimezone = 'UTC',
    this.onTimezoneChanged,
  });

  final RecitationProgressApi api;
  final String token;
  final VoidCallback onUnauthorized;
  final Future<void> Function(RecitationAttempt) onPractice;
  final String initialTimezone;
  final ValueChanged<String>? onTimezoneChanged;

  @override
  State<RecitationProgressScreen> createState() => _RecitationProgressScreenState();
}

class _RecitationProgressScreenState extends State<RecitationProgressScreen> {
  static const _pageSize = 20;
  late String _timezone;
  RecitationProgressSummary? _summary;
  List<RecitationAttempt> _attempts = [];
  int _count = 0, _nextOffset = 0;
  bool _hasMore = false, _loading = false, _loadingMore = false;
  bool _deleting = false, _expired = false;
  String? _error;

  bool get _locked => _loading || _loadingMore || _deleting || _expired;

  @override
  void initState() {
    super.initState();
    _timezone = widget.initialTimezone;
    unawaited(_reload());
  }

  void _handleError(Object error) {
    if (!mounted) return;
    if (error is AuthException && error.statusCode == 401) {
      setState(() {
        _expired = true;
        _summary = null;
        _attempts = [];
        _count = 0;
        _nextOffset = 0;
        _hasMore = false;
        _error = null;
      });
      widget.onUnauthorized();
      return;
    }
    setState(() => _error = error is AuthException
        ? error.message : 'Could not update practice progress. Please try again.');
  }

  Future<void> _reload({String? timezone}) async {
    if (_locked) return;
    final requestedZone = timezone ?? _timezone;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final responses = await Future.wait<Object>([
        widget.api.getProgress(widget.token, timezone: requestedZone),
        widget.api.listHistory(widget.token, limit: _pageSize),
      ]);
      if (!mounted) return;
      final summary = responses[0] as RecitationProgressSummary;
      final page = responses[1] as RecitationHistoryPage;
      setState(() {
        _summary = summary;
        _timezone = summary.timezone;
        _attempts = page.attempts;
        _count = page.count;
        _nextOffset = page.nextOffset;
        _hasMore = page.hasMore;
      });
      widget.onTimezoneChanged?.call(summary.timezone);
    } catch (error) {
      _handleError(error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_locked || !_hasMore) return;
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      final page = await widget.api.listHistory(
        widget.token, limit: _pageSize, offset: _nextOffset,
      );
      if (!mounted) return;
      final seen = _attempts.map((attempt) => attempt.id).toSet();
      setState(() {
        _attempts = [..._attempts, ...page.attempts.where((attempt) => seen.add(attempt.id))];
        _count = page.count;
        _nextOffset = page.nextOffset;
        _hasMore = page.hasMore;
      });
    } catch (error) {
      _handleError(error);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _changeTimezone() async {
    if (_locked) return;
    var selected = _timezone;
    final value = await showDialog<String>(context: context, builder: (dialogContext) =>
      AlertDialog(
        title: const Text('Practice time zone'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Weekly progress and streaks use this time zone. Enter an IANA name, such as Asia/Karachi.'),
          const SizedBox(height: 14),
          TextFormField(
            key: const Key('progress-timezone-input'),
            initialValue: selected,
            decoration: const InputDecoration(labelText: 'Time zone', hintText: 'Asia/Karachi'),
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (value) => selected = value,
          ),
          Wrap(spacing: 8, children: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, 'UTC'),
              child: const Text('Use UTC')),
            TextButton(onPressed: () => Navigator.pop(dialogContext, 'Asia/Karachi'),
              child: const Text('Use Pakistan time')),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(
            key: const Key('progress-timezone-apply'),
            onPressed: () => Navigator.pop(dialogContext, selected.trim()),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (!mounted || value == null || value == _timezone) return;
    if (value.isEmpty || value.length > 100) {
      setState(() => _error = 'Enter a valid time zone, for example Asia/Karachi.');
      return;
    }
    await _reload(timezone: value);
  }

  Future<void> _delete(RecitationAttempt attempt) async {
    if (_locked) return;
    final confirmed = await showDialog<bool>(context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete practice attempt?'),
        content: Text('Remove ${attempt.displayLabel} from your saved history? '
          'Your progress totals and streaks will be recalculated.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel')),
          FilledButton(key: const Key('progress-delete-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete')),
        ],
      ),
    );
    if (!mounted || confirmed != true || _locked) return;
    setState(() { _deleting = true; _error = null; });
    var deleted = false;
    try {
      await widget.api.deleteHistory(widget.token, attempt.id);
      if (!mounted) return;
      deleted = true;
      // Do not keep statistics or a page that includes a deleted record if
      // the follow-up refresh fails.
      setState(() {
        _summary = null;
        _attempts = [];
        _count = 0;
        _nextOffset = 0;
        _hasMore = false;
      });
    } catch (error) {
      _handleError(error);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
    if (mounted && deleted) await _reload();
  }

  Future<void> _practice(RecitationAttempt attempt) async {
    if (_locked) return;
    await widget.onPractice(attempt);
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    return Scaffold(
      appBar: AppBar(title: const Text('My Quran Progress'), actions: [
        IconButton(key: const Key('progress-refresh'), tooltip: 'Refresh progress',
          onPressed: _locked ? null : () => _reload(), icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(child: RefreshIndicator(
        onRefresh: () => _reload(),
        child: ListView(
          key: const Key('progress-scroll'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            const Text('Your practice', style: TextStyle(
              color: quranInk, fontSize: 25, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            const Text('Track your saved Quran recitations and review recognized wording.',
              style: TextStyle(color: quranMuted, height: 1.45)),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              key: const Key('progress-timezone'), onPressed: _locked ? null : _changeTimezone,
              icon: const Icon(Icons.schedule_outlined),
              label: Text('Time zone: $_timezone'),
            )),
            if (_loading || _deleting || _loadingMore)
              const LinearProgressIndicator(key: Key('progress-loading')),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, key: const Key('progress-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
              OutlinedButton.icon(key: const Key('progress-retry'),
                onPressed: _locked ? null : () => _reload(),
                icon: const Icon(Icons.refresh), label: const Text('Try again')),
            ],
            if (summary != null) ...[
              const SizedBox(height: 10),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _Metric(label: 'Ayahs practiced', value: '${summary.distinctAyahs}',
                  icon: Icons.menu_book_outlined)),
                const SizedBox(width: 10),
                Expanded(child: _Metric(label: 'Saved attempts', value: '${summary.totalAttempts}',
                  icon: Icons.history)),
              ]),
              const SizedBox(height: 10),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _Metric(label: 'Average word match',
                  value: _formatScore(summary.averageWordMatch), icon: Icons.analytics_outlined)),
                const SizedBox(width: 10),
                Expanded(child: _Metric(label: 'Best word match',
                  value: _formatScore(summary.bestWordMatch?.toDouble()),
                  icon: Icons.star_outline)),
              ]),
              const SizedBox(height: 10),
              _ProgressPanel(tinted: true, children: [
                Row(children: [
                  const Icon(Icons.local_fire_department_outlined, color: quranBlue, size: 32),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${summary.currentStreakDays} day${summary.currentStreakDays == 1 ? '' : 's'}',
                      style: const TextStyle(color: quranInk, fontSize: 24, fontWeight: FontWeight.w800)),
                    const Text('Current practice streak', style: TextStyle(color: quranMuted)),
                  ])),
                  const SizedBox(width: 8),
                  Flexible(child: Text('Longest: ${summary.longestStreakDays} days',
                    textAlign: TextAlign.end, style: const TextStyle(color: quranMuted))),
                ]),
              ]),
              const SizedBox(height: 22),
              _ProgressPanel(children: [
                const Text('Weekly progress', style: TextStyle(
                  color: quranInk, fontSize: 19, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text('Average word match by practice day',
                  style: TextStyle(color: quranMuted)),
                const SizedBox(height: 16),
                _WeeklyChart(days: summary.weekly),
                const SizedBox(height: 8),
                const Text('— means no saved practice that day.',
                  style: TextStyle(color: quranMuted, fontSize: 12)),
              ]),
              const SizedBox(height: 22),
              _ProgressPanel(children: [
                const Text('Words to review', style: TextStyle(
                  color: quranInk, fontSize: 19, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text('Expected words missing or different in the last 30 days.',
                  style: TextStyle(color: quranMuted, height: 1.4)),
                if (summary.reviewWords.isEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('No saved review words yet.', style: TextStyle(color: quranMuted)),
                ] else for (final word in summary.reviewWords) ...[
                  const Divider(height: 22),
                  Row(children: [
                    Expanded(child: Text(word.word, textDirection: TextDirection.rtl,
                      textAlign: TextAlign.start,
                      style: const TextStyle(color: quranInk, fontSize: 23))),
                    const SizedBox(width: 12),
                    Flexible(child: Text('Missing: ${word.missingCount}\nDifferent: ${word.differentCount}',
                      style: const TextStyle(color: quranMuted, height: 1.4))),
                  ]),
                ],
              ]),
              const SizedBox(height: 24),
              Row(children: [
                const Expanded(child: Text('Practice history', style: TextStyle(
                  color: quranInk, fontSize: 21, fontWeight: FontWeight.w800))),
                Text('$_count saved', style: const TextStyle(color: quranMuted)),
              ]),
              const SizedBox(height: 10),
              if (_attempts.isEmpty)
                const _ProgressPanel(children: [
                  Icon(Icons.history, size: 36, color: quranBlue),
                  SizedBox(height: 8),
                  Text('No saved attempts yet', style: TextStyle(fontWeight: FontWeight.w700)),
                  SizedBox(height: 6),
                  Text('Analyze a recitation and choose Save to practice history to begin tracking progress.',
                    style: TextStyle(color: quranMuted, height: 1.45)),
                ]),
              for (final attempt in _attempts) ...[
                _AttemptCard(attempt: attempt, locked: _locked,
                  onPractice: () => _practice(attempt), onDelete: () => _delete(attempt)),
                const SizedBox(height: 10),
              ],
              if (_hasMore)
                OutlinedButton(key: const Key('progress-load-more'),
                  onPressed: _locked ? null : _loadMore, child: const Text('Load more attempts')),
              const SizedBox(height: 12),
              const Text('Scores measure recognized wording, not Tajweed pronunciation, memorization or mastery. '
                'Only saved summaries are stored; recordings and transcripts are not retained in history.',
                style: TextStyle(color: quranMuted, fontSize: 13, height: 1.45)),
            ],
          ],
        ),
      )),
    );
  }
}

String _formatScore(double? value) {
  if (value == null) return '—';
  return value == value.roundToDouble()
      ? '${value.toStringAsFixed(0)}%' : '${value.toStringAsFixed(1)}%';
}

class _ProgressPanel extends StatelessWidget {
  const _ProgressPanel({required this.children, this.tinted = false});
  final List<Widget> children;
  final bool tinted;

  @override
  Widget build(BuildContext context) => Material(
    color: tinted ? quranTint : Colors.white,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: Theme.of(context).dividerColor),
      borderRadius: BorderRadius.circular(16),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.icon});
  final String label, value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => _ProgressPanel(children: [
    Icon(icon, color: quranBlue, size: 24),
    const SizedBox(height: 6),
    Text(value, textAlign: TextAlign.center,
      style: const TextStyle(color: quranBlue, fontSize: 25, fontWeight: FontWeight.w800)),
    Text(label, textAlign: TextAlign.center,
      style: const TextStyle(color: quranMuted, height: 1.3)),
  ]);
}

class _WeeklyChart extends StatelessWidget {
  const _WeeklyChart({required this.days});
  final List<RecitationProgressDay> days;
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      for (final day in days)
        Expanded(child: Semantics(
          label: '${day.date.year}-${day.date.month}-${day.date.day}, '
            '${day.attempts} saved attempts, '
            '${day.averageWordMatch == null ? 'no score' : _formatScore(day.averageWordMatch)}',
          child: ExcludeSemantics(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(children: [
              FittedBox(fit: BoxFit.scaleDown,
                child: Text(_formatScore(day.averageWordMatch),
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600))),
              const SizedBox(height: 5),
              SizedBox(height: 82, child: Align(alignment: Alignment.bottomCenter,
                child: Container(
                  width: 22,
                  height: day.averageWordMatch == null ? 0 :
                      2.0 + 80.0 * day.averageWordMatch! / 100,
                  decoration: BoxDecoration(color: quranBlue,
                    borderRadius: BorderRadius.circular(5)),
                ))),
              const Divider(height: 9),
              FittedBox(fit: BoxFit.scaleDown, child: Text(_weekdays[day.date.weekday - 1],
                style: const TextStyle(color: quranMuted, fontSize: 11))),
              Text('${day.date.day}', style: const TextStyle(color: quranMuted, fontSize: 11)),
            ]),
          )),
        )),
    ],
  );
}

class _AttemptCard extends StatelessWidget {
  const _AttemptCard({
    required this.attempt, required this.locked, required this.onPractice, required this.onDelete,
  });
  final RecitationAttempt attempt;
  final bool locked;
  final VoidCallback onPractice, onDelete;

  @override
  Widget build(BuildContext context) {
    final local = attempt.practicedAt.toLocal();
    final translations = MaterialLocalizations.of(context);
    final date = translations.formatShortDate(local);
    final time = translations.formatTimeOfDay(TimeOfDay.fromDateTime(local));
    return _ProgressPanel(children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(attempt.displayLabel, style: const TextStyle(
            fontWeight: FontWeight.w700, color: quranInk, fontSize: 16)),
          const SizedBox(height: 4),
          Text('$date · $time', style: const TextStyle(color: quranMuted, fontSize: 13)),
        ])),
        const SizedBox(width: 8),
        Text('${attempt.wordMatchPercent}%', style: const TextStyle(
          fontSize: 21, color: quranBlue, fontWeight: FontWeight.w800)),
      ]),
      const SizedBox(height: 8),
      Text('Matched: ${attempt.correctCount} · Missing: ${attempt.missingCount} · '
        'Different: ${attempt.differentCount} · Extra: ${attempt.extraCount}',
        style: const TextStyle(color: quranMuted, fontSize: 13, height: 1.4)),
      if (attempt.reviewWords.isNotEmpty)
        ExpansionTile(tilePadding: EdgeInsets.zero,
          title: const Text('Words to review'),
          children: [
            for (final word in attempt.reviewWords)
              ListTile(contentPadding: EdgeInsets.zero,
                title: Text(word.word, textDirection: TextDirection.rtl,
                  style: const TextStyle(fontSize: 21, color: quranInk)),
                trailing: Text('Missing: ${word.missingCount} · Different: ${word.differentCount}',
                  style: const TextStyle(color: quranMuted, fontSize: 12))),
          ]),
      Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, children: [
        TextButton.icon(key: Key('progress-practice-${attempt.id}'),
          onPressed: locked ? null : onPractice,
          icon: const Icon(Icons.mic_none), label: const Text('Practice again')),
        TextButton.icon(key: Key('progress-delete-${attempt.id}'),
          onPressed: locked ? null : onDelete,
          icon: const Icon(Icons.delete_outline), label: const Text('Delete')),
      ]),
    ]);
  }
}
