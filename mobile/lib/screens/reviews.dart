import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../reviews/review_api.dart';
import '../theme.dart';

class LessonReviewScreen extends StatefulWidget {
  const LessonReviewScreen({
    super.key, required this.api, required this.token, required this.requestId,
    required this.scholar, required this.onUnauthorized,
  });

  final ReviewApi api;
  final String token;
  final int requestId;
  final bool scholar;
  final VoidCallback onUnauthorized;

  @override
  State<LessonReviewScreen> createState() => _LessonReviewScreenState();
}

class _LessonReviewScreenState extends State<LessonReviewScreen> {
  final _comment = TextEditingController();
  LessonReviewStatus? _status;
  int _rating = 0;
  bool _loading = false, _saving = false, _fresh = false, _confirming = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  bool get _canEdit => !widget.scholar && _fresh && _status?.canReview == true &&
      !_loading && !_saving && !_confirming;
  bool get _canSubmit => _canEdit && _rating > 0 && _comment.text.trim().runes.length <= 1000;

  Future<void> _load({String? writeError}) async {
    if (_loading || _saving || _confirming) return;
    setState(() {
      _loading = true;
      _fresh = false;
      _error = null;
    });
    try {
      final status = await widget.api.getReview(widget.token, widget.requestId);
      if (!mounted) return;
      setState(() {
        _status = status;
        _fresh = true;
        if (status.review == null) _error = writeError;
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = writeError == null ? error.message
            : 'Review submission could not be confirmed. Refresh before trying again.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final rating = _rating;
    final comment = _comment.text.trim();
    setState(() => _confirming = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Submit your review?'),
        content: SingleChildScrollView(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$rating out of 5 stars'),
            if (comment.isNotEmpty) ...[const SizedBox(height: 12), Text(comment)],
            const SizedBox(height: 12),
            const Text('You can submit one review per completed lesson. It cannot be edited after submission.'),
          ],
        )),
        actions: [
          TextButton(key: const Key('review-cancel'),
            onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(key: const Key('review-confirm'),
            onPressed: () => Navigator.pop(context, true), child: const Text('Submit')),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (confirmed != true || !_canSubmit) return;
    setState(() {
      _saving = true;
      _fresh = false;
      _error = null;
    });
    String? writeError;
    try {
      final result = await widget.api.submitReview(widget.token, widget.requestId, rating, comment);
      if (!mounted) return;
      if (result.requestId != widget.requestId || result.review?.rating != rating ||
          result.review?.comment != comment || result.canReview) {
        throw const AuthException('The review response needs verification.');
      }
      if (mounted) {
        setState(() {
          _status = result;
          _fresh = true;
        });
      }
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        writeError = error.message;
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    // Never blindly retry an uncertain write. The server's stored review
    // determines whether another submission is allowed.
    if (mounted && writeError != null) await _load(writeError: writeError);
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final review = status?.review;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.scholar ? 'Lesson review' : 'Rate your scholar'),
          actions: [IconButton(
            key: const Key('review-refresh'), tooltip: 'Refresh review',
            onPressed: _loading || _saving || _confirming ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          )],
        ),
        body: SafeArea(
          child: _loading && status == null ? const Center(child: CircularProgressIndicator())
          : ListView(
            key: const Key('lesson-review-list'),
            padding: const EdgeInsets.all(20),
            children: [
              if (_loading || _saving) const LinearProgressIndicator(),
              if (_error != null) ...[
                Text(_error!, key: const Key('review-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
                const SizedBox(height: 12),
                if (!_fresh) OutlinedButton(onPressed: _loading ? null : () => _load(),
                  child: const Text('Try again')),
                const SizedBox(height: 16),
              ],
              if (status != null) ...[
                Text(status.requestTitle, style: const TextStyle(
                  fontSize: 24, fontWeight: FontWeight.w800, color: quranInk)),
                const SizedBox(height: 8),
                Text('Scholar: ${status.scholarName}', style: const TextStyle(color: quranMuted)),
                const SizedBox(height: 20),
                if (review != null) ...[
                  Text(widget.scholar ? 'Student review' : 'Review submitted',
                    key: const Key('review-submitted'),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: quranInk)),
                  const SizedBox(height: 12),
                  _ReviewCard(review: review),
                ] else if (widget.scholar || !status.canReview) ...[
                  Text(status.blockerMessage ?? 'Only the student can review this lesson.',
                    key: const Key('review-blocker'),
                    style: const TextStyle(color: quranMuted, height: 1.5)),
                ] else ...[
                  const Text('How was your learning experience?', style: TextStyle(
                    fontSize: 19, fontWeight: FontWeight.w700, color: quranInk)),
                  const SizedBox(height: 8),
                  Wrap(
                    children: [
                      for (var star = 1; star <= 5; star++)
                        IconButton(
                          key: Key('review-star-$star'),
                          tooltip: '$star ${star == 1 ? 'star' : 'stars'}',
                          onPressed: _canEdit ? () => setState(() => _rating = star) : null,
                          icon: Icon(star <= _rating ? Icons.star : Icons.star_border,
                            color: star <= _rating ? const Color(0xFFB87800) : quranMuted, size: 30),
                        ),
                    ],
                  ),
                  Text(_rating == 0 ? 'Select a rating' : '$_rating out of 5 stars',
                    style: const TextStyle(color: quranMuted)),
                  const SizedBox(height: 20),
                  TextField(
                    key: const Key('review-comment'), controller: _comment,
                    enabled: _canEdit, minLines: 4, maxLines: 6, maxLength: 1000,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: 'Written review (optional)',
                      alignLabelWithHint: true, hintText: 'Tell us about your lesson'),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('review-submit'),
                    onPressed: _canSubmit ? _submit : null,
                    child: Text(_saving ? 'Submitting…' : 'Submit review'),
                  ),
                ],
                const SizedBox(height: 24),
                _RatingSummary(summary: status.ratingSummary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ReceivedReviewsScreen extends StatefulWidget {
  const ReceivedReviewsScreen({
    super.key, required this.api, required this.token, required this.onUnauthorized,
  });

  final ReviewApi api;
  final String token;
  final VoidCallback onUnauthorized;

  @override
  State<ReceivedReviewsScreen> createState() => _ReceivedReviewsScreenState();
}

class _ReceivedReviewsScreenState extends State<ReceivedReviewsScreen> {
  List<LessonReview> _reviews = [];
  ScholarRatingSummary? _summary;
  int _page = 0;
  bool _loading = false, _hasNext = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int page) async {
    if (_loading) return;
    setState(() { _loading = true; _error = null; });
    try {
      final result = await widget.api.listReceived(widget.token, page: page);
      if (!mounted) return;
      setState(() {
        _reviews = <int, LessonReview>{
          if (page > 1) for (final review in _reviews) review.id: review,
          for (final review in result.reviews) review.id: review,
        }.values.toList();
        _summary = result.ratingSummary;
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
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ratings and reviews'), actions: [
      IconButton(key: const Key('received-reviews-refresh'), tooltip: 'Refresh reviews',
        onPressed: _loading ? null : () => _load(1), icon: const Icon(Icons.refresh)),
    ]),
    body: SafeArea(
      child: _loading && _summary == null ? const Center(child: CircularProgressIndicator())
      : RefreshIndicator(
        onRefresh: () => _load(1),
        child: ListView(
          key: const Key('received-reviews-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(20),
          children: [
            if (_summary != null) _RatingSummary(summary: _summary!),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              OutlinedButton(onPressed: _loading ? null : () => _load(1), child: const Text('Refresh and try again')),
            ],
            if (_summary != null && _reviews.isEmpty) ...[
              const SizedBox(height: 24),
              const Text('Student reviews will appear here after completed lessons.',
                style: TextStyle(color: quranMuted)),
            ],
            for (final review in _reviews) ...[
              const SizedBox(height: 14),
              _ReviewCard(key: ValueKey('received-review-${review.id}'), review: review),
            ],
            if (_hasNext) ...[
              const SizedBox(height: 16),
              OutlinedButton(key: const Key('received-reviews-next'),
                onPressed: _loading || _error != null ? null : () => _load(_page + 1),
                child: const Text('Load more')),
            ],
          ],
        ),
      ),
    ),
  );
}

class _RatingSummary extends StatelessWidget {
  const _RatingSummary({required this.summary});
  final ScholarRatingSummary summary;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(color: quranTint, borderRadius: BorderRadius.circular(18)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Scholar rating', style: TextStyle(color: quranInk, fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Text(summary.averageRating == null ? 'No reviews yet' : '${summary.averageRating} / 5',
        key: const Key('review-average'),
        style: const TextStyle(color: quranBlue, fontSize: 26, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text('${summary.reviewCount} ${summary.reviewCount == 1 ? 'review' : 'reviews'}',
        key: const Key('review-count'), style: const TextStyle(color: quranMuted)),
    ]),
  );
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({super.key, required this.review});
  final LessonReview review;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      border: Border.all(color: const Color(0xFFDCE6E9)),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(review.reviewerName, style: const TextStyle(
        color: quranInk, fontSize: 17, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text(review.requestTitle, style: const TextStyle(color: quranMuted)),
      const SizedBox(height: 8),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (var i = 1; i <= 5; i++)
          Icon(i <= review.rating ? Icons.star : Icons.star_border,
            color: const Color(0xFFB87800), size: 20),
        const SizedBox(width: 8),
        Text('${review.rating}/5', style: const TextStyle(color: quranInk)),
      ]),
      if (review.comment.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(review.comment, style: const TextStyle(color: quranInk, height: 1.45)),
      ],
      const SizedBox(height: 10),
      Text(MaterialLocalizations.of(context).formatShortDate(review.createdAt.toLocal()),
        style: const TextStyle(color: quranMuted, fontSize: 12)),
    ]),
  );
}
