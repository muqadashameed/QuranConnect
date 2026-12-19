# Mobile scholar verification (local development)

The mobile verification flow uses the existing TutorProfile model and the
isolated `quranconnect_mobile_dev` database. Only scholars can submit:

- Higher qualification, institute, teaching experience (0–80 years), and
  optional subjects.
- A qualification certificate (PDF, JPEG, or PNG).
- An identity image (JPEG or PNG), corresponding to the original CNIC field.

**Use fabricated test documents with no real personal information.** Local HTTP
and development settings are not suitable for real identity documents. Files
have randomized server-generated names and are stored in
`backend/.mobile-private-media/`, excluded from Git with private file/directory
permissions. No public media route is registered. A document can be downloaded
only by staff with the change_tutorprofile permission, as an attachment. File
type, size (5 MiB each), image dimensions and basic content checks are enforced.
PDF signature checks do not establish document authenticity or malware safety;
production needs HTTPS, authenticated private storage, scanning, retention
rules and operational review controls before collecting real documents.

## API

| Method | URL | Behavior |
| --- | --- | --- |
| GET | /api/v1/verification/ | Own verification details, status and whether submission is allowed |
| POST | /api/v1/verification/ | Authenticated scholar multipart submission; requires both documents |

Use multipart parts `higher_qualification`, `institute_name`,
`teaching_experience`, optional `subjects`, `certification`, and
`cnic_image`. The server ignores caller-supplied owner and approval fields.
A successful submission returns 201 and changes status to pending. Pending and
approved submissions cannot be overwritten (409). Rejected scholars can submit
again; the latest feedback and reviewed-by fields are reset and the replaced
mobile files are removed after commit.

## Admin review

1. Run the isolated migrations:
   `python manage.py migrate --settings=config.mobile_dev_settings`.
2. Create a local reviewer:
   `python manage.py createsuperuser --settings=config.mobile_dev_settings`.
3. Run `python manage.py runserver 127.0.0.1:8000 --settings=config.mobile_dev_settings`.
4. Open `http://127.0.0.1:8000/admin/` on the Mac and sign in with the new
   reviewer. Select Tutor profiles and review a pending submission.
5. Download and inspect the documents. Approve or reject with feedback.
   Rejection requires a reason; approval requires both documents to exist.

Approval updates both verification flags and stores reviewer and review time,
unlocks proposal submission and creates an unread verification notification.
Rejection keeps proposal submission blocked and allows a fresh submission.
The admin site deliberately exposes only mobile-submitted profiles, not general
user management. The old manually approved demo account is not a new submission.
Use a new disposable scholar to test. The original web URL configuration
and original database remain outside this mobile admin workflow.

The Flutter client now connects this API through the scholar verification screen.
See [mobile testing instructions](../mobile/README.md#testing-scholar-verification).
Use the API tests for the backend review flow.
