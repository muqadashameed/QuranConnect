import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../messaging/messaging_api.dart';
import '../theme.dart';

String _time(BuildContext context, DateTime time) {
  final local = time.toLocal();
  final labels = MaterialLocalizations.of(context);
  return '${labels.formatShortDate(local)} · ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}

class ConversationInbox extends StatefulWidget {
  const ConversationInbox({
    super.key, required this.api, required this.token, required this.onUnauthorized,
    required this.onUnreadChanged, required this.onOpenConversation,
  });
  final MessagingApi api;
  final String token;
  final VoidCallback onUnauthorized;
  final ValueChanged<int> onUnreadChanged;
  final Future<void> Function(int) onOpenConversation;

  @override
  State<ConversationInbox> createState() => _ConversationInboxState();
}

class _ConversationInboxState extends State<ConversationInbox> with WidgetsBindingObserver {
  List<ChatConversation> _items = [];
  bool _busy = false, _opening = false, _hasNext = false, _active = true;
  int _page = 0, _unread = 0;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load(1);
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_active && ModalRoute.of(context)?.isCurrent == true && _page <= 1) {
        _load(1, silent: true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (_active && ModalRoute.of(context)?.isCurrent == true) _load(1);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load(int page, {bool silent = false}) async {
    if (_busy || _opening) return;
    _busy = true;
    if (!silent) setState(() => _error = null);
    try {
      final result = await widget.api.listConversations(widget.token, page: page);
      if (!mounted) return;
      setState(() {
        _items = <int, ChatConversation>{
          if (page > 1) for (final item in _items) item.id: item,
          for (final item in result.conversations) item.id: item,
        }.values.toList();
        _page = page;
        _unread = result.unreadCount;
        _hasNext = result.hasNext;
        _error = null;
      });
      widget.onUnreadChanged(_unread);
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

  Future<void> _open(int id) async {
    if (_opening) return;
    _opening = true;
    try {
      await widget.onOpenConversation(id);
    } finally {
      _opening = false;
      if (mounted) await _load(1);
    }
  }

  @override
  Widget build(BuildContext context) => _page == 0 && _busy
    ? const Center(child: CircularProgressIndicator())
    : RefreshIndicator(
      onRefresh: () => _load(1),
      child: ListView(
        key: const Key('conversation-inbox'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        children: [
          Row(children: [
            Expanded(child: Text('$_unread unread messages', style: const TextStyle(color: quranMuted))),
            IconButton(key: const Key('inbox-refresh'), tooltip: 'Refresh conversations',
              onPressed: _busy ? null : () => _load(1), icon: const Icon(Icons.refresh)),
          ]),
          if (_error != null) ...[
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            OutlinedButton(onPressed: _busy ? null : () => _load(1), child: const Text('Try again')),
          ],
          if (_page > 0 && _items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 50),
              child: Column(children: [
                Icon(Icons.chat_bubble_outline, color: quranBlue, size: 48),
                SizedBox(height: 18),
                Text('No conversations yet', style: TextStyle(color: quranInk, fontSize: 20, fontWeight: FontWeight.bold)),
                SizedBox(height: 8),
                Text('Chats appear after a proposal is accepted.', textAlign: TextAlign.center,
                  style: TextStyle(color: quranMuted)),
              ]),
            ),
          for (final chat in _items)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Material(
                color: chat.unreadCount > 0 ? quranTint : Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: Color(0xFFDCE6E9))),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  key: ValueKey('conversation-${chat.id}'),
                  contentPadding: const EdgeInsets.all(14),
                  leading: const CircleAvatar(backgroundColor: quranTint,
                    child: Icon(Icons.person_outline, color: quranBlue)),
                  title: Text(chat.peerName, style: const TextStyle(color: quranInk, fontWeight: FontWeight.bold)),
                  subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(chat.requestTitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: quranBlue)),
                    const SizedBox(height: 5),
                    Text(chat.preview == null ? 'Start a conversation' :
                      '${chat.previewMine ? "You: " : ""}${chat.preview}',
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                    if (chat.previewTime != null) Text(_time(context, chat.previewTime!),
                      style: const TextStyle(fontSize: 11, color: quranMuted)),
                    if (!chat.canSend) const Text('Read-only', style: TextStyle(color: quranMuted)),
                  ]),
                  trailing: chat.unreadCount > 0
                    ? CircleAvatar(radius: 15, backgroundColor: quranBlue,
                        child: Text(chat.unreadCount > 99 ? '99+' : '${chat.unreadCount}',
                          style: const TextStyle(color: Colors.white, fontSize: 12)))
                    : const Icon(Icons.chevron_right),
                  onTap: () => _open(chat.id),
                ),
              ),
            ),
          if (_hasNext)
            OutlinedButton(onPressed: _busy ? null : () => _load(_page + 1),
              child: const Text('Load more conversations')),
        ],
      ),
    );
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key, required this.api, required this.token, required this.conversationId,
    required this.sends, required this.onUnauthorized, this.onRead, this.onCompletion,
  });
  final MessagingApi api;
  final String token;
  final int conversationId;
  final MessageSendSession sends;
  final VoidCallback onUnauthorized;
  final VoidCallback? onRead;
  final Future<void> Function(int)? onCompletion;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final _messages = <int, ChatMessage>{};
  final _scroll = ScrollController();
  late final TextEditingController _input;
  ChatConversation? _chat;
  Timer? _timer;
  String? _error, _sendError;
  bool _loading = false, _polling = false, _older = false, _sending = false,
    _reading = false, _active = true, _canSend = false, _ready = false;
  int? _before;
  int _cursor = 0;
  PendingChatMessage? get _pending => widget.sends.pending(widget.conversationId);
  bool get _visible => mounted && _active && ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    _input = TextEditingController(text: _pending?.body ?? '');
    _scroll.addListener(_scheduleRead);
    WidgetsBinding.instance.addObserver(this);
    _initial();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_visible) _poll();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (_visible) _poll();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  void _merge(Iterable<ChatMessage> messages) {
    for (final m in messages) {
      _messages[m.id] = _messages[m.id]?.isRead == true ? m.asRead() : m;
    }
  }

  void _handle(AuthException error) {
    if (!mounted) return;
    if (error.statusCode == 401) {
      widget.onUnauthorized();
    } else {
      setState(() {
        _error = error.message;
        if (error.statusCode == 403 || error.statusCode == 404) _canSend = false;
      });
    }
  }

  Future<void> _initial() async {
    if (_loading) return;
    setState(() { _loading = true; _error = null; });
    try {
      final chat = await widget.api.getConversation(widget.token, widget.conversationId);
      final page = await widget.api.listMessages(widget.token, widget.conversationId);
      if (!mounted) return;
      setState(() {
        _chat = chat;
        _merge(page.messages);
        for (final m in page.messages) {
          if (m.id > _cursor) _cursor = m.id;
        }
        _before = page.nextBeforeId;
        _canSend = page.canSend;
        _ready = true;
      });
      _scheduleRead();
    } on AuthException catch (error) {
      _handle(error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _poll() async {
    if (!_ready || _polling || _loading || !_visible) return;
    _polling = true;
    try {
      for (var i = 0; i < 5; i++) {
        final page = await widget.api.listMessages(widget.token, widget.conversationId, afterId: _cursor);
        if (!mounted || !_visible) return;
        final next = page.nextAfterId ?? _cursor;
        if (next < _cursor || (page.hasMore && next == _cursor)) {
          throw const AuthException('Invalid message history cursor.');
        }
        setState(() {
          _merge(page.messages);
          _cursor = next;
          _canSend = page.canSend;
          _error = null;
        });
        if (!page.hasMore) break;
      }
      // Refresh recent outgoing read receipts without jumping the incremental cursor.
      final recent = await widget.api.listMessages(widget.token, widget.conversationId);
      if (!mounted || !_visible) return;
      setState(() {
        _merge(recent.messages.where((m) => m.id <= _cursor));
        _canSend = recent.canSend;
      });
      _scheduleRead();
    } on AuthException catch (error) {
      _handle(error);
    } finally {
      _polling = false;
    }
  }

  Future<void> _loadOlder() async {
    final cursor = _before;
    if (_older || cursor == null) return;
    setState(() => _older = true);
    try {
      final page = await widget.api.listMessages(widget.token, widget.conversationId, beforeId: cursor);
      if (!mounted) return;
      setState(() {
        _merge(page.messages);
        _before = page.nextBeforeId;
        _canSend = page.canSend;
      });
    } on AuthException catch (error) {
      _handle(error);
    } finally {
      if (mounted) setState(() => _older = false);
    }
  }

  void _scheduleRead() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_visible) _acknowledge();
    });
  }

  Future<void> _acknowledge() async {
    if (_reading || !_scroll.hasClients || _scroll.offset > 80 || !_visible) return;
    // Do not acknowledge a sent message beyond a potentially missing batch.
    final incoming = _messages.values.where((m) => !m.isMine && !m.isRead && m.id <= _cursor).toList();
    if (incoming.isEmpty) return;
    incoming.sort((a, b) => b.id.compareTo(a.id));
    final through = incoming.first.id;
    _reading = true;
    try {
      await widget.api.markRead(widget.token, widget.conversationId, through);
      if (!mounted) return;
      setState(() {
        for (final m in _messages.values.toList()) {
          if (!m.isMine && m.id <= through) _messages[m.id] = m.asRead();
        }
      });
      widget.onRead?.call();
    } on AuthException catch (error) {
      if (mounted && error.statusCode == 401) widget.onUnauthorized();
    } finally {
      _reading = false;
    }
  }

  Future<void> _openCompletion() async {
    final chat = _chat;
    if (chat == null || _sending) return;
    await widget.onCompletion?.call(chat.requestId);
    if (mounted) await _poll();
  }

  Future<void> _send() async {
    if (_sending || !_ready || (!_canSend && _pending == null)) return;
    final body = _input.text.trim();
    if (body.isEmpty || body.length > 4000) return;
    setState(() { _sending = true; _sendError = null; });
    try {
      final message = await widget.sends.send(widget.api, widget.token, widget.conversationId, body);
      if (!mounted) return;
      setState(() { _merge([message]); _input.clear(); });
      if (_scroll.hasClients) _scroll.jumpTo(0);
      await _poll();
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() {
          _sendError = error.message;
          if (error.statusCode == 403 || error.statusCode == 404) _canSend = false;
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sorted = _messages.values.toList()..sort((a, b) => b.id.compareTo(a.id));
    final pending = _pending;
    final canCompose = _ready && (_canSend || pending != null);
    return PopScope<void>(
      canPop: !_sending,
      child: Scaffold(
        appBar: AppBar(
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_chat?.peerName ?? 'Conversation', maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_chat != null) Text(_chat!.requestTitle, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: quranMuted, fontSize: 12)),
          ]),
          actions: [
            if (widget.onCompletion != null && _chat != null)
              IconButton(
                key: const Key('chat-lesson-status'),
                tooltip: 'Lesson status',
                onPressed: _sending ? null : _openCompletion,
                icon: const Icon(Icons.assignment_turned_in_outlined),
              ),
            IconButton(tooltip: 'Refresh chat', key: const Key('chat-refresh'),
              onPressed: _loading ? null : () { if (_ready) { _poll(); } else { _initial(); } },
              icon: const Icon(Icons.refresh)),
          ],
        ),
        body: SafeArea(
          child: Column(children: [
            if (_error != null)
              Padding(padding: const EdgeInsets.all(12),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            if (_ready && !_canSend)
              const Padding(padding: EdgeInsets.all(12),
                child: Text('This conversation is read-only.', style: TextStyle(color: quranMuted))),
            Expanded(
              child: _loading ? const Center(child: CircularProgressIndicator())
                : !_ready ? Center(child: OutlinedButton(onPressed: _initial, child: const Text('Try again')))
                : sorted.isEmpty
                  ? const Center(child: Text('No messages yet', style: TextStyle(color: quranMuted)))
                  : ListView.builder(
                    key: const Key('chat-history'), controller: _scroll, reverse: true,
                    padding: const EdgeInsets.all(16),
                    itemCount: sorted.length + (_before != null ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == sorted.length) {
                        return OutlinedButton(onPressed: _older ? null : _loadOlder,
                          child: Text(_older ? 'Loading…' : 'Load older messages'));
                      }
                      final m = sorted[index];
                      return Align(
                        alignment: m.isMine ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          key: ValueKey('chat-message-${m.id}'),
                          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .76),
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: m.isMine ? quranBlue : quranTint,
                            borderRadius: BorderRadius.circular(16)),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min, children: [
                              SelectableText(m.body, style: TextStyle(color: m.isMine ? Colors.white : quranInk)),
                              const SizedBox(height: 5),
                              Text('${_time(context, m.createdAt)}${m.isMine ? (m.isRead ? " · Read" : " · Sent") : ""}',
                                style: TextStyle(fontSize: 11, color: m.isMine ? Colors.white : quranMuted)),
                            ]),
                        ),
                      );
                    },
                  ),
            ),
            if (_sendError != null) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(_sendError!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            if (pending != null && !_sending)
              const Padding(padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text('Delivery was not confirmed. Retry the same message to avoid duplicates.',
                  style: TextStyle(color: quranMuted))),
            if (canCompose)
              Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: TextField(
                    key: const Key('chat-input'), controller: _input,
                    readOnly: _sending || pending != null, minLines: 1, maxLines: 4,
                    maxLength: 4000, onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(hintText: 'Write a message', counterText: ''),
                  )),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    key: const Key('chat-send'),
                    tooltip: pending != null ? 'Retry message' : 'Send message',
                    onPressed: _sending || _input.text.trim().isEmpty || _input.text.trim().length > 4000 ? null : _send,
                    icon: _sending ? const SizedBox(width: 18, height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Icon(pending != null ? Icons.refresh : Icons.send),
                  ),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}
