# Mobile learning requests

The mobile API reuses the existing bookings.Job and Proposal models.
Only the isolated mobile development settings enable this API for now.

## Setup

From backend/ with the Python 3.12 virtual environment active:

```sh
python manage.py check --settings=config.mobile_dev_settings
python manage.py migrate --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
python manage.py runserver 127.0.0.1:8000 --settings=config.mobile_dev_settings
```

This applies the existing bookings migrations to quranconnect_mobile_dev.
Do not run these development commands against the original web database.

## Request API

All endpoints require the mobile authentication token in the Authorization
header (Token scheme).

| Method | URL | Access |
| --- | --- | --- |
| GET | /api/v1/learning/requests/ | Students see their own requests; scholars see open requests from active, unbanned students |
| POST | /api/v1/learning/requests/ | Students only |
| GET | /api/v1/learning/requests/{id}/ | Same visibility rules as list |

List responses contain count, next, previous and results; page size is 20.
Requests include id, title, course, description, preferred_gender, budget,
schedule, duration, status, created_at and proposal_count. The student identity
and contact details are not exposed.

Example POST body (disposable development data):

```json
{
  "title": "Learn Quran recitation",
  "course": "Tajweed",
  "description": "I want help with correct pronunciation.",
  "preferred_gender": "Any",
  "start_time": "17:00",
  "end_time": "18:00",
  "budget_min": "10.00",
  "budget_max": "20.00"
}
```

Schedule is same-day 24-hour PKT, and budget is in USD, matching the web
application. Status is set to Open and the owner is derived from the
authenticated student account. The response is the serialized request (201).

## Proposal API

Unverified scholars may browse open learning requests, matching the web
listing behavior. Only verified scholars (both is_verified and approved
verification_status on TutorProfile) may submit proposals.

| Method | URL | Access |
| --- | --- | --- |
| GET | /api/v1/learning/requests/{id}/proposals/ | Owning student sees all submitted proposals; scholars see only their own |
| POST | /api/v1/learning/requests/{id}/proposals/ | Verified scholars, open requests from active, unbanned students only |
| GET | /api/v1/learning/proposals/ | Scholars see their own proposals, including those for no-longer-open requests |

Lists use the same pagination as requests. New proposals start Pending,
with the authenticated scholar and URL-selected request assigned by the
server. Duplicate applications return HTTP 409. Rates must be positive
USD amounts with at most two decimal places. Names are displayed without
private contact information. No rating is fabricated for mobile proposals.

Example proposal request:

```json
{
  "hourly_rate": "12.50",
  "proposal_text": "I can teach beginner Tajweed.",
  "availability": "Weekday evenings"
}
```

A successful submission returns HTTP 201 and the proposal. The request
remains Open and its proposal_count increases. Only the local development
settings enable these endpoints. Automated tests simulate verified scholars
in the temporary test database; real scholars must pass verification.

Scholar verification uploads, proposal awarding, wallets,
escrow and conversations are not implemented by these endpoints. Awarding
must preserve the existing web application's wallet and escrow requirements.

## Proposal notifications

Successful mobile proposal submissions create one unread notification for the
student who owns the learning request, in the same database transaction.
The mobile endpoints reuse the existing notifications app and are enabled in
the isolated mobile settings. Run its migrations using config.mobile_dev_settings.

| Method | URL | Access |
| --- | --- | --- |
| GET | /api/v1/notifications/ | Signed-in recipient only |
| POST | /api/v1/notifications/{id}/read/ | Signed-in recipient only; returns 204 |

The list includes count, next, previous, results and unread_count (across all
pages). Each item includes id, type, title, body, is_read, created_at and a
nullable request_id for linked proposal alerts. Reading is idempotent. No
existing proposals are backfilled; older notifications have no deep link.
This is an in-app inbox, not background or lock-screen push notifications.
