import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/messaging/messaging_api.dart';

class FakeMessagingApi implements MessagingApi {
  FakeMessagingApi({this.hasChat = false, this.canSend = true});
  bool hasChat, canSend;
  bool loseNextResponse = false;
  final messages = <ChatMessage>[];
  final requestIds = <String>[];
  final sent = <String, ChatMessage>{};
  final readThrough = <int>[];
  final historyCursors = <int?>[];

  ChatConversation get conversation => ChatConversation(
    id: 7, requestId: 11, requestTitle: 'Learn Quran', requestStatus: canSend ? 'Awarded' : 'Closed',
    peerName: 'Test scholar', canSend: canSend,
    unreadCount: messages.where((m) => !m.isMine && !m.isRead).length,
    preview: messages.isEmpty ? null : messages.last.body,
    previewMine: messages.isNotEmpty && messages.last.isMine,
    previewTime: messages.isEmpty ? null : messages.last.createdAt,
  );

  @override
  Future<ConversationPage> listConversations(String token, {int page = 1}) async =>
    ConversationPage(hasChat ? [conversation] : [], hasChat ? conversation.unreadCount : 0, false);

  @override
  Future<ChatConversation> getConversation(String token, int id) async {
    if (!hasChat || id != 7) throw const AuthException('Not found', statusCode: 404);
    return conversation;
  }

  @override
  Future<ChatMessagePage> listMessages(String token, int id, {int? beforeId, int? afterId}) async {
    historyCursors.add(afterId);
    final candidates = messages.where((m) =>
      (beforeId == null || m.id < beforeId) && (afterId == null || m.id > afterId)).toList()
      ..sort((a, b) => afterId != null ? a.id.compareTo(b.id) : b.id.compareTo(a.id));
    final page = candidates.take(30).toList();
    return ChatMessagePage(page, candidates.length > 30, canSend,
      nextBeforeId: afterId == null && candidates.length > 30 ? page.last.id : null,
      nextAfterId: afterId == null ? null : page.isEmpty ? afterId : page.last.id);
  }

  @override
  Future<ChatMessage> sendMessage(String token, int id, {required String body, required String requestId}) async {
    requestIds.add(requestId);
    final prior = sent[requestId];
    if (prior != null) return prior;
    if (!canSend) throw const AuthException('Closed', statusCode: 403);
    final message = ChatMessage(id: messages.isEmpty ? 1 : messages.last.id + 1, body: body,
      isMine: true, isRead: false, createdAt: DateTime.utc(2026, 12, 20));
    messages.add(message);
    sent[requestId] = message;
    if (loseNextResponse) {
      loseNextResponse = false;
      throw const AuthException('Connection lost');
    }
    return message;
  }

  @override
  Future<void> markRead(String token, int id, int throughId) async {
    readThrough.add(throughId);
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (!m.isMine && m.id <= throughId) messages[i] = m.asRead();
    }
  }
}
