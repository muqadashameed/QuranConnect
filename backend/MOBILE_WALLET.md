# Mobile wallet (simulated funds only)

The mobile API reuses the existing payments Wallet, WalletTransaction and
EscrowRecord models. The original web settings, routes and database are
unchanged. The mobile development database is quranconnect_mobile_dev.

## Set up and test

From the backend folder with its virtual environment active:

```sh
python manage.py check --settings=config.mobile_dev_settings
python manage.py migrate --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api.test_wallet --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
```

The existing payments migrations create the wallet, ledger and escrow tables.
The mobile_api initial migration adds a separate test-deposit idempotency record.

## Authenticated endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| GET | /api/v1/wallet/ | Current user's USD balance, held/frozen escrow total and test funding capability |
| GET | /api/v1/wallet/transactions/?page=1 | Current user's paginated transaction history (20 per page) |
| POST | /api/v1/wallet/test-deposits/ | Student-only simulated credit |

Send the mobile authentication token using the Authorization header.
Example POST JSON:

```json
{
  "amount": "25.50",
  "request_id": "15cc9a4b-7f9b-4775-80f1-3e907fcda854"
}
```

The request ID belongs to one logical deposit: generate a new UUID for a new
deposit, reuse the old one for an ambiguous retry. Replaying the same amount and
ID returns the original transaction and the current wallet (200); a new deposit
returns 201. Reusing that ID with a different amount returns 409. The maximum
simulated credit is $1,000.00 per request. All amounts use decimal arithmetic.

The simulated deposit endpoint is enabled only by the explicit setting in the
isolated mobile development URL configuration. It never calls Stripe, handles
card details, charges money, or permits withdrawals. Students may credit their
test wallet; scholars can only view balances and transaction history.

Held balance is the sum of the user's held/frozen escrow records, not spendable
funds. Accepting a proposal now reserves one proposed hourly rate in escrow;
see [proposal award](MOBILE_AWARDS.md). The student can confirm a completed
lesson through [lesson completion](MOBILE_COMPLETION.md), releasing the reserved
amount to the scholar without another student charge. Refunds and withdrawals
are not implemented in the mobile API yet. Do not deploy these development endpoints
with real money.

## Mobile client

The student and scholar dashboard wallet screens use these endpoints. See the
[Flutter testing instructions](../mobile/README.md#testing-the-mobile-wallet).
