import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/messaging/messaging_api.dart';
import 'package:quranconnect/screens/messaging.dart';

import 'fakes/fake_messaging_api.dart';

ChatMessage incoming(int id, String body) => ChatMessage(
  id: id, body: body, isMine: false, isRead: false, createdAt: DateTime.utc(2026, 12, 20));

Future<void> openChat(WidgetTester tester, FakeMessagingApi api, MessageSendSession sends) async {
  await tester.pumpWidget(MaterialApp(home: ChatScreen(
    api: api, token: 'session', conversationId: 7, sends: sends,
    onUnauthorized: () => fail('Unexpected sign-out'),
  )));
  await tester.pumpAndSettle();
}

Future<void> closeScreen(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Inbox displays empty state until a proposal is accepted', (tester) async {
    final api = FakeMessagingApi();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ConversationInbox(
      api: api, token: 'session', onUnauthorized: () => fail('Unexpected sign-out'),
      onUnreadChanged: (_) {}, onOpenConversation: (_) async {},
    ))));
    await tester.pumpAndSettle();
    expect(find.text('No conversations yet'), findsOneWidget);
    await closeScreen(tester);
  });

  testWidgets('Inbox opens the selected chat without marking messages read', (tester) async {
    final api = FakeMessagingApi(hasChat: true)..messages.add(incoming(1, 'Salaam'));
    int? opened;
    int? unread;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ConversationInbox(
      api: api, token: 'session', onUnauthorized: () => fail('Unexpected sign-out'),
      onUnreadChanged: (count) => unread = count, onOpenConversation: (id) async { opened = id; },
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Test scholar'), findsOneWidget);
    expect(unread, 1);
    await tester.tap(find.byKey(const Key('conversation-7')));
    await tester.pumpAndSettle();
    expect(opened, 7);
    expect(api.readThrough, isEmpty);
    await closeScreen(tester);
  });

  testWidgets('Chat acknowledges received messages and sends text', (tester) async {
    final api = FakeMessagingApi(hasChat: true)..messages.add(incoming(1, 'Salaam'));
    await openChat(tester, api, MessageSendSession());
    expect(find.byKey(const Key('chat-message-1')), findsOneWidget);
    expect(api.readThrough, [1]);
    final sendButton = find.byKey(const Key('chat-send'));
    expect(tester.widget<IconButton>(sendButton).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('chat-input')), 'Hello');
    // onChanged schedules a rebuild; the previously rendered button is disabled.
    await tester.pump();
    expect(tester.widget<IconButton>(sendButton).onPressed, isNotNull);
    await tester.tap(sendButton);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-message-2')), findsOneWidget);
    expect(api.messages.last.body, 'Hello');
    expect(api.readThrough, [1]);
    await closeScreen(tester);
  });

  testWidgets('Retry keeps one logical message after a lost response', (tester) async {
    final api = FakeMessagingApi(hasChat: true)..loseNextResponse = true;
    await openChat(tester, api, MessageSendSession());
    final sendButton = find.byKey(const Key('chat-send'));
    expect(tester.widget<IconButton>(sendButton).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('chat-input')), 'Hello');
    // onChanged schedules a rebuild; the previously rendered button is disabled.
    await tester.pump();
    expect(tester.widget<IconButton>(sendButton).onPressed, isNotNull);
    await tester.tap(sendButton);
    await tester.pumpAndSettle();
    expect(find.text('Delivery was not confirmed. Retry the same message to avoid duplicates.'), findsOneWidget);
    expect(api.messages, hasLength(1));
    expect(api.requestIds, hasLength(1));
    expect(tester.widget<IconButton>(sendButton).onPressed, isNotNull);
    await tester.tap(sendButton);
    await tester.pumpAndSettle();
    expect(api.messages, hasLength(1));
    expect(api.requestIds, hasLength(2));
    expect(api.requestIds.toSet(), hasLength(1));
    expect(find.byKey(const Key('chat-message-1')), findsOneWidget);
    await closeScreen(tester);
  });

  testWidgets('Closed chat retains history without a composer', (tester) async {
    final api = FakeMessagingApi(hasChat: true, canSend: false)..messages.add(incoming(1, 'Salaam'));
    await openChat(tester, api, MessageSendSession());
    expect(find.byKey(const Key('chat-message-1')), findsOneWidget);
    expect(find.text('This conversation is read-only.'), findsOneWidget);
    expect(find.byKey(const Key('chat-input')), findsNothing);
    await closeScreen(tester);
  });

  testWidgets('Foreground polls for new messages and acknowledges them', (tester) async {
    final api = FakeMessagingApi(hasChat: true)..messages.add(incoming(1, 'Salaam'));
    await openChat(tester, api, MessageSendSession());
    api.messages.add(incoming(2, 'New message'));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-message-2')), findsOneWidget);
    expect(api.historyCursors, contains(1));
    expect(api.readThrough, contains(2));
    await closeScreen(tester);
  });
}
