import 'dart:math';

import '../api/json_api_client.dart';

class ChatConversation {
  const ChatConversation({
    required this.id, required this.requestId, required this.requestTitle,
    required this.requestStatus, required this.peerName, required this.canSend,
    required this.unreadCount, this.preview, this.previewMine = false, this.previewTime,
  });

  factory ChatConversation.fromJson(Map<String, dynamic> json) {
    final last = json['last_message'] as Map<String, dynamic>?;
    return ChatConversation(
      id: json['id'] as int, requestId: json['request_id'] as int,
      requestTitle: json['request_title'] as String,
      requestStatus: json['request_status'] as String,
      peerName: json['peer_name'] as String, canSend: json['can_send'] as bool,
      unreadCount: json['unread_count'] as int,
      preview: last?['body_preview'] as String?,
      previewMine: last?['is_mine'] as bool? ?? false,
      previewTime: last == null ? null : DateTime.parse(last['created_at'] as String),
    );
  }

  final int id, requestId, unreadCount;
  final String requestTitle, requestStatus, peerName;
  final bool canSend, previewMine;
  final String? preview;
  final DateTime? previewTime;
}

class ConversationPage {
  const ConversationPage(this.conversations, this.unreadCount, this.hasNext);
  final List<ChatConversation> conversations;
  final int unreadCount;
  final bool hasNext;
}

class ChatMessage {
  const ChatMessage({
    required this.id, required this.body, required this.isMine,
    required this.isRead, required this.createdAt,
  });
  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
    id: json['id'] as int, body: json['body'] as String,
    isMine: json['is_mine'] as bool, isRead: json['is_read'] as bool,
    createdAt: DateTime.parse(json['created_at'] as String),
  );
  final int id;
  final String body;
  final bool isMine, isRead;
  final DateTime createdAt;
  ChatMessage asRead() => ChatMessage(id: id, body: body, isMine: isMine,
    isRead: true, createdAt: createdAt);
}

class ChatMessagePage {
  const ChatMessagePage(this.messages, this.hasMore, this.canSend, {
    this.nextBeforeId, this.nextAfterId,
  });
  final List<ChatMessage> messages;
  final bool hasMore, canSend;
  final int? nextBeforeId, nextAfterId;
}

abstract interface class MessagingApi {
  Future<ConversationPage> listConversations(String token, {int page = 1});
  Future<ChatConversation> getConversation(String token, int id);
  Future<ChatMessagePage> listMessages(String token, int id, {int? beforeId, int? afterId});
  Future<ChatMessage> sendMessage(String token, int id, {required String body, required String requestId});
  Future<void> markRead(String token, int id, int throughId);
}

class DjangoMessagingApi implements MessagingApi {
  const DjangoMessagingApi({this.baseUrl, this.transport = JsonApiClient.ioTransport});
  final String? baseUrl;
  final AuthTransport transport;
  JsonApiClient get _client => JsonApiClient(baseUrl: baseUrl, transport: transport);
  static const _path = '../messaging/conversations/';

  T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on TypeError {
      throw const AuthException('Invalid messaging response.');
    } on FormatException {
      throw const AuthException('Invalid messaging response.');
    }
  }

  @override
  Future<ConversationPage> listConversations(String token, {int page = 1}) async {
    final json = await _client.request('GET', '$_path?page=$page', expectedStatus: 200, token: token);
    return _parse(() => ConversationPage(
      (json['results'] as List).map((item) => ChatConversation.fromJson(item as Map<String, dynamic>)).toList(),
      json['unread_count'] as int, json['next'] != null,
    ));
  }

  @override
  Future<ChatConversation> getConversation(String token, int id) async {
    final json = await _client.request('GET', '$_path$id/', expectedStatus: 200, token: token);
    final result = _parse(() => ChatConversation.fromJson(json));
    if (result.id != id) throw const AuthException('Invalid conversation response.');
    return result;
  }

  @override
  Future<ChatMessagePage> listMessages(String token, int id, {int? beforeId, int? afterId}) async {
    if (beforeId != null && afterId != null) {
      throw ArgumentError('Only one message cursor may be supplied.');
    }
    final query = beforeId != null ? '?before_id=$beforeId' : afterId != null ? '?after_id=$afterId' : '';
    final json = await _client.request('GET', '$_path$id/messages/$query', expectedStatus: 200, token: token);
    return _parse(() => ChatMessagePage(
      (json['results'] as List).map((item) => ChatMessage.fromJson(item as Map<String, dynamic>)).toList(),
      json['has_more'] as bool, json['can_send'] as bool,
      nextBeforeId: json['next_before_id'] as int?,
      nextAfterId: json['next_after_id'] as int?,
    ));
  }

  @override
  Future<ChatMessage> sendMessage(String token, int id, {required String body, required String requestId}) async {
    final json = await _client.request('POST', '$_path$id/messages/', expectedStatus: 201,
      additionalExpectedStatuses: const {200}, token: token,
      data: {'body': body, 'request_id': requestId});
    final result = _parse(() => ChatMessage.fromJson(json['message'] as Map<String, dynamic>));
    if (!result.isMine || result.body != body.trim()) {
      throw const AuthException('Invalid sent message response.');
    }
    return result;
  }

  @override
  Future<void> markRead(String token, int id, int throughId) async {
    await _client.request('POST', '$_path$id/read/', expectedStatus: 204, token: token,
      data: {'through_id': '$throughId'});
  }
}

String newMessageRequestId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final h = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class PendingChatMessage {
  PendingChatMessage(this.body, this.requestId);
  final String body, requestId;
  bool busy = false;
  bool uncertain = false;
}

/// Keep the same logical message ID after an ambiguous response, even when
/// navigating away from a conversation in the current authenticated session.
class MessageSendSession {
  final Map<int, PendingChatMessage> _pending = {};
  PendingChatMessage? pending(int conversationId) => _pending[conversationId];

  Future<ChatMessage> send(MessagingApi api, String token, int id, String body) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty || trimmed.length > 4000) {
      throw const AuthException('Enter a message of 1–4000 characters.');
    }
    final item = _pending.putIfAbsent(id, () => PendingChatMessage(trimmed, newMessageRequestId()));
    if (item.body != trimmed || item.busy) {
      throw const AuthException('Retry the pending message before sending another.');
    }
    item.busy = true;
    try {
      final result = await api.sendMessage(token, id, body: item.body, requestId: item.requestId);
      _pending.remove(id);
      return result;
    } on AuthException catch (error) {
      if (!item.uncertain && const {400, 403, 404, 409}.contains(error.statusCode)) {
        _pending.remove(id);
      } else {
        item.uncertain = true;
      }
      rethrow;
    } finally {
      item.busy = false;
    }
  }
}
