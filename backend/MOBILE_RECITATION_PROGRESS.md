# Mobile recitation history and student progress

This feature extends the existing opt-in recitation wording analyzer.
It is not a Tajweed or pronunciation-quality assessment. The database stores
only minimal, explicitly saved student practice summaries; no recording,
recognized transcript, external provider response, or audio file is retained.
Expected words needing review come from the selected canonical Quran index,
not from the student's recognized text.

## Development setup

In the mobile backend virtual environment:

    python manage.py check --settings=config.mobile_dev_settings
    python manage.py migrate --settings=config.mobile_dev_settings
    python manage.py test apps.mobile_api.test_recitation_progress --settings=config.mobile_dev_settings
    python manage.py test apps.mobile_api --settings=config.mobile_dev_settings

Migration mobile_api.0007 creates a new isolated student history table.
The existing speech detector, AI tutor, scholar accounts, and simulated wallet
are unchanged. No new package or model download is needed. Existing recordings
and earlier recitation results are not backfilled.

## API flow

All paths below are relative to /api/v1/recitation/. Use the current mobile
token authentication and JSON for history requests.

1. Use analyze/ (manual) or detect/ then confirm/ (automatic, including manual
   verse selection after a failed match), exactly as before. Detection alone
   does not score or save anything. A completed, scored result for a student
   now optionally contains a nonempty `history_token` alongside the original
   result fields. Unscored, unavailable or rejected recordings do not get a
   history token. Tutor responses and already-issued legacy detection tokens
   do not get a history token.
2. Explain the save behavior to the learner and let the learner choose whether
   to save the summary. The updated Flutter app offers **Save to practice history** after a scored
   result. Earlier clients continue to work without saving anything.
3. POST history/ with JSON `{"history_token":"<token from scored result>"}`.
   The token is bound to the requesting student and expires 15 minutes after
   issuance. It is signed, not encrypted: do not log or store it outside the
   active session. It contains only the canonical reference, word match, counts,
   expected review words, practice time, workflow and attempt UUID. Client
   supplied scores/user IDs are ignored. Invalid, expired or cross-account
   tokens return 400. Students only; tutor accounts receive 403.
4. First save returns 201 and `{"attempt": {...}}`. Retrying the same result
   returns 200 with the same record. A recording detected once and confirmed
   repeatedly has a stable attempt UUID, so saving repeated confirmations does
   not inflate progress. If the same recording was already saved with a
   different verse/result, save returns 409. Analyze a new recording for a
   new attempt. Manual re-analysis also creates a new logical attempt.

## Endpoints

- GET history/?limit=20&offset=0&surah=1: newest practice first, with optional
  Surah filter (omit to include all); limit 1–100. Response includes `count`,
  `limit`, `offset`, and `attempts`. Each attempt has `id` (UUID),
  `source` (manual or automatic), `surah`, `ayah`, `end_ayah` (inclusive;
  same as ayah for a single verse), `reference`, `word_match_percent`,
  `correct_count`, `different_count`, `missing_count`, `extra_count`,
  `review_words` (canonical word, missing_count, different_count),
  `practiced_at`, and `saved_at`. No index access or provider call is needed.
- DELETE history/<id>/: hard-delete the student's own saved summary (204);
  nonexistent or another student's ID returns 404. Progress is computed from
  remaining history. Deleting the account also cascades to saved history.
  An unexpired token can be used to deliberately save the deleted result again;
  Flutter should discard the active save token when deleting that result.
- GET progress/?timezone=Asia/Karachi: time zone is a valid IANA identifier,
  default UTC. Response has `timezone`, `as_of` (local date),
  `total_attempts`, `distinct_ayahs`, `average_word_match_percent`,
  `best_word_match_percent`, `last_practiced_at`, `current_streak_days`,
  `longest_streak_days`, `weekly` (seven local calendar days oldest first;
  each date, attempts, average_word_match_percent), and
  `review_words_last_30_days` (up to ten canonical expected words with
  missing/different counts). Metrics come only from explicitly saved attempts.
  Empty averages and best/last scores are null, not zero. The current streak
  includes yesterday if the student has not yet saved a practice today; a
  missed full day resets it. Average is the unweighted mean of saved attempt
  scores rounded to one decimal. Distinct ayahs count referenced verse coverage,
  de-duplicating repeat and overlapping ranges; this is not a memorization or
  mastery metric. Review words are grouped by indexed spelling and describe
  recognition differences, not verified pronunciation errors.

History, progress and deletion are student-scoped and share a 60/minute
throttle. Audio upload rate limits and consent for Groq are unchanged.
No persistent data is created by fetching a verse, replaying the reference,
recording silence, detecting a candidate, or analyzing without choosing save.
