# Mobile student-scholar messaging

The mobile API reuses the existing bookings Conversation and Message tables.
It introduces only a mobile send-idempotency record with a private link to the
recipient's in-app notification. The original web routes and database are
unchanged.

## Access and behavior

A mobile chat becomes available after a student's request is awarded to a
scholar. Only that student and the selected scholar can read or send messages.
Pre-award and unrelated conversations are not exposed. Closed requests retain
read-only history. New messages are disabled if either participant becomes
unavailable for mobile access.

Existing proposals may already have conversations created by the award API.
No new conversation creation endpoint is required. Message history must not
be marked as read merely because the inbox or history was fetched.

Text messages are limited to 4,000 characters. No attachments, voice/video
calls, typing indicators, WebSocket or background device push are configured.
A later Flutter implementation can poll the incremental history API while
the chat is open and periodically refresh the inbox.

## Endpoints

All endpoints require the mobile authentication token in the Authorization
header.

| Method | Path | Purpose |
| --- | --- | --- |
| GET | /api/v1/messaging/conversations/?page=1 | Recipient-scoped inbox, 20 per page, global unread count |
| GET | /api/v1/messaging/conversations/{id}/ | Current chat information and whether sending is allowed |
| GET | /api/v1/messaging/conversations/{id}/messages/ | 30 newest messages, descending by ID |
| GET | /api/v1/messaging/conversations/{id}/messages/?before_id={id} | Older messages, descending by ID |
| GET | /api/v1/messaging/conversations/{id}/messages/?after_id={id} | New messages, ascending by ID |
| POST | /api/v1/messaging/conversations/{id}/messages/ | Send a text message |
| POST | /api/v1/messaging/conversations/{id}/read/ | Mark received messages through the supplied message ID as read |

The inbox includes the request ID, title and status, display name of the other
participant, last message preview (or null), unread count, and can_send flag.
Only conversation participants can access these data.

History returns results, has_more, next_before_id for loading older messages,
next_after_id for incremental polling, and can_send. Use only numeric cursors
from the API; never follow an externally supplied URL. For initial polling use
the highest ID already displayed, or 0 if the chat is empty. If incremental
history returns has_more, request the next batch with next_after_id. Keep the
newest cursor separate when loading older messages. Refresh recent messages to
observe changes to their read receipts.

Message results contain id, body, is_mine, is_read and created_at. The server
determines the sender and recipient; supplied sender or conversation fields do
not change ownership.

## Send and retry

Example JSON:

```json
{
  "body": "Assalamu alaikum! When can we start?",
  "request_id": "3488b467-e4b0-4e16-be1a-e94d6e94d7eb"
}
```

Generate a UUID for each new logical message. A successful send returns 201
with message and replayed: false. A retry of the same text (after trimming)
and UUID in the same conversation by the same sender returns 200 with the
original message and replayed: true. Changing the text for a used UUID returns
409. Reuse the original UUID after ambiguous network errors; do not automatically
send a new logical message. A closed chat permits replay of a previous successful
send, but rejects new sends with 403.

Message creation, idempotency record and recipient notification occur in one
transaction. The notification does not contain the private message body. The
notification API includes a conversation_id link for newly created mobile
message alerts only when the recipient is still a conversation participant.

## Read receipts

Example request:

```json
{"through_id": 123}
```

Send the newest displayed message ID after the user opens/reads the chat. This
acknowledges all incoming messages through that ID, but not newer messages or
the caller's own outgoing messages. It also marks their linked mobile message
alerts read. The endpoint returns 204 and is idempotent; foreign message IDs
are rejected. Reading a notification by itself does not mark message history
read.

## Local development

From the backend directory, activate its virtual environment and run:

```sh
python manage.py check --settings=config.mobile_dev_settings
python manage.py migrate --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api.test_messaging --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
```

The new mobile_api migration adds only the send-idempotency table and its
relations. It uses quranconnect_mobile_dev, not the original web database.
The Flutter Messages tab is still a preview until the next milestone.
