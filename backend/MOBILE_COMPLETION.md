# Mobile lesson completion and simulated escrow release

A student may close their awarded learning request after the agreed lesson has
finished. The mobile development API transfers the **existing reserved hourly
rate** to the selected scholar, not an arbitrary amount or a new charge.
This is a single completion per awarded request, not a multi-session scheduler,
real-money payment, withdrawal, refund, or dispute resolution system.

## API

Authenticate with the existing mobile token.

| Method | Endpoint | Purpose |
| --- | --- | --- |
| GET | /api/v1/learning/requests/{id}/completion/ | Preview completion and escrow state |
| POST | /api/v1/learning/requests/{id}/completion/ | Confirm completion and release simulated funds |

The owning student and selected scholar may view an awarded/closed request's
completion state. Only the owning student can confirm. Send an empty JSON
object for confirmation; no amount, recipient, or status is taken from the
client.

Both responses return request ID, title, status, scholar display name, escrow
(ID, currency, locked amount, state), can_complete, blocker_code,
blocker_message, completed_at, the **caller's own** wallet summary and replayed.
A successful write returns HTTP 200, including replays of an existing verified
completion receipt. The scholar's available balance increases by the reserved
amount, both held balances decrease, and the student's available balance is
unchanged. The original award debit remains the sole student charge.

The job and escrow states change to Closed and released. Both participants
receive an unread completion notification with a recipient-scoped request link.
The existing conversation remains readable but cannot accept new messages.

## Integrity and restrictions

- Serialized job, escrow and scholar-wallet writes in a single transaction.
- Exactly one matching awarded proposal, escrow and original mobile award debit
  are required; inconsistent data needs review.
- Frozen, refunded, already released or missing escrow cannot be paid again.
- A durable one-per-job receipt links the scholar credit and notifications.
  Retries after a lost response return that receipt, without duplicate credits.
- If the scholar's wallet cannot accept the amount or any write fails, all writes
  roll back.
- The endpoint that moves funds is enabled only in isolated mobile development
  settings with simulated deposits allowed. No real payment provider is invoked.

## Local development and tests

Use `quranconnect_mobile_dev`, not the original web database. Stop the local
server before pulling and migrating, then from backend with the venv active:

```sh
python manage.py check --settings=config.mobile_dev_settings
python manage.py migrate --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api.test_completion --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
```

The two migrations add the notification type and the completion receipt table.
They do not modify old wallet balances or backfill completed lessons. Tests
include a PostgreSQL concurrent-confirmation check, using the separate Django
test database. Flutter completion controls are a separate milestone.
