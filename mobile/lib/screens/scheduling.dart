import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../live_lessons/live_lesson_api.dart';
import '../scheduling/scheduling_api.dart';
import '../theme.dart';
import 'live_lesson.dart';

String lessonTimeLabel(BuildContext context, LessonTimeRange time) {
  final start = time.startsAt.toLocal();
  final end = time.endsAt.toLocal();
  final labels = MaterialLocalizations.of(context);
  final first = labels.formatShortDate(start);
  final last = labels.formatShortDate(end);
  final from = labels.formatTimeOfDay(TimeOfDay.fromDateTime(start));
  final to = labels.formatTimeOfDay(TimeOfDay.fromDateTime(end));
  return '$first · $from – ${first == last ? to : '$last · $to'}';
}

DateTime _date(DateTime value) => DateTime(value.year, value.month, value.day);
DateTime _dayAfter(DateTime value, int days) =>
    DateTime(value.year, value.month, value.day + days);
DateTime _weekStart(DateTime value) => _dayAfter(_date(value), 1 - value.weekday);

class LessonCalendarScreen extends StatefulWidget {
  const LessonCalendarScreen({
    super.key, required this.api, required this.token, required this.scholar,
    required this.onUnauthorized, this.requiresVerification = false, this.initialRequests = false,
    this.liveApi = const DjangoLiveLessonApi(),
  });

  final SchedulingApi api;
  final LiveLessonApi liveApi;
  final String token;
  final bool scholar, requiresVerification, initialRequests;
  final VoidCallback onUnauthorized;

  @override
  State<LessonCalendarScreen> createState() => _LessonCalendarScreenState();
}

class _LessonCalendarScreenState extends State<LessonCalendarScreen> {
  DateTime _week = _weekStart(DateTime.now());
  late bool _requests = widget.initialRequests;
  bool _busy = false, _hasNext = false;
  int _page = 0;
  String? _error;
  List<SchedulingRequest> _items = [];

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int page) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = _requests
          ? await widget.api.listRequests(widget.token, page: page)
          : await widget.api.listLessons(widget.token, page: page,
              startsAt: _week, endsAt: _dayAfter(_week, 7));
      if (!mounted) return;
      setState(() {
        final unique = <int, SchedulingRequest>{
          if (page > 1) for (final item in _items) item.id: item,
          for (final item in result.items) item.id: item,
        };
        _items = unique.values.toList();
        _page = page;
        _hasNext = result.hasNext;
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = scheduleErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _switch(bool requests, {DateTime? week}) {
    if (_busy) return;
    setState(() {
      _requests = requests;
      if (week != null) _week = week;
      _items = [];
      _page = 0;
      _hasNext = false;
    });
    _load(1);
  }

  Future<void> _open(SchedulingRequest request) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
      LessonScheduleScreen(api: widget.api, token: widget.token, requestId: request.id,
        scholar: widget.scholar, onUnauthorized: widget.onUnauthorized,
        requiresVerification: widget.requiresVerification, liveApi: widget.liveApi)));
    if (mounted) await _load(1);
  }

  Future<void> _availability() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
      ScholarAvailabilityScreen(api: widget.api, token: widget.token,
        onUnauthorized: widget.onUnauthorized, requiresVerification: widget.requiresVerification)));
    if (mounted) await _load(1);
  }

  @override
  Widget build(BuildContext context) {
    final labels = MaterialLocalizations.of(context);
    final startLabel = labels.formatShortDate(_week);
    final endLabel = labels.formatShortDate(_dayAfter(_week, 6));
    return Scaffold(
      appBar: AppBar(title: const Text('Lesson calendar'), actions: [
        IconButton(tooltip: 'Refresh lessons', onPressed: _busy ? null : () => _load(1),
          icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: _requests
                  ? OutlinedButton(key: const Key('calendar-week-tab'),
                      onPressed: _busy ? null : () => _switch(false),
                      child: const Text('Calendar'))
                  : FilledButton(key: const Key('calendar-week-tab'),
                      onPressed: _busy ? null : () => _switch(false),
                      child: const Text('Calendar'))),
              const SizedBox(width: 10),
              Expanded(child: _requests
                  ? FilledButton(key: const Key('calendar-requests-tab'),
                      onPressed: _busy ? null : () => _switch(true),
                      child: const Text('Awarded requests'))
                  : OutlinedButton(key: const Key('calendar-requests-tab'),
                      onPressed: _busy ? null : () => _switch(true),
                      child: const Text('Awarded requests'))),
            ]),
            if (widget.scholar) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(key: const Key('calendar-availability'),
                onPressed: _busy ? null : _availability, icon: const Icon(Icons.event_available),
                label: const Text('Manage availability')),
            ],
            if (!_requests) ...[
              const SizedBox(height: 12),
              Row(children: [
                IconButton(key: const Key('calendar-prev-week'), tooltip: 'Previous week',
                  onPressed: _busy ? null : () => _switch(false, week: _dayAfter(_week, -7)),
                  icon: const Icon(Icons.chevron_left)),
                Expanded(child: Text('$startLabel – $endLabel', textAlign: TextAlign.center,
                  style: const TextStyle(color: quranInk, fontWeight: FontWeight.w700))),
                IconButton(key: const Key('calendar-next-week'), tooltip: 'Next week',
                  onPressed: _busy ? null : () => _switch(false, week: _dayAfter(_week, 7)),
                  icon: const Icon(Icons.chevron_right)),
              ]),
              TextButton(key: const Key('calendar-current-week'),
                onPressed: _busy ? null : () => _switch(false, week: _weekStart(DateTime.now())),
                child: const Text('This week')),
              const Text('Times shown in your device’s local time zone.', textAlign: TextAlign.center,
                style: TextStyle(color: quranMuted, fontSize: 12)),
            ],
          ]),
        ),
        if (_busy && _page > 0) const LinearProgressIndicator(),
        Expanded(child: _busy && _page == 0
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: () => _load(1),
                child: ListView(
                  key: const Key('lesson-calendar-list'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  children: [
                    if (_error != null) ...[
                      _ScheduleError(message: _error!, retry: _busy ? null : () => _load(1)),
                      const SizedBox(height: 12),
                    ],
                    if (_items.isEmpty && _error == null && _page > 0)
                      _ScheduleEmpty(
                        icon: Icons.calendar_today_outlined,
                        title: _requests ? 'No awarded requests yet' : 'No lessons this week',
                        description: _requests
                            ? 'A learning request appears here after a scholar is awarded it.'
                            : 'Choose Awarded requests to propose a lesson time.',
                      ),
                    for (final request in _items) ...[
                      _ScheduleCard(request: request, scholar: widget.scholar,
                        onTap: _busy ? null : () => _open(request)),
                      const SizedBox(height: 12),
                    ],
                    if (_hasNext)
                      OutlinedButton(key: const Key('calendar-load-more'),
                        onPressed: _busy ? null : () => _load(_page + 1),
                        child: const Text('Load more')),
                  ],
                ),
              )),
      ])),
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.request, required this.scholar, required this.onTap});
  final SchedulingRequest request;
  final bool scholar;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final schedule = request.schedule;
    final proposal = schedule?.pending;
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFDCE6E9))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('schedule-request-${request.id}'), onTap: onTap,
        child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(request.title, style: const TextStyle(color: quranInk, fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 5),
            Text(request.otherParty(scholar), style: const TextStyle(color: quranMuted)),
            const SizedBox(height: 12),
            _ScheduleStatus(request: request),
            if (schedule != null && schedule.status != 'cancelled') ...[
              const SizedBox(height: 8),
              Text(lessonTimeLabel(context, schedule.time), style: const TextStyle(color: quranInk)),
            ],
            if (proposal != null && proposal.isReschedule) ...[
              const SizedBox(height: 8),
              Text('Proposed change: ${lessonTimeLabel(context, proposal.time)}',
                style: const TextStyle(color: quranMuted)),
            ],
            const SizedBox(height: 10),
            Text(request.status == 'Awarded' ? 'View / arrange lesson' : 'View lesson',
              style: const TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
          ],
        )),
      ),
    );
  }
}

class _ScheduleStatus extends StatelessWidget {
  const _ScheduleStatus({required this.request});
  final SchedulingRequest request;

  @override
  Widget build(BuildContext context) {
    final color = switch (request.schedule?.status) {
      'scheduled' => const Color(0xFF176B55),
      'pending' => const Color(0xFF875900),
      _ => quranMuted,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(12)),
      child: Text(request.label, style: TextStyle(color: color, fontWeight: FontWeight.w700)),
    );
  }
}

class _ScheduleError extends StatelessWidget {
  const _ScheduleError({required this.message, this.retry});
  final String message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(message, key: const Key('schedule-error'),
        style: TextStyle(color: Theme.of(context).colorScheme.error)),
      const SizedBox(height: 8),
      OutlinedButton(onPressed: retry, child: const Text('Refresh and try again')),
    ],
  );
}

class _ScheduleEmpty extends StatelessWidget {
  const _ScheduleEmpty({required this.icon, required this.title, required this.description});
  final IconData icon;
  final String title, description;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
    child: Column(children: [
      Icon(icon, size: 44, color: quranBlue),
      const SizedBox(height: 15),
      Text(title, textAlign: TextAlign.center,
        style: const TextStyle(color: quranInk, fontSize: 19, fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Text(description, textAlign: TextAlign.center,
        style: const TextStyle(color: quranMuted, height: 1.45)),
    ]),
  );
}

class LessonScheduleScreen extends StatefulWidget {
  const LessonScheduleScreen({
    super.key, required this.api, required this.token, required this.requestId,
    required this.scholar, required this.onUnauthorized, this.requiresVerification = false,
    this.liveApi = const DjangoLiveLessonApi(),
  });
  final SchedulingApi api;
  final LiveLessonApi liveApi;
  final String token;
  final int requestId;
  final bool scholar, requiresVerification;
  final VoidCallback onUnauthorized;

  @override
  State<LessonScheduleScreen> createState() => _LessonScheduleScreenState();
}

class _LessonScheduleScreenState extends State<LessonScheduleScreen> {
  SchedulingRequest? _request;
  bool _busy = false, _editing = false, _fresh = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? keepError}) async {
    if (_busy) return;
    setState(() { _busy = true; _fresh = false; _error = keepError; });
    try {
      final request = await widget.api.getRequest(widget.token, widget.requestId);
      if (mounted) setState(() { _request = request; _fresh = true; });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = scheduleErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _locked => _busy || _editing || !_fresh;

  Future<void> _change(Future<SchedulingRequest> Function() action) async {
    if (_locked) return;
    setState(() { _busy = true; _fresh = false; _error = null; });
    String? refreshMessage;
    try {
      final result = await action();
      if (mounted) setState(() { _request = result; _fresh = true; });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        refreshMessage = scheduleErrorMessage(error);
        setState(() => _error = refreshMessage);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // The mutation may have succeeded despite a lost response. Refresh rather
    // than automatically sending it a second time with an old revision.
    if (mounted && refreshMessage != null) await _load(keepError: refreshMessage);
  }

  Future<void> _propose(SchedulingRequest request) async {
    if (_locked) return;
    setState(() => _editing = true);
    final range = await Navigator.of(context).push<LessonTimeRange>(
      MaterialPageRoute(builder: (_) => _ChooseAvailabilityScreen(
        api: widget.api, token: widget.token, requestId: request.id,
        onUnauthorized: widget.onUnauthorized)));
    if (!mounted) return;
    setState(() => _editing = false);
    if (range == null) return;
    await _change(() => widget.api.propose(widget.token, request.id, range, request.revision));
  }

  Future<void> _confirm(String title, String message, String button,
      Future<SchedulingRequest> Function() action) async {
    if (_locked) return;
    setState(() => _editing = true);
    final yes = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: Text(title), content: Text(message), actions: [
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Go back')),
        FilledButton(key: const Key('schedule-confirm-action'),
          onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(button)),
      ],
    ));
    if (!mounted) return;
    setState(() => _editing = false);
    if (yes == true) await _change(action);
  }

  Future<void> _respond(SchedulingRequest request, String decision) {
    final pending = request.schedule!.pending!;
    Future<SchedulingRequest> action() =>
        widget.api.respond(widget.token, request.id, decision, request.revision);
    return switch (decision) {
      'accept' => _confirm('Confirm lesson time?',
        '${lessonTimeLabel(context, pending.time)}. ${pending.isReschedule ? 'This replaces the previous reservation.' : 'This reserves the time for both of you.'} Payments do not change.',
        'Confirm time', action),
      'reject' => _confirm('Decline proposed time?',
        pending.isReschedule ? 'The existing confirmed time stays unchanged.' : 'You can propose another time later.',
        'Decline', action),
      _ => _confirm('Withdraw proposed time?',
        pending.isReschedule ? 'The existing confirmed time stays unchanged.' : 'You can propose another time later.',
        'Withdraw', action),
    };
  }

  Future<void> _openLive(SchedulingRequest request) async {
    if (_locked) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
      LiveLessonScreen(api: widget.liveApi, token: widget.token, requestId: request.id,
        title: request.title, otherName: request.otherParty(widget.scholar),
        scholar: widget.scholar, onUnauthorized: widget.onUnauthorized)));
    if (mounted) await _load();
  }

  Future<void> _cancel(SchedulingRequest request) => _confirm('Cancel lesson time?',
    'Only the time reservation will be cancelled. The awarded learning request and its escrow are unchanged.',
    'Cancel time', () => widget.api.cancel(widget.token, request.id, request.revision));

  @override
  Widget build(BuildContext context) {
    final request = _request;
    final schedule = request?.schedule;
    final pending = schedule?.pending;
    final now = DateTime.now();
    final active = request?.status == 'Awarded';
    final verified = !widget.scholar || !widget.requiresVerification;
    final alreadyInProgress = schedule != null && schedule.status == 'scheduled' &&
        !schedule.time.startsAt.isAfter(now) && schedule.time.endsAt.isAfter(now);
    final canConfirm = active && pending != null && pending.canAccept &&
        pending.time.startsAt.isAfter(now) && verified && !alreadyInProgress;
    return PopScope<void>(canPop: !_busy || request == null,
      child: Scaffold(
        appBar: AppBar(title: const Text('Lesson schedule'), actions: [
          IconButton(tooltip: 'Refresh schedule', onPressed: _busy || _editing ? null : () => _load(),
            icon: const Icon(Icons.refresh)),
        ]),
        body: SafeArea(child: _busy && request == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                key: const Key('lesson-schedule-detail'),
                padding: const EdgeInsets.all(20),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_error != null) ...[
                    _ScheduleError(message: _error!, retry: _busy || _editing ? null : () => _load()),
                    const SizedBox(height: 14),
                  ],
                  if (request != null) ...[
                    Text(request.title, style: const TextStyle(color: quranInk, fontSize: 26, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    Text('${widget.scholar ? 'Student' : 'Scholar'}: ${request.otherParty(widget.scholar)}',
                      style: const TextStyle(color: quranMuted, fontSize: 16)),
                    const SizedBox(height: 16),
                    Align(alignment: Alignment.centerLeft, child: _ScheduleStatus(request: request)),
                    const SizedBox(height: 16),
                    if (schedule != null && schedule.status != 'pending' && schedule.status != 'cancelled')
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(color: quranTint, borderRadius: BorderRadius.circular(16)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(schedule.status == 'completed' ? 'Completed lesson time' : 'Confirmed lesson time',
                            style: const TextStyle(color: quranInk, fontSize: 17, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          Text(lessonTimeLabel(context, schedule.time), style: const TextStyle(color: quranInk, fontSize: 17)),
                          const SizedBox(height: 6),
                          Text('${schedule.durationMinutes} minutes · local time', style: const TextStyle(color: quranMuted)),
                        ]),
                      ),
                    if (verified && active && schedule?.status == 'scheduled') ...[
                      const SizedBox(height: 14),
                      FilledButton.icon(key: const Key('schedule-live'),
                        onPressed: _locked ? null : () => _openLive(request),
                        icon: const Icon(Icons.videocam_outlined),
                        label: Text(alreadyInProgress ? 'Join live lesson' : 'Open live lesson')),
                    ],
                    if (pending != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFDCE6E9))),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text(pending.isReschedule ? 'Proposed replacement time' : 'Proposed lesson time',
                            style: const TextStyle(color: quranInk, fontSize: 17, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          Text(lessonTimeLabel(context, pending.time), style: const TextStyle(color: quranInk)),
                          const SizedBox(height: 6),
                          Text('Proposed by ${pending.proposedByRole == 'student' ? 'student' : 'scholar'}',
                            style: const TextStyle(color: quranMuted)),
                          if (pending.isReschedule) ...[
                            const SizedBox(height: 8),
                            const Text('The original time remains booked until the replacement is accepted.',
                              style: TextStyle(color: quranMuted)),
                          ],
                          if (pending.expired || !pending.time.startsAt.isAfter(now)) ...[
                            const SizedBox(height: 8),
                            const Text('This proposed time has expired.', style: TextStyle(color: quranMuted)),
                          ],
                          if (active && pending.canAccept) ...[
                            const SizedBox(height: 14),
                            FilledButton(key: const Key('schedule-accept'),
                              onPressed: _locked || !canConfirm ? null : () => _respond(request, 'accept'),
                              child: const Text('Accept proposed time')),
                          ],
                          if (active && pending.canReject) ...[
                            const SizedBox(height: 8),
                            OutlinedButton(key: const Key('schedule-reject'),
                              onPressed: _locked ? null : () => _respond(request, 'reject'),
                              child: const Text('Decline proposed time')),
                          ],
                          if (active && pending.canWithdraw) ...[
                            const SizedBox(height: 8),
                            OutlinedButton(key: const Key('schedule-withdraw'),
                              onPressed: _locked ? null : () => _respond(request, 'withdraw'),
                              child: const Text('Withdraw proposal')),
                          ],
                        ]),
                      ),
                    ],
                    if (!verified && active) ...[
                      const SizedBox(height: 14),
                      const Text('Scholar verification is required to propose or confirm lesson times.',
                        style: TextStyle(color: quranMuted)),
                    ],
                    if (verified && request.canProposeAt(now)) ...[
                      const SizedBox(height: 20),
                      FilledButton.icon(key: const Key('schedule-propose'),
                        onPressed: _locked ? null : () => _propose(request),
                        icon: const Icon(Icons.event_available),
                        label: Text(schedule?.status == 'scheduled' ? 'Propose a new time' : 'Propose lesson time')),
                    ],
                    if (request.canCancelAt(now)) ...[
                      const SizedBox(height: 10),
                      OutlinedButton(key: const Key('schedule-cancel'),
                        onPressed: _locked ? null : () => _cancel(request),
                        child: const Text('Cancel lesson time')),
                    ],
                    const SizedBox(height: 20),
                    const Text('Lesson scheduling does not charge, refund or release escrow. Completion is managed separately.',
                      style: TextStyle(color: quranMuted, height: 1.45)),
                  ],
                ],
              )),
      ),
    );
  }
}

class _ChooseAvailabilityScreen extends StatefulWidget {
  const _ChooseAvailabilityScreen({
    required this.api, required this.token, required this.requestId, required this.onUnauthorized,
  });
  final SchedulingApi api;
  final String token;
  final int requestId;
  final VoidCallback onUnauthorized;

  @override
  State<_ChooseAvailabilityScreen> createState() => _ChooseAvailabilityScreenState();
}

class _ChooseAvailabilityScreenState extends State<_ChooseAvailabilityScreen> {
  List<AvailabilityWindow> _items = [];
  bool _busy = false, _hasNext = false;
  int _page = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int page) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await widget.api.listAvailability(widget.token,
        requestId: widget.requestId, page: page);
      if (!mounted) return;
      setState(() {
        _items = <int, AvailabilityWindow>{
          if (page > 1) for (final item in _items) item.id: item,
          for (final item in result.items) item.id: item,
        }.values.toList();
        _page = page;
        _hasNext = result.hasNext;
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = scheduleErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select(AvailabilityWindow slot) async {
    final now = DateTime.now();
    final floor = slot.time.startsAt.toLocal().isAfter(now)
        ? slot.time.startsAt.toLocal() : now;
    // Picker precision is minutes. Round up rather than selecting
    // an instant before the window or before the current time.
    var start = DateTime(floor.year, floor.month, floor.day, floor.hour, floor.minute);
    if (start.isBefore(floor) || !start.isAfter(now)) start = start.add(const Duration(minutes: 1));
    if (start.add(const Duration(minutes: 15)).isAfter(slot.time.endsAt)) {
      setState(() => _error = 'There is no longer enough time remaining in this window.');
      return;
    }
    final preferredEnd = start.add(const Duration(minutes: 30));
    final end = preferredEnd.isAfter(slot.time.endsAt)
        ? start.add(const Duration(minutes: 15)) : preferredEnd;
    final range = await Navigator.of(context).push<LessonTimeRange>(
      MaterialPageRoute(builder: (_) => SchedulingTimeScreen(
        initial: LessonTimeRange(start, end), window: slot.time, maximumMinutes: 120,
        title: 'Propose lesson time', submitLabel: 'Send proposed time')));
    if (!mounted) return;
    if (range != null) Navigator.of(context).pop(range);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Choose availability'), actions: [
      IconButton(tooltip: 'Refresh availability', onPressed: _busy ? null : () => _load(1),
        icon: const Icon(Icons.refresh)),
    ]),
    body: SafeArea(child: _busy && _page == 0
        ? const Center(child: CircularProgressIndicator())
        : ListView(padding: const EdgeInsets.all(20), children: [
            const Text('Choose a window shared by the scholar, then select a lesson start and end time.',
              style: TextStyle(color: quranMuted, height: 1.45)),
            const SizedBox(height: 12),
            const Text('Final availability is checked by the server before confirmation.',
              style: TextStyle(color: quranMuted, fontSize: 13)),
            const SizedBox(height: 14),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[
              _ScheduleError(message: _error!, retry: _busy ? null : () => _load(1)),
              const SizedBox(height: 12),
            ],
            if (_items.isEmpty && _error == null && _page > 0)
              const _ScheduleEmpty(icon: Icons.event_busy_outlined, title: 'No availability shared',
                description: 'Ask the scholar to add an available time using their calendar.'),
            for (final slot in _items) ...[
              OutlinedButton(
                key: ValueKey('choose-window-${slot.id}'),
                onPressed: _busy ? null : () => _select(slot),
                child: Padding(padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(lessonTimeLabel(context, slot.time), textAlign: TextAlign.center))),
              const SizedBox(height: 10),
            ],
            if (_hasNext)
              OutlinedButton(onPressed: _busy ? null : () => _load(_page + 1),
                child: const Text('Load more windows')),
          ])),
  );
}

/// Shared editor for a dated availability window or a single lesson.
/// No data is saved until the caller submits the selected range to the API.
class SchedulingTimeScreen extends StatefulWidget {
  const SchedulingTimeScreen({
    super.key, required this.initial, required this.maximumMinutes,
    required this.title, required this.submitLabel, this.window,
  });
  final LessonTimeRange initial;
  final LessonTimeRange? window;
  final int maximumMinutes;
  final String title, submitLabel;

  @override
  State<SchedulingTimeScreen> createState() => _SchedulingTimeScreenState();
}

class _SchedulingTimeScreenState extends State<SchedulingTimeScreen> {
  late DateTime _start = widget.initial.startsAt.toLocal();
  late DateTime _end = widget.initial.endsAt.toLocal();
  String? _error;

  Future<void> _pick(bool start) async {
    final now = DateTime.now();
    final first = _date(now);
    final last = _date(now.add(const Duration(days: 90)));
    final current = start ? _start : _end;
    final currentDate = _date(current);
    final initial = currentDate.isBefore(first) ? first :
        currentDate.isAfter(last) ? last : currentDate;
    final date = await showDatePicker(context: context, initialDate: initial,
      firstDate: first, lastDate: last);
    if (!mounted || date == null) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current));
    if (!mounted || time == null) return;
    final value = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    setState(() {
      if (start) {
        final duration = _end.difference(_start);
        _start = value;
        _end = value.add(duration);
      } else {
        _end = value;
      }
      _error = null;
    });
  }

  void _submit() {
    final now = DateTime.now();
    final range = LessonTimeRange(_start, _end);
    final duration = _end.difference(_start);
    String? error;
    if (!_start.isAfter(now) || _end.isAfter(now.add(const Duration(days: 90)))) {
      error = 'Choose future times within the next 90 days.';
    } else if (duration < const Duration(minutes: 15) ||
        duration > Duration(minutes: widget.maximumMinutes)) {
      error = 'Choose a duration of 15–${widget.maximumMinutes} minutes.';
    } else if (widget.window != null && !widget.window!.contains(range)) {
      error = 'The whole lesson must fit within the chosen availability window.';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(range);
  }

  @override
  Widget build(BuildContext context) {
    final labels = MaterialLocalizations.of(context);
    String format(DateTime value) =>
        '${labels.formatShortDate(value)} · ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(value))}';
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(20), children: [
        if (widget.window != null) ...[
          Container(padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: quranTint, borderRadius: BorderRadius.circular(16)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Scholar’s availability', style: TextStyle(color: quranInk, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(lessonTimeLabel(context, widget.window!), style: const TextStyle(color: quranInk)),
            ])),
          const SizedBox(height: 18),
        ],
        const Text('Start date and time', style: TextStyle(color: quranInk, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        OutlinedButton.icon(key: const Key('range-start'), onPressed: () => _pick(true),
          icon: const Icon(Icons.schedule), label: Text(format(_start))),
        const SizedBox(height: 18),
        const Text('End date and time', style: TextStyle(color: quranInk, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        OutlinedButton.icon(key: const Key('range-end'), onPressed: () => _pick(false),
          icon: const Icon(Icons.schedule), label: Text(format(_end))),
        const SizedBox(height: 14),
        Text('Duration: ${_end.difference(_start).inMinutes} minutes',
          style: const TextStyle(color: quranInk, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text('Use your device’s local time. Duration must be 15–${widget.maximumMinutes} minutes.',
          style: const TextStyle(color: quranMuted)),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, key: const Key('range-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
        const SizedBox(height: 24),
        FilledButton(key: const Key('range-submit'), onPressed: _submit, child: Text(widget.submitLabel)),
      ])),
    );
  }
}

class ScholarAvailabilityScreen extends StatefulWidget {
  const ScholarAvailabilityScreen({
    super.key, required this.api, required this.token, required this.onUnauthorized,
    this.requiresVerification = false,
  });
  final SchedulingApi api;
  final String token;
  final VoidCallback onUnauthorized;
  final bool requiresVerification;

  @override
  State<ScholarAvailabilityScreen> createState() => _ScholarAvailabilityScreenState();
}

class _ScholarAvailabilityScreenState extends State<ScholarAvailabilityScreen> {
  List<AvailabilityWindow> _items = [];
  bool _busy = false, _editing = false, _hasNext = false;
  int _page = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int page, {String? keepError}) async {
    if (_busy) return;
    setState(() { _busy = true; _error = keepError; });
    try {
      final result = await widget.api.listAvailability(widget.token, page: page);
      if (!mounted) return;
      setState(() {
        _items = <int, AvailabilityWindow>{
          if (page > 1) for (final item in _items) item.id: item,
          for (final item in result.items) item.id: item,
        }.values.toList();
        _page = page;
        _hasNext = result.hasNext;
      });
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = scheduleErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _locked => _busy || _editing || widget.requiresVerification;

  Future<void> _mutate(Future<void> Function() action) async {
    if (_locked) return;
    setState(() { _busy = true; _error = null; });
    String? message;
    bool unauthorized = false;
    try {
      await action();
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        unauthorized = true;
        widget.onUnauthorized();
      } else {
        message = scheduleErrorMessage(error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted && !unauthorized) await _load(1, keepError: message);
  }

  Future<void> _add() async {
    if (_locked) return;
    final tomorrow = _dayAfter(DateTime.now(), 1);
    final start = DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 10);
    setState(() => _editing = true);
    final range = await Navigator.of(context).push<LessonTimeRange>(
      MaterialPageRoute(builder: (_) => SchedulingTimeScreen(
        initial: LessonTimeRange(start, start.add(const Duration(hours: 1))),
        maximumMinutes: 480, title: 'Add availability', submitLabel: 'Save availability')));
    if (!mounted) return;
    setState(() => _editing = false);
    if (range != null) await _mutate(() async { await widget.api.addAvailability(widget.token, range); });
  }

  Future<void> _delete(AvailabilityWindow slot) async {
    if (_locked) return;
    setState(() => _editing = true);
    final confirmed = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Remove availability?'),
      content: Text('${lessonTimeLabel(context, slot.time)}. Confirmed lessons must be changed before their windows can be removed.'),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Keep window')),
        FilledButton(key: const Key('availability-confirm-delete'),
          onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Remove')),
      ],
    ));
    if (!mounted) return;
    setState(() => _editing = false);
    if (confirmed == true) await _mutate(() => widget.api.deleteAvailability(widget.token, slot.id));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My availability'), actions: [
      IconButton(tooltip: 'Refresh availability', onPressed: _busy || _editing ? null : () => _load(1),
        icon: const Icon(Icons.refresh)),
    ]),
    body: SafeArea(child: _busy && _page == 0
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(onRefresh: () => _load(1),
          child: ListView(physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(20), children: [
              const Text('Share specific dates and times when you can teach. Each window can be 15 minutes to 8 hours.',
                style: TextStyle(color: quranMuted, height: 1.45)),
              const SizedBox(height: 14),
              if (widget.requiresVerification)
                const Text('Scholar verification is required to add or remove availability.',
                  style: TextStyle(color: quranMuted)),
              FilledButton.icon(key: const Key('availability-add'), onPressed: _locked ? null : _add,
                icon: const Icon(Icons.add), label: const Text('Add availability')),
              const SizedBox(height: 16),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) ...[
                _ScheduleError(message: _error!, retry: _busy || _editing ? null : () => _load(1)),
                const SizedBox(height: 12),
              ],
              if (_items.isEmpty && _error == null && _page > 0)
                const _ScheduleEmpty(icon: Icons.event_available, title: 'No upcoming availability',
                  description: 'Add a window so your awarded students can propose lesson times.'),
              for (final slot in _items) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFDCE6E9))),
                  child: Row(children: [
                    const Icon(Icons.event_available, color: quranBlue),
                    const SizedBox(width: 12),
                    Expanded(child: Text(lessonTimeLabel(context, slot.time), style: const TextStyle(color: quranInk))),
                    IconButton(key: ValueKey('availability-delete-${slot.id}'), tooltip: 'Remove availability',
                      onPressed: _locked ? null : () => _delete(slot), icon: const Icon(Icons.delete_outline)),
                  ]),
                ),
                const SizedBox(height: 12),
              ],
              if (_hasNext)
                OutlinedButton(onPressed: _busy ? null : () => _load(_page + 1), child: const Text('Load more windows')),
            ]))),
  );
}
