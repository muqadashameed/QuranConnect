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

The job and escrow states change to Closed and released. The student receives
a Lesson completed notification. The scholar receives two distinct unread
notifications: Project completed and Payment received. Each independently
readable notification links to the recipient's completion receipt. Both
scholar alerts identify the learning project, and the payment alert includes
the exact simulated USD amount.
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

The completion migrations add the notification type and the receipt table.
The follow-up migrations add a separate scholar project alert and upgrade
intact older mobile receipts: rename the original payment alert, preserve its
read status, and add the missing project-completed alert with the original
completion timestamp. Deleted or inconsistent alerts are not recreated.
This forward-only data migration does not create credits, modify wallet
balances, or infer new completion receipts from historical escrow records.

The wallet transaction history now resolves project titles from the owning
student's matched reservation or scholar's verified completion receipt.
Existing stored ledger notes and internal request IDs are deliberately
unchanged, since the completion endpoint verifies the original debit using
that reference. If an owned record cannot be confidently matched, history
uses a generic escrow label rather than exposing another user's project. Tests
include a PostgreSQL concurrent-confirmation check, using the separate Django
test database. The existing Flutter wallet and notification screens render these server-provided labels without additional dependencies.
