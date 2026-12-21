# Mobile scholar ratings and reviews

The mobile review is tied to a verified MobileLessonCompletion receipt.
The original web Review model is preserved unchanged. Its older ratings
are not imported into mobile scores because they do not establish which
completed lesson was reviewed.

## Eligibility and integrity

- Only the student who owns the request can submit a review.
- The job must be closed, the escrow released, and the existing mobile
  completion receipt must pass the same checks as the completion endpoint
  (including the original reservation and awarded scholar).
- One review per completion is enforced by the database and the existing
  job-first transaction lock. Multiple genuinely completed projects with
  the same scholar may each be reviewed.
- The rating is an integer from 1 to 5; a written comment is optional,
  trimmed, and limited to 1000 characters. Do not include private contact
  details or credentials in feedback.
- Submitting the same normalized rating/comment after a lost response
  returns the existing review. A different second submission returns 409.
  Editing/deleting a review is not included in this milestone.
- A successful review creates one scholar notification in the same
  transaction, linked to the completed project. Neither sending feedback
  nor retrying it affects simulated balances or escrow.
- The scholar's average is calculated from actual valid completion-linked
  reviews (arithmetic mean, 2 decimal places, half-up rounding). There is
  no fabricated initial 5-star rating; an unrated scholar has a null
  average and count 0.

## Authenticated API

Use the existing mobile token in the Authorization header.

| Method | Endpoint | Purpose |
| --- | --- | --- |
| GET | /api/v1/learning/requests/{id}/review/ | Owning student or selected scholar views review status |
| POST | /api/v1/learning/requests/{id}/review/ | Owning student submits review |
| GET | /api/v1/reviews/received/?page=1 | Signed-in scholar's received reviews and overall rating |

POST JSON:

```json
{"rating": 5, "comment": "Clear and helpful Tajweed lesson."}
```

Request review responses include request_id, request_title, scholar_name,
can_review, blocker_code, blocker_message, review (null when absent),
rating_summary, and replayed. A review includes id, request_id,
request_title, reviewer_name, rating, comment, and created_at. HTTP 201
means a new submission; 200 means an identical saved review was replayed.
A pre-completion preview is read-only. An open/unawarded or inconsistent
request may return 409 from the existing completion checks.

The received list uses the usual count/next/previous/results pagination,
with 20 reviews per page and rating_summary for all valid reviews, not
just the current page. Only the selected scholar can view their received
feedback. The new review alert uses type "review" and a recipient-scoped
request_id. The existing mobile app can display its text; the dedicated
review form, review inbox and notification deep link are the next Flutter
milestone. Public scholar search/rating filters are not yet implemented.

## Local development

Use the isolated quranconnect_mobile_dev database. Stop the local server,
pull the mobile-app branch, then run from backend with .venv activated:

```sh
python manage.py check --settings=config.mobile_dev_settings
python manage.py migrate --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api.test_reviews --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
```

Migrations add the completion-linked review table, a rating range
constraint, and the review notification type. They create no reviews or
payments for existing lessons. Already completed valid projects simply
become eligible for voluntary review submission. Tests cover authentication,
participant scope, verified completion eligibility, validation, idempotency,
database constraints, rating aggregates, pagination, notification ownership,
rollback, and concurrent submissions.
