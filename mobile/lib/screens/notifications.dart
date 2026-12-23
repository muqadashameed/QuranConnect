import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../learning/learning_api.dart';
import '../theme.dart';
import 'proposals.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    super.key,
    required this.api,
    required this.token,
    required this.onUnauthorized,
    this.onVerification,
    this.onConversation,
    this.onCompletion,
    this.onReview,
    this.onSchedule,
    this.onLessonSchedule,
  });

  final LearningApi api;
  final String token;
  final VoidCallback onUnauthorized;
  final Future<void> Function()? onVerification;
  final Future<void> Function(int)? onConversation;
  final Future<void> Function(int)? onCompletion;
  final Future<void> Function(int)? onReview;
  final Future<void> Function()? onSchedule;
  final Future<void> Function(int)? onLessonSchedule;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<LearningNotification> _items = [];
  int _unreadCount = 0;
  int _page = 0;
  int? _openingId;
  bool _busy = false;
  bool _hasNext = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  Future<void> _load(int page) async {
    if (_busy || _openingId != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.listNotifications(widget.token, page: page);
      if (!mounted) return;
      setState(() {
        final items = <int, LearningNotification>{
          if (page > 1) for (final item in _items) item.id: item,
          for (final item in result.notifications) item.id: item,
        };
        _items = items.values.toList();
        _page = page;
        _unreadCount = result.unreadCount;
        _hasNext = result.hasNext;
      });
    } on AuthException catch (error) {
      _handleError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _handleError(AuthException error) {
    if (!mounted) return;
    if (error.statusCode == 401) {
      widget.onUnauthorized();
    } else {
      setState(() => _error = error.message);
    }
  }

  Future<void> _open(LearningNotification item) async {
    if (_busy || _openingId != null) return;
    setState(() {
      _openingId = item.id;
      _error = null;
    });
    try {
      if (!item.isRead) {
        await widget.api.markNotificationRead(widget.token, item.id);
        if (!mounted) return;
        setState(() {
          _items = _items.map((entry) => entry.id == item.id ? entry.asRead() : entry).toList();
          if (_unreadCount > 0) _unreadCount--;
        });
      }
      final requestId = item.requestId;
      if (item.type == 'proposal' && requestId != null) {
        final request = await widget.api.getRequest(widget.token, requestId);
        if (!mounted) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => ProposalsScreen(
            api: widget.api,
            token: widget.token,
            scholar: false,
            request: request,
            onUnauthorized: widget.onUnauthorized,
            onReview: widget.onReview,
            onSchedule: widget.onLessonSchedule,
          )),
        );
      } else if (item.type == 'verification') {
        await widget.onVerification?.call();
      } else if (item.type == 'message' && item.conversationId != null) {
        await widget.onConversation?.call(item.conversationId!);
      } else if (item.type == 'completion' && requestId != null) {
        await widget.onCompletion?.call(requestId);
      } else if (item.type == 'review' && requestId != null) {
        await widget.onReview?.call(requestId);
      } else if (item.type == 'schedule') {
        await widget.onSchedule?.call();
      }
    } on AuthException catch (error) {
      _handleError(error);
    } finally {
      if (mounted) {
        setState(() => _openingId = null);
        if (_error == null && ((item.type == 'message' && item.conversationId != null) ||
            (item.type == 'completion' && item.requestId != null) ||
            (item.type == 'review' && item.requestId != null) ||
            (item.type == 'schedule' && widget.onSchedule != null))) {
          await _load(1);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Notifications'),
      actions: [
        IconButton(
          tooltip: 'Refresh notifications',
          key: const Key('notifications-refresh'),
          onPressed: _busy || _openingId != null ? null : () => _load(1),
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
                key: const Key('notifications-list'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_error != null) ...[
                    Text(_error!, key: const Key('notifications-error'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _busy || _openingId != null ? null : () => _load(1),
                      child: const Text('Try again'),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_page > 0) ...[
                    Text('$_unreadCount unread', key: const Key('notifications-unread'),
                      style: const TextStyle(color: quranMuted)),
                    const SizedBox(height: 14),
                  ],
                  if (_page > 0 && _items.isEmpty && _error == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 42),
                      child: Column(
                        children: [
                          Icon(Icons.notifications_none, color: quranBlue, size: 48),
                          SizedBox(height: 16),
                          Text('No notifications yet',
                            style: TextStyle(color: quranInk, fontSize: 19, fontWeight: FontWeight.w700)),
                          SizedBox(height: 8),
                          Text('New proposals and other account updates will appear here.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: quranMuted, height: 1.4)),
                        ],
                      ),
                    ),
                  for (final item in _items) ...[
                    _NotificationCard(
                      item: item,
                      canOpenSchedule: widget.onSchedule != null,
                      opening: _openingId == item.id,
                      onTap: _busy || _openingId != null ? null : () => _open(item),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_hasNext)
                    OutlinedButton(
                      key: const Key('notifications-next-page'),
                      onPressed: _busy || _openingId != null ? null : () => _load(_page + 1),
                      child: const Text('Load more notifications'),
                    ),
                ],
              ),
            ),
    ),
  );
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({required this.item, required this.opening, required this.onTap, required this.canOpenSchedule});

  final LearningNotification item;
  final bool opening, canOpenSchedule;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final localTime = item.createdAt.toLocal();
    final labels = MaterialLocalizations.of(context);
    final date = labels.formatShortDate(localTime);
    final time = labels.formatTimeOfDay(TimeOfDay.fromDateTime(localTime));
    return Material(
      color: item.isRead ? Colors.white : quranTint,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFDCE6E9)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('notification-${item.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(item.type == 'proposal' ? Icons.assignment_outlined :
                item.type == 'review' ? Icons.star_outline :
                item.type == 'schedule' ? Icons.event_available : Icons.notifications_none,
                color: quranBlue, size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, style: TextStyle(
                      color: quranInk, fontWeight: item.isRead ? FontWeight.w600 : FontWeight.w800,
                      fontSize: 16,
                    )),
                    const SizedBox(height: 6),
                    Text(item.body, style: const TextStyle(color: quranInk, height: 1.4)),
                    const SizedBox(height: 8),
                    Text('$date · $time', style: const TextStyle(color: quranMuted, fontSize: 12)),
                    if (item.type == 'proposal' && item.requestId != null) ...[
                      const SizedBox(height: 8),
                      const Text('View received proposals',
                        style: TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
                    ] else if (item.type == 'verification') ...[
                      const SizedBox(height: 8),
                      const Text('View verification', style: TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
                    ] else if (item.type == 'message' && item.conversationId != null) ...[
                      const SizedBox(height: 8),
                      const Text('Open conversation', style: TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
                    ] else if (item.type == 'completion' && item.requestId != null) ...[
                      const SizedBox(height: 8),
                      const Text('View lesson status', style: TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
                    ] else if (item.type == 'review' && item.requestId != null) ...[
                      const SizedBox(height: 8),
                      const Text('View student review', style: TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
                    ] else if (item.type == 'schedule' && canOpenSchedule) ...[
                      const SizedBox(height: 8),
                      const Text('Open lesson calendar', style: TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
                    ] else if (!item.isRead) ...[
                      const SizedBox(height: 8),
                      const Text('Mark as read', style: TextStyle(color: quranBlue)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (opening)
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              else if (!item.isRead)
                Container(
                  key: ValueKey('notification-unread-${item.id}'),
                  width: 9,
                  height: 9,
                  decoration: const BoxDecoration(color: quranBlue, shape: BoxShape.circle),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
