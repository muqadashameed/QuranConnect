# Mobile proposal award and escrow (development only)

This API connects the existing learning requests, proposals, notifications and
wallet models. It is enabled only in the isolated mobile development settings
with simulated funding enabled. No real payments or payment provider are used.

## API

`POST /api/v1/learning/requests/{request_id}/proposals/{proposal_id}/award/`

Authenticate with the student's mobile token. The student must own the request.
Send an empty JSON object. The backend determines the scholar and amount from
the selected proposal, not the request body.

The initial reservation follows the original QuranConnect web workflow: **one
proposed hourly rate**, in USD. It is not payment for an agreed multi-hour
course or a completed lesson.

On success (200):

- Student available balance decreases by the stored hourly rate.
- A debit ledger entry and held escrow record are created.
- The selected proposal and learning request become Awarded; other pending
  proposals become Rejected.
- The scholar receives an unread award notification and a conversation is
  created or reused for this request.
- The scholar's pending escrow increases, but available earnings do not change.

The response contains the updated `proposal`, `escrow` (ID, currency, locked
amount, state), `conversation_id`, student `wallet` summary and `replayed`.
A retry of the same successful active award returns 200 with `replayed: true`,
without another debit or notification.

Errors: 401 for missing/invalid authentication, 403 for non-student or disabled
simulated funding, 404 for a job or proposal outside the student's request,
409 for an invalid state, unavailable scholar, invalid stored hourly rate, or
insufficient balance. For insufficient funds the response includes
`code: "insufficient_funds"`; students can add simulated funds then retry.

The write operations share one database transaction. The job row lock
serializes mobile proposal submissions and awards, and the wallet row lock
prevents simultaneous mobile awards from overdrawing a student's wallet.
Any failure rolls back every write. The original web routes remain unchanged.

## Run tests

From the backend folder with its virtual environment active:

```sh
python manage.py check --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api.test_awards --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
```

No new database migrations are needed. The existing bookings, payments and
notifications tables are reused. All tests use Django's separate test database.

The Flutter acceptance UI uses this endpoint. The separate [lesson completion
API](MOBILE_COMPLETION.md) releases the reserved amount when the student confirms
a completed lesson. Refunds, disputes, real deposits and withdrawals remain out
of scope.
