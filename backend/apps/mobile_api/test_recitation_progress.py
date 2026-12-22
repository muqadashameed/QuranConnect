from datetime import datetime, timedelta, timezone as utc
from unittest.mock import patch
from uuid import uuid4
from zoneinfo import ZoneInfo

from django.contrib.auth import get_user_model
from django.core import signing
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.db import IntegrityError, transaction
from django.utils import timezone
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from .models import MobileRecitationAttempt
from .recitation_progress import HISTORY_SALT, progress_summary, with_history_token
from .recitation_service import InvalidRecording, RecitationUnavailable, result_from_transcript
from .test_recitation_service import VERSE

ROOT = "/api/v1/recitation/"
VIEW = "apps.mobile_api.recitation_views"
SERVICE = "apps.mobile_api.recitation_service"
PROGRESS = "apps.mobile_api.recitation_progress"

# Text fixtures are synthetic; real Quran source lookup is covered by the
# existing recitation tests. The score must always come from word alignment.
SECOND = {**VERSE, "ayah": 2, "reference": "Quran 2:2", "arabic": "نور قلم"}


class RecitationProgressTests(APITestCase):
    def setUp(self):
        cache.clear()
        users = get_user_model()
        self.student = users.objects.create_user(username="progress_student", role="student")
        self.other = users.objects.create_user(username="progress_other", role="student")
        self.tutor = users.objects.create_user(username="progress_tutor", role="tutor")
        self.tokens = {user.pk: Token.objects.create(user=user).key
                       for user in (self.student, self.other, self.tutor)}
        self.login(self.student)

    def login(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")

    def upload(self, endpoint="analyze/", **kwargs):
        payload = {"consent": "true", "audio_file": SimpleUploadedFile("private.wav", b"mock audio")}
        if endpoint == "analyze/":
            payload.update(surah=VERSE["surah"], ayah=VERSE["ayah"])
        payload.update(kwargs)
        return self.client.post(ROOT + endpoint, payload, format="multipart")

    def confirm(self, token, **kwargs):
        payload = {"detection_token": token, "surah": VERSE["surah"], "ayah": VERSE["ayah"], **kwargs}
        return self.client.post(ROOT + "confirm/", payload, format="json")

    def token(self, user=None, verse=VERSE, transcript="كتاب علم", **kwargs):
        data = result_from_transcript(verse, transcript)
        return with_history_token(user or self.student, data, source="manual", **kwargs)["history_token"]

    def save(self, token, **kwargs):
        return self.client.post(ROOT + "history/", {"history_token": token, **kwargs}, format="json")

    @patch(f"{VIEW}.prepare_audio", return_value=b"mock sanitized audio")
    @patch(f"{SERVICE}.get_verse", return_value=VERSE)
    @patch(f"{SERVICE}.transcribe", return_value="كتاب خصوصي")
    def test_manual_analysis_offers_opt_in_save_and_only_canonical_review_words(self, transcribe, lookup, prepare):
        response = self.upload()
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["word_match_percent"], 50)
        self.assertIn("history_token", response.data)
        self.assertEqual(MobileRecitationAttempt.objects.count(), 0)
        # The signed save claims themselves contain no raw transcript.
        claims = signing.loads(response.data["history_token"], salt=HISTORY_SALT)["claims"]
        self.assertNotIn("transcript", claims)
        self.assertNotIn("خصوصي", str(claims))
        saved = self.save(response.data["history_token"], word_match_percent=100, student=self.other.pk)
        self.assertEqual(saved.status_code, 201)
        row = MobileRecitationAttempt.objects.get()
        self.assertEqual(row.student, self.student)
        self.assertEqual(row.word_match_percent, 50)
        self.assertEqual(row.different_count, 1)
        self.assertEqual(row.review_words, [{"word": "عِلْمٌ", "missing_count": 0, "different_count": 1}])
        self.assertNotIn("transcript", saved.data["attempt"])
        self.assertNotIn("audio", saved.data["attempt"])
        self.assertNotIn("خصوصي", str(saved.data))
        self.assertEqual(self.save(response.data["history_token"]).status_code, 200)
        self.assertEqual(MobileRecitationAttempt.objects.count(), 1)
        transcribe.assert_called_once()

    @patch(f"{VIEW}.prepare_audio", return_value=b"mock sanitized audio")
    @patch(f"{SERVICE}._indexed_verses", return_value=[VERSE])
    @patch(f"{SERVICE}.transcribe", return_value="كتاب علم")
    @patch(f"{VIEW}.get_verse")
    def test_detection_is_not_history_confirmation_is_idempotent_and_reselection_conflicts(
        self, lookup, transcribe, index, prepare,
    ):
        lookup.side_effect = lambda surah, ayah: VERSE if ayah == 1 else SECOND
        detected = self.upload("detect/")
        self.assertEqual(detected.status_code, 200)
        self.assertNotIn("history_token", detected.data)
        self.assertFalse(MobileRecitationAttempt.objects.exists())
        detection_token = detected.data["detection_token"]
        first = self.confirm(detection_token)
        again = self.confirm(detection_token)
        changed = self.confirm(detection_token, ayah=2)
        self.assertEqual(first.status_code, 200)
        self.assertEqual(again.status_code, 200)
        self.assertEqual(changed.status_code, 200)
        self.assertFalse(MobileRecitationAttempt.objects.exists())
        self.assertEqual(self.save(first.data["history_token"]).status_code, 201)
        self.assertEqual(self.save(again.data["history_token"]).status_code, 200)
        self.assertEqual(self.save(changed.data["history_token"]).status_code, 409)
        row = MobileRecitationAttempt.objects.get()
        self.assertEqual((row.source, row.surah, row.ayah, row.word_match_percent), ("automatic", 2, 1, 100))
        transcribe.assert_called_once()

    @patch(f"{VIEW}.prepare_audio", return_value=b"mock sanitized audio")
    @patch(f"{SERVICE}._indexed_verses", return_value=[VERSE, SECOND])
    @patch(f"{SERVICE}.transcribe", return_value="كتاب علم نور قلم")
    @patch(f"{SERVICE}.get_verse")
    def test_passage_history_preserves_inclusive_range_and_counts(self, lookup, transcribe, index, prepare):
        lookup.side_effect = lambda surah, ayah: VERSE if ayah == 1 else SECOND
        detected = self.upload("detect/")
        self.assertEqual(detected.data["candidates"][0]["reference"], "Quran 2:1-2")
        confirmed = self.confirm(detected.data["detection_token"], end_ayah=2)
        self.assertEqual(confirmed.status_code, 200)
        saved = self.save(confirmed.data["history_token"])
        self.assertEqual(saved.status_code, 201)
        self.assertEqual(saved.data["attempt"]["reference"], "Quran 2:1-2")
        self.assertEqual(saved.data["attempt"]["correct_count"], 4)
        self.assertEqual(saved.data["attempt"]["word_match_percent"], 100)
        self.assertEqual(self.client.get(ROOT + "progress/").data["distinct_ayahs"], 2)

    @patch(f"{VIEW}.prepare_audio", return_value=b"mock sanitized audio")
    @patch(f"{SERVICE}.get_verse", return_value=VERSE)
    @patch(f"{SERVICE}.transcribe", return_value="")
    def test_unscored_recording_does_not_offer_history(self, transcribe, lookup, prepare):
        response = self.upload()
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["status"], "no_transcript")
        self.assertNotIn("history_token", response.data)
        self.assertFalse(MobileRecitationAttempt.objects.exists())

    @patch(f"{VIEW}.prepare_audio", side_effect=InvalidRecording("No clear voice detected."))
    def test_rejected_silence_cannot_be_saved(self, prepare):
        response = self.upload()
        self.assertEqual(response.status_code, 400)
        self.assertNotIn("history_token", response.data)
        self.assertFalse(MobileRecitationAttempt.objects.exists())

    @patch(f"{VIEW}.prepare_audio", side_effect=RecitationUnavailable())
    def test_unavailable_provider_does_not_create_history(self, prepare):
        self.assertEqual(self.upload().status_code, 503)
        self.assertFalse(MobileRecitationAttempt.objects.exists())

    def test_repeated_distinct_analyses_can_be_saved_as_separate_attempts(self):
        first = self.token()
        second = self.token()
        self.assertEqual(self.save(first).status_code, 201)
        self.assertEqual(self.save(second).status_code, 201)
        p = self.client.get(ROOT + "progress/")
        self.assertEqual(p.status_code, 200)
        self.assertEqual(p.data["total_attempts"], 2)
        self.assertEqual(p.data["distinct_ayahs"], 1)
        self.assertEqual(p.data["average_word_match_percent"], 100.0)

    def test_forged_foreign_invalid_and_wrong_salt_tokens_are_rejected(self):
        token = self.token()
        for invalid in (token + "bad", self.token(user=self.other), "not-signed",
                        signing.dumps({"user": str(self.student.pk)}, salt=HISTORY_SALT),
                        signing.dumps({"user": str(self.student.pk), "claims": {}}, salt="wrong-salt")):
            with self.subTest(invalid=invalid[:20]):
                self.assertEqual(self.save(invalid).status_code, 400)
        self.assertEqual(self.client.post(ROOT + "history/", {"word_match_percent": 100}, format="json").status_code, 400)
        self.assertFalse(MobileRecitationAttempt.objects.exists())

    @patch(f"{PROGRESS}.signing.loads", side_effect=signing.SignatureExpired)
    def test_expired_token_rejected(self, loads):
        self.assertEqual(self.save("expired").status_code, 400)
        self.assertFalse(MobileRecitationAttempt.objects.exists())

    def test_tutors_and_unauthenticated_users_cannot_access_progress(self):
        token = self.token()
        self.client.credentials()
        self.assertEqual(self.client.get(ROOT + "history/").status_code, 401)
        self.assertEqual(self.client.get(ROOT + "progress/").status_code, 401)
        self.assertEqual(self.save(token).status_code, 401)
        self.assertEqual(self.client.delete(ROOT + f"history/{uuid4()}/").status_code, 401)
        self.login(self.tutor)
        self.assertEqual(self.client.get(ROOT + "history/").status_code, 403)
        self.assertEqual(self.client.get(ROOT + "progress/").status_code, 403)
        self.assertEqual(self.save(token).status_code, 403)
        self.assertEqual(self.client.delete(ROOT + f"history/{uuid4()}/").status_code, 403)
        self.assertNotIn("history_token", with_history_token(
            self.tutor, result_from_transcript(VERSE, "كتاب علم"), source="manual",
        ))

    def test_banned_users_cannot_read_or_save_history(self):
        token = self.token()
        self.student.is_banned = True
        self.student.save(update_fields=["is_banned"])
        self.assertEqual(self.client.get(ROOT + "history/").status_code, 401)
        self.assertEqual(self.client.get(ROOT + "progress/").status_code, 401)
        self.assertEqual(self.save(token).status_code, 401)

    def test_history_is_private_paginated_filterable_and_newest_first(self):
        other_token = self.token(user=self.other)
        self.login(self.other)
        self.assertEqual(self.save(other_token).status_code, 201)
        self.login(self.student)
        now = timezone.now()
        first = self.save(self.token(practiced_at=(now - timedelta(days=1)).isoformat())).data["attempt"]
        next_verse = {**VERSE, "surah": 3}
        latest = self.save(self.token(verse=next_verse, practiced_at=now.isoformat())).data["attempt"]
        result = self.client.get(ROOT + "history/", {"limit": 1})
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result.data["count"], 2)
        self.assertEqual(result.data["attempts"][0]["id"], latest["id"])
        page = self.client.get(ROOT + "history/", {"limit": 1, "offset": 1})
        self.assertEqual(page.data["attempts"][0]["id"], first["id"])
        filtered = self.client.get(ROOT + "history/", {"surah": 3})
        self.assertEqual(filtered.data["count"], 1)
        self.assertEqual(filtered.data["attempts"][0]["id"], latest["id"])
        self.assertEqual(self.client.get(ROOT + "progress/").data["total_attempts"], 2)

    def test_invalid_history_query_and_timezone(self):
        for query in ({"limit": 0}, {"limit": 101}, {"offset": -1}, {"surah": 115}):
            self.assertEqual(self.client.get(ROOT + "history/", query).status_code, 400)
        self.assertEqual(self.client.get(ROOT + "progress/", {"timezone": "Not/AZone"}).status_code, 400)

    def test_empty_progress_has_seven_zero_days_and_no_invented_scores(self):
        response = self.client.get(ROOT + "progress/", {"timezone": "Asia/Karachi"})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["timezone"], "Asia/Karachi")
        self.assertEqual(response.data["total_attempts"], 0)
        self.assertEqual(response.data["distinct_ayahs"], 0)
        self.assertIsNone(response.data["average_word_match_percent"])
        self.assertIsNone(response.data["best_word_match_percent"])
        self.assertEqual(response.data["current_streak_days"], 0)
        self.assertEqual(len(response.data["weekly"]), 7)
        self.assertTrue(all(day["attempts"] == 0 and day["average_word_match_percent"] is None
                            for day in response.data["weekly"]))
        self.assertEqual(response.data["review_words_last_30_days"], [])

    def test_delete_only_own_attempt_and_recalculate_summary(self):
        attempt = self.save(self.token()).data["attempt"]
        path = ROOT + f"history/{attempt['id']}/"
        self.login(self.other)
        self.assertEqual(self.client.delete(path).status_code, 404)
        self.login(self.student)
        response = self.client.delete(path)
        self.assertEqual(response.status_code, 204)
        self.assertEqual(self.client.delete(path).status_code, 404)
        self.assertEqual(self.client.get(ROOT + "progress/").data["total_attempts"], 0)
        self.assertFalse(MobileRecitationAttempt.objects.exists())

    def test_account_deletion_removes_practice_history(self):
        self.assertEqual(self.save(self.token()).status_code, 201)
        self.student.delete()
        self.assertFalse(MobileRecitationAttempt.objects.exists())

    def create_attempt(self, *, at, surah=1, ayah=1, end_ayah=1, score=100, student=None,
                       review=None):
        missing = (100 - score) // 25
        return MobileRecitationAttempt.objects.create(
            student=student or self.student, attempt_id=uuid4(), source="automatic",
            surah=surah, ayah=ayah, end_ayah=end_ayah, word_match_percent=score,
            correct_count=4 - missing, different_count=0, missing_count=missing,
            extra_count=0, practiced_at=at,
            review_words=review if review is not None else (
                [{"word": "عِلْمٌ", "missing_count": missing, "different_count": 0}] if missing else []
            ),
        )

    def test_progress_counts_overlap_timezone_streak_and_review_words(self):
        zone = ZoneInfo("Asia/Karachi")
        now = datetime(2026, 12, 22, 1, tzinfo=utc.utc)
        self.create_attempt(at=datetime(2026, 12, 19, 21, tzinfo=utc.utc), ayah=1, end_ayah=2, score=75)
        self.create_attempt(at=datetime(2026, 12, 20, 21, tzinfo=utc.utc), ayah=2, end_ayah=3)
        self.create_attempt(at=datetime(2026, 12, 21, 20, tzinfo=utc.utc), surah=2, score=50)
        self.create_attempt(at=datetime(2026, 12, 21, 23, tzinfo=utc.utc))
        self.create_attempt(at=datetime(2026, 11, 1, tzinfo=utc.utc), surah=2, score=0)
        self.create_attempt(at=datetime(2026, 12, 21, 23, tzinfo=utc.utc), surah=100, student=self.other)
        result = progress_summary(self.student, zone, now=now)
        self.assertEqual(result["total_attempts"], 5)
        self.assertEqual(result["distinct_ayahs"], 4)
        self.assertEqual(result["average_word_match_percent"], 65.0)
        self.assertEqual(result["best_word_match_percent"], 100)
        self.assertEqual(result["current_streak_days"], 3)
        self.assertEqual(result["longest_streak_days"], 3)
        self.assertEqual(result["weekly"][-3:], [
            {"date": "2026-12-20", "attempts": 1, "average_word_match_percent": 75.0},
            {"date": "2026-12-21", "attempts": 1, "average_word_match_percent": 100.0},
            {"date": "2026-12-22", "attempts": 2, "average_word_match_percent": 75.0},
        ])
        self.assertEqual(result["review_words_last_30_days"], [
            {"word": "عِلْمٌ", "missing_count": 3, "different_count": 0},
        ])
        self.assertEqual(progress_summary(self.student, zone, now=now + timedelta(days=1))["current_streak_days"], 3)
        self.assertEqual(progress_summary(self.student, zone, now=now + timedelta(days=2))["current_streak_days"], 0)

    def test_database_constraint_rejects_invalid_range_and_duplicate_attempt(self):
        row = self.create_attempt(at=timezone.now())
        with self.assertRaises(IntegrityError), transaction.atomic():
            MobileRecitationAttempt.objects.create(
                student=self.student, attempt_id=row.attempt_id, source="manual", surah=1,
                ayah=1, end_ayah=1, word_match_percent=100, correct_count=1,
                different_count=0, missing_count=0, extra_count=0, practiced_at=timezone.now(),
            )
        with self.assertRaises(IntegrityError), transaction.atomic():
            self.create_attempt(at=timezone.now(), ayah=10, end_ayah=9)
