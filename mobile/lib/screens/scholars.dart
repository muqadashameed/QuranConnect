import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../reviews/review_api.dart';
import '../scholars/scholar_api.dart';
import '../theme.dart';

class ScholarDirectoryScreen extends StatefulWidget {
  const ScholarDirectoryScreen({
    super.key, required this.api, required this.token, required this.onUnauthorized,
    this.requestId, this.allowRequestNavigation = false,
  });

  final ScholarApi api;
  final String token;
  final VoidCallback onUnauthorized;
  final int? requestId;
  final bool allowRequestNavigation;

  @override
  State<ScholarDirectoryScreen> createState() => _ScholarDirectoryScreenState();
}

class _ScholarDirectoryScreenState extends State<ScholarDirectoryScreen> {
  final _searchController = TextEditingController();
  String _search = '';
  ScholarFilters _filters = const ScholarFilters();
  List<ScholarProfile> _scholars = [];
  MatchedLearningRequest? _match;
  int _page = 0, _count = 0, _failedPage = 1;
  bool _busy = false, _hasNext = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load(int page) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      if (page == 1) {
        _scholars = [];
        _match = null;
        _page = 0;
        _count = 0;
        _hasNext = false;
      }
    });
    try {
      final result = await widget.api.listScholars(widget.token, search: _search,
        filters: _filters, requestId: widget.requestId, page: page);
      if (!mounted) return;
      setState(() {
        _scholars = <int, ScholarProfile>{
          if (page > 1) for (final scholar in _scholars) scholar.id: scholar,
          for (final scholar in result.scholars) scholar.id: scholar,
        }.values.toList();
        _match = result.matchedRequest;
        _page = page;
        _count = result.count;
        _hasNext = result.hasNext;
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() {
          _failedPage = page;
          _error = error.statusCode == 404 && widget.requestId != null && page == 1
              ? 'This request is no longer available for recommendations.'
              : error.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _searchNow() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    _search = _searchController.text.trim();
    await _load(1);
  }

  Future<void> _editFilters() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final selected = await showDialog<ScholarFilters>(
      context: context, builder: (_) => _ScholarFilterDialog(filters: _filters),
    );
    if (!mounted || selected == null || _busy) return;
    _filters = selected;
    _search = _searchController.text.trim();
    await _load(1);
  }

  Future<void> _clear() async {
    if (_busy) return;
    _searchController.clear();
    _search = '';
    _filters = const ScholarFilters();
    FocusScope.of(context).unfocus();
    await _load(1);
  }

  Future<void> _openProfile(int scholarId) async {
    if (_busy) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => ScholarProfileScreen(
      api: widget.api, token: widget.token, scholarId: scholarId,
      onUnauthorized: widget.onUnauthorized,
    )));
    // Recheck eligibility and ratings rather than retaining a revoked profile.
    if (mounted) await _load(1);
  }

  @override
  Widget build(BuildContext context) {
    final matching = widget.requestId != null;
    final filterCount = _filters.activeCount;
    return Scaffold(
      appBar: AppBar(
        title: Text(matching ? 'Recommended scholars' : 'Find scholars'),
        actions: [IconButton(
          key: const Key('scholars-refresh'), tooltip: 'Refresh scholars',
          onPressed: _busy ? null : () => _load(1), icon: const Icon(Icons.refresh),
        )],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Row(
                children: [
                  Expanded(child: TextField(
                    key: const Key('scholar-search'),
                    controller: _searchController,
                    enabled: !_busy,
                    maxLength: 100,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _searchNow(),
                    decoration: const InputDecoration(
                      labelText: 'Search by name', counterText: '',
                      prefixIcon: Icon(Icons.search),
                    ),
                  )),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    key: const Key('scholar-search-submit'), tooltip: 'Search',
                    onPressed: _busy ? null : _searchNow, icon: const Icon(Icons.arrow_forward),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Row(
                children: [
                  Expanded(child: OutlinedButton.icon(
                    key: const Key('scholar-filters'),
                    onPressed: _busy ? null : _editFilters,
                    icon: const Icon(Icons.tune),
                    label: Text(filterCount == 0 ? 'Filters' : 'Filters ($filterCount)'),
                  )),
                  if (filterCount > 0 || _search.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      key: const Key('scholar-clear'),
                      onPressed: _busy ? null : _clear, child: const Text('Clear'),
                    ),
                  ],
                ],
              ),
            ),
            if (_busy && _page > 0) const LinearProgressIndicator(),
            Expanded(
              child: _busy && _page == 0
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: () => _load(1),
                      child: ListView(
                        key: const Key('scholar-directory-list'),
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                        children: [
                          if (widget.allowRequestNavigation) ...[
                            OutlinedButton.icon(
                              key: const Key('scholar-match-request'),
                              onPressed: _busy ? null : () => Navigator.pop(context, true),
                              icon: const Icon(Icons.assignment_outlined),
                              label: const Text('Match a learning request'),
                            ),
                            const SizedBox(height: 14),
                          ],
                          if (_match != null) _MatchCard(match: _match!),
                          if (_page > 0) ...[
                            Text('$_count ${_count == 1 ? 'scholar' : 'scholars'}',
                              key: const Key('scholar-count'),
                              style: const TextStyle(color: quranMuted, fontSize: 14)),
                            const SizedBox(height: 12),
                          ],
                          if (_page > 0 && _scholars.isEmpty && _error == null)
                            _EmptyDirectory(matching: matching),
                          for (final scholar in _scholars) ...[
                            _ScholarCard(key: ValueKey('scholar-card-${scholar.id}'),
                              scholar: scholar, onTap: _busy ? null : () => _openProfile(scholar.id)),
                            const SizedBox(height: 12),
                          ],
                          if (_error != null) ...[
                            Text(_error!, key: const Key('scholar-directory-error'),
                              style: TextStyle(color: Theme.of(context).colorScheme.error)),
                            const SizedBox(height: 10),
                            OutlinedButton(key: const Key('scholar-retry'),
                              onPressed: _busy ? null : () => _load(_failedPage),
                              child: const Text('Try again')),
                          ],
                          if (_hasNext && _error == null)
                            OutlinedButton(
                              key: const Key('scholar-next-page'),
                              onPressed: _busy ? null : () => _load(_page + 1),
                              child: const Text('Load more scholars'),
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScholarFilterDialog extends StatefulWidget {
  const _ScholarFilterDialog({required this.filters});
  final ScholarFilters filters;

  @override
  State<_ScholarFilterDialog> createState() => _ScholarFilterDialogState();
}

class _ScholarFilterDialogState extends State<_ScholarFilterDialog> {
  late final TextEditingController _subject;
  late final TextEditingController _qualification;
  late String _gender, _minRating;

  @override
  void initState() {
    super.initState();
    _subject = TextEditingController(text: widget.filters.subject);
    _qualification = TextEditingController(text: widget.filters.qualification);
    _gender = widget.filters.gender;
    _minRating = widget.filters.minRating;
  }

  @override
  void dispose() {
    _subject.dispose();
    _qualification.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Filter scholars'),
    content: SingleChildScrollView(
      child: SizedBox(
        width: 340,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            key: const Key('scholar-filter-subject'), controller: _subject, maxLength: 100,
            decoration: const InputDecoration(labelText: 'Subject', hintText: 'e.g. Tajweed', counterText: ''),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('scholar-filter-qualification'), controller: _qualification, maxLength: 100,
            decoration: const InputDecoration(labelText: 'Qualification', counterText: ''),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            key: const Key('scholar-filter-gender'), initialValue: _gender, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Gender'),
            items: const [
              DropdownMenuItem(value: '', child: Text('Any gender')),
              DropdownMenuItem(value: 'male', child: Text('Male')),
              DropdownMenuItem(value: 'female', child: Text('Female')),
              DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (value) => setState(() => _gender = value ?? ''),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            key: const Key('scholar-filter-rating'), initialValue: _minRating, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Minimum rating'),
            items: const [
              DropdownMenuItem(value: '', child: Text('Any rating')),
              DropdownMenuItem(value: '1.00', child: Text('1 star and above')),
              DropdownMenuItem(value: '2.00', child: Text('2 stars and above')),
              DropdownMenuItem(value: '3.00', child: Text('3 stars and above')),
              DropdownMenuItem(value: '4.00', child: Text('4 stars and above')),
              DropdownMenuItem(value: '4.50', child: Text('4.5 stars and above')),
              DropdownMenuItem(value: '5.00', child: Text('5 stars')),
            ],
            onChanged: (value) => setState(() => _minRating = value ?? ''),
          ),
        ]),
      ),
    ),
    actions: [
      TextButton(key: const Key('scholar-filter-reset'),
        onPressed: () => Navigator.pop(context, const ScholarFilters()), child: const Text('Reset')),
      TextButton(key: const Key('scholar-filter-cancel'),
        onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(key: const Key('scholar-filter-apply'),
        onPressed: () => Navigator.pop(context, ScholarFilters(
          subject: _subject.text.trim(), qualification: _qualification.text.trim(),
          gender: _gender, minRating: _minRating,
        )),
        child: const Text('Apply')),
    ],
  );
}

class ScholarProfileScreen extends StatefulWidget {
  const ScholarProfileScreen({
    super.key, required this.api, required this.token, required this.scholarId,
    required this.onUnauthorized,
  });

  final ScholarApi api;
  final String token;
  final int scholarId;
  final VoidCallback onUnauthorized;

  @override
  State<ScholarProfileScreen> createState() => _ScholarProfileScreenState();
}

class _ScholarProfileScreenState extends State<ScholarProfileScreen> {
  ScholarProfile? _profile;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() { _busy = true; _profile = null; _error = null; });
    try {
      final profile = await widget.api.getScholar(widget.token, widget.scholarId);
      if (mounted) setState(() => _profile = profile);
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = error.statusCode == 404 ? 'This scholar is no longer available.' : error.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    return Scaffold(
      appBar: AppBar(title: const Text('Scholar profile'), actions: [
        IconButton(key: const Key('scholar-profile-refresh'), tooltip: 'Refresh profile',
          onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(
        child: _busy
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_error != null) ...[
                    Text(_error!, key: const Key('scholar-profile-error'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: _load, child: const Text('Try again')),
                  ],
                  if (profile != null) ...[
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(color: quranTint, borderRadius: BorderRadius.circular(20)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Icon(Icons.school_outlined, size: 40, color: quranBlue),
                        const SizedBox(height: 14),
                        Text(profile.displayName, key: const Key('scholar-profile-name'),
                          style: const TextStyle(color: quranInk, fontSize: 26, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        const _VerifiedLabel(),
                        const SizedBox(height: 16),
                        _RatingLine(summary: profile.ratingSummary),
                      ]),
                    ),
                    const SizedBox(height: 24),
                    _detail('Subjects', profile.subjects),
                    _detail('Higher qualification', profile.qualification),
                    _detail('Institute', profile.institute),
                    _detail('Teaching experience', profile.teachingExperience == null
                        ? '' : _experience(profile.teachingExperience!)),
                    if (profile.gender != null) _detail('Gender', _genderLabel(profile.gender!)),
                    const Divider(),
                    const SizedBox(height: 12),
                    const Text('Ratings reflect verified, completed lessons.',
                      style: TextStyle(color: quranMuted)),
                    const SizedBox(height: 12),
                    const Text('To arrange lessons, post a learning request and review incoming proposals.',
                      style: TextStyle(color: quranMuted, height: 1.45)),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(color: quranMuted, fontSize: 13)),
      const SizedBox(height: 5),
      Text(value.trim().isEmpty ? 'Not specified' : value,
        style: const TextStyle(color: quranInk, fontSize: 16, height: 1.4)),
    ]),
  );
}

String _experience(int years) => '$years ${years == 1 ? 'year' : 'years'}';
String _genderLabel(String gender) => switch (gender) {
  'male' => 'Male', 'female' => 'Female', _ => 'Other',
};

class _VerifiedLabel extends StatelessWidget {
  const _VerifiedLabel();

  @override
  Widget build(BuildContext context) => const Wrap(
    spacing: 6, crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Icon(Icons.verified_outlined, color: quranBlue, size: 18),
      Text('Verified scholar', style: TextStyle(color: quranBlue, fontWeight: FontWeight.w600)),
    ],
  );
}

class _RatingLine extends StatelessWidget {
  const _RatingLine({required this.summary});
  final ScholarRatingSummary summary;

  @override
  Widget build(BuildContext context) {
    final average = summary.averageRating;
    return Wrap(
      spacing: 6, crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(average == null ? Icons.star_border : Icons.star,
          size: 20, color: average == null ? quranMuted : const Color(0xFFB87800)),
        Text(average == null ? 'No reviews yet'
            : '$average / 5 · ${summary.reviewCount} ${summary.reviewCount == 1 ? 'review' : 'reviews'}',
          style: const TextStyle(fontWeight: FontWeight.w700, color: quranInk)),
      ],
    );
  }
}

class _ScholarCard extends StatelessWidget {
  const _ScholarCard({super.key, required this.scholar, required this.onTap});
  final ScholarProfile scholar;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: Color(0xFFDCE6E9))),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      key: ValueKey('scholar-open-${scholar.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: quranTint, borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.school_outlined, color: quranBlue, size: 26),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(scholar.displayName, style: const TextStyle(
                color: quranInk, fontWeight: FontWeight.w800, fontSize: 18)),
              const SizedBox(height: 4),
              const _VerifiedLabel(),
            ])),
            const Icon(Icons.chevron_right, color: quranMuted),
          ]),
          const SizedBox(height: 14),
          _RatingLine(summary: scholar.ratingSummary),
          if (scholar.subjects.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(scholar.subjects, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: quranInk, fontWeight: FontWeight.w600)),
          ],
          if (scholar.qualification.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(scholar.qualification, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: quranMuted)),
          ],
          if (scholar.teachingExperience != null) ...[
            const SizedBox(height: 6),
            Text('${_experience(scholar.teachingExperience!)} teaching experience',
              style: const TextStyle(color: quranMuted)),
          ],
        ]),
      ),
    ),
  );
}

class _MatchCard extends StatelessWidget {
  const _MatchCard({required this.match});
  final MatchedLearningRequest match;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('scholar-match-summary'),
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: quranTint, borderRadius: BorderRadius.circular(16)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(match.title, style: const TextStyle(
        color: quranInk, fontWeight: FontWeight.w800, fontSize: 18)),
      const SizedBox(height: 8),
      Text('Subject: ${match.course} · Preference: ${match.preferredGender}',
        style: const TextStyle(color: quranBlue, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      const Text('Matches use listed subjects and your preference. Confirm availability and price through proposals.',
        style: TextStyle(color: quranMuted, height: 1.4)),
    ]),
  );
}

class _EmptyDirectory extends StatelessWidget {
  const _EmptyDirectory({required this.matching});
  final bool matching;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(children: [
      const Icon(Icons.search_off, color: quranMuted, size: 38),
      const SizedBox(height: 12),
      Text(matching ? 'No matching scholars' : 'No scholars found',
        style: const TextStyle(color: quranInk, fontSize: 19, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(matching
          ? 'Try removing additional filters. Your request preferences are still applied.'
          : 'Try a different name or adjust your filters.',
        textAlign: TextAlign.center, style: const TextStyle(color: quranMuted)),
    ]),
  );
}
