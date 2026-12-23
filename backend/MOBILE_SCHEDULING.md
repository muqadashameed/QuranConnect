# Mobile lesson scheduling and calendar

Scheduling extends the existing awarded learning-request flow. It is private to
its student and awarded scholar, and never changes wallet balances, escrow,
prices, proposal awards or the financial completion rules.

## Workflow

1. A verified scholar adds dated availability windows. Each is 15 minutes to
   8 hours, must be upcoming within the next 90 days, and cannot overlap another
   window of that scholar. At most 100 upcoming windows are allowed. Identical
   submissions return the existing window. Windows are not recurring.
2. Either participant of an active awarded request with a matching held escrow
   proposes a time (15–120 minutes) wholly within one availability window. One
   schedule is maintained for each request, with revision numbers to prevent
   stale changes. Pending times are not reserved.
3. The other participant accepts or rejects; the proposer may withdraw. The
   server checks availability, both accounts and overlapping confirmed lessons
   again at acceptance. Confirmed time ranges are half-open, so adjacent lessons
   are allowed. A single student or scholar cannot confirm overlapping lessons.
4. A reschedule requires mutual confirmation. The original booking remains
   confirmed until the replacement is accepted. Rejection or withdrawal keeps
   the original time. Expired proposals cannot be accepted; a new proposal can
   replace an expired one. In-progress lessons cannot be rescheduled. Past-due
   lessons can be rescheduled, but there is no automatic completion.
5. Either participant may cancel an initial proposal or a confirmed upcoming
   time. Cancelling the time does **not** cancel the award, issue a refund, or
   release funds. A new time can be proposed for the same active award. The
   scholar cannot delete a window containing an ongoing or future confirmed
   lesson before changing that reservation.
6. The existing completion process continues to release escrow according to its
   own rules. Successful completion marks a confirmed schedule completed and
   clears pending changes; an unconfirmed initial proposal becomes cancelled.
   Completion still works for requests without a schedule.

## Endpoints

All paths are under `/api/v1/scheduling/` and require existing mobile token
authentication. Use the learning request (job) ID in request paths. `GET` lists
use the same pagination as learning requests (`page`, `count`, `next`,
`previous`, `results`). Other accounts' schedules are never accessible.

| Method | Path | Purpose |
| --- | --- | --- |
| GET | `requests/` | Own awarded and closed requests, including unscheduled ones |
| GET | `requests/<id>/` | Own request and current schedule |
| GET | `requests/<id>/availability/` | Upcoming declared windows of the awarded scholar; not a guarantee that every time is free |
| POST | `availability/` | Scholar adds a window (201 created, 200 existing) |
| GET | `availability/` | Scholar's own upcoming windows |
| DELETE | `availability/<id>/` | Scholar removes own window (204) |
| POST | `requests/<id>/propose/` | Propose an initial time or replacement |
| POST | `requests/<id>/respond/` | Accept, reject, or withdraw |
| POST | `requests/<id>/cancel/` | Cancel active time before a confirmed start |
| GET | `lessons/` | Own calendar, ordered by start time |

Times must be ISO 8601 with a UTC offset (`Z` or e.g. `+05:00`), and are stored
as timezone-aware datetimes. Example values (choose future dates at runtime):

```json
{"starts_at":"2027-01-03T17:00:00+05:00","ends_at":"2027-01-03T17:30:00+05:00"}
```

For `propose/`, include the current `revision` (0 if no schedule exists):

```json
{"starts_at":"2027-01-03T17:00:00+05:00","ends_at":"2027-01-03T17:30:00+05:00","revision":0}
```

For `respond/`, send `{"decision":"accept","revision":1}` (or `reject` /
`withdraw`); for `cancel/`, send `{"revision":2}`. Use the latest revision from
server responses rather than hardcoded values. A stale revision or scheduling
conflict returns HTTP 409 and a machine-readable `code`; the app should refresh
before retrying. Invalid inputs return 400 and unauthorized attempts return 403
or 404 as appropriate.

Request and mutation responses include `request_id`, `request_title`,
`request_status`, `student_name`, `scholar_name`, `completed_at`, and `schedule`
(null when no schedule exists). The schedule has `id`, `request_id`, `status`,
`phase`, `starts_at`, `ends_at`, `duration_minutes`, `revision`, `updated_at`, and
`pending_proposal` (null or a proposed range with proposer role, reschedule and
expiration flags, and accept/reject/withdraw permissions). Status is `pending`,
`scheduled`, `cancelled`, or `completed`; confirmed schedule phase is `upcoming`,
`in_progress`, or `past_due`. During a pending reschedule the primary range stays
at its confirmed time. The calendar accepts optional paired `starts_at` and
`ends_at` filters (up to 366 days) and an optional `status` filter. The range
includes overlapping confirmed or proposed times.

## Notifications and reminders

Proposals, responses and cancellation create in-app notifications in the
existing notification system. Reminders are in-app only; run the command below
regularly (e.g. every five minutes in production) to notify both participants of
lessons starting in the next 30 minutes. Each confirmed interval is reminded
once; a confirmed reschedule resets reminder eligibility. The command defaults
to processing up to 200 due lessons per run; use `--limit` up to 1000. No periodic
job or push delivery is installed by this change.

```sh
python manage.py send_lesson_reminders --settings=config.mobile_dev_settings
```

## Development checks

```sh
python manage.py check --settings=config.mobile_dev_settings
python manage.py migrate --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api.test_scheduling --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
```

The concurrent confirmation test requires database row-lock support (PostgreSQL)
and is skipped on SQLite. The Flutter calendar, availability editor and lesson scheduling UI are documented
in [the mobile README](../mobile/README.md). Multiple lessons per award, recurring
availability, automatic meeting links and push notifications are not implemented.
