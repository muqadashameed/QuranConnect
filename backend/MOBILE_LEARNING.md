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

Unverified scholars may browse open learning requests, matching the web
listing behavior. Proposal submission, scholar verification uploads,
award, notifications, payments and conversations are not implemented by
these endpoints. Never treat browse access as permission to submit proposals.
