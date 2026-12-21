# Mobile scholar discovery and recommendations

The mobile directory is read-only and restricted to authenticated students.
It uses existing tutor profiles and the mobile lesson-review eligibility scope.
No model, migration, external AI service or dependency is introduced.

## Endpoints

| Method | Path | Description |
| --- | --- | --- |
| GET | /api/v1/scholars/ | Paginated approved scholar directory |
| GET | /api/v1/scholars/<user_id>/ | Professional profile and current rating summary |

The directory is sorted by highest rounded rating, then review count, then
name and ID. Unrated scholars are included after rated scholars. The page
size is 20. Pagination uses the existing count/next/previous/results shape.

Optional query parameters can be combined:

- `search`: case-insensitive name search; multiple words must each match.
- `subject`: case-insensitive substring in the submitted subjects text.
- `qualification`: case-insensitive substring in the higher qualification.
- `gender`: male, female or other.
- `min_rating`: 1.00–5.00, inclusive, based on the displayed rounded average.
  Unrated scholars do not match a minimum-rating filter.
- `request_id`: a student's own open learning request. Applies the course
  as a subject-text match and respects its male/female/any preference.
  Additional explicit filters further restrict these results.
- `page`: positive page number.

The list includes `matched_request` (null for general browsing) with only
the authenticated student's request ID, title, course and gender preference.
Other students' requests, non-open requests and undiscoverable scholar
profiles return 404 instead of disclosing their existence.

Each scholar entry includes the user ID, display name, subjects, qualification,
institute, teaching experience, gender, verified status and a rating summary.
The summary uses the same valid completion-linked review scope as the
existing review API. Only actual reviews affect the count and average.
No default rating is invented, and private student review text, student names,
project titles, email addresses, verification files and staff review notes
are not included. Existing reviews remain visible only to their participants.

Recommendations are deterministic matches of existing professional profile
text, not AI predictions. They do not claim that a scholar is available,
has agreed to teach, or meets the budget or schedule. The existing web
proposal recommendation scorer, marketplace and payment flow remain unchanged.

## Development tests

From the isolated backend virtual environment:

```sh
python manage.py check --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api.test_scholars --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
```

The tests cover authentication/role checks, approved active accounts, private
field exclusions, search, filters, owned open-request matching, pagination,
verification revocation, verified review summaries and invalid review receipts.
