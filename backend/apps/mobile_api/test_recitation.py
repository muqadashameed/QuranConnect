from unittest.mock import patch

from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from .recitation_service import RecitationUnavailable, VerseNotFound
from .test_recitation_service import VERSE, wav_fixture

ROOT = "/api/v1/recitation/"
VIEW = "apps.mobile_api.recitation_views"
SERVICE = "apps.mobile_api.recitation_service"


class RecitationEndpointTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.student = get_user_model().objects.create_user(
            username="recitation_student", role="student",
        )
        token = Token.objects.create(user=self.student)
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {token.key}")

    def upload(self, **overrides):
        payload = {
            "surah": 2, "ayah": 1, "consent": "true",
            "audio_file": SimpleUploadedFile("practice.wav", wav_fixture(), "audio/wav"),
        }
        payload.update(overrides)
        return self.client.post(ROOT + "analyze/", payload, format="multipart")

    @patch(f"{VIEW}.get_verse", return_value=VERSE)
    def test_get_selected_verse(self, lookup):
        response = self.client.get(ROOT + "verse/", {"surah": 2, "ayah": 1})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data, VERSE)
        lookup.assert_called_once_with(surah=2, ayah=1)

    @patch(f"{VIEW}.get_verse", side_effect=VerseNotFound)
    def test_unknown_verse(self, lookup):
        self.assertEqual(self.client.get(ROOT + "verse/", {"surah": 2, "ayah": 286}).status_code, 404)

    @patch(f"{VIEW}.get_verse")
    def test_selector_validation(self, lookup):
        for data in ({"surah": 0, "ayah": 1}, {"surah": 2, "ayah": 287}, {"surah": 2}):
            self.assertEqual(self.client.get(ROOT + "verse/", data).status_code, 400)
        lookup.assert_not_called()

    @patch(f"{VIEW}.analyze_recitation")
    @patch(f"{VIEW}.get_verse")
    def test_authentication_required(self, lookup, analyze):
        self.client.credentials()
        self.assertEqual(self.client.get(ROOT + "verse/", {"surah": 2, "ayah": 1}).status_code, 401)
        self.assertEqual(self.upload().status_code, 401)
        lookup.assert_not_called()
        analyze.assert_not_called()

    @patch(f"{VIEW}.analyze_recitation")
    def test_banned_user_cannot_upload(self, analyze):
        self.student.is_banned = True
        self.student.save(update_fields=["is_banned"])
        self.assertEqual(self.upload().status_code, 401)
        analyze.assert_not_called()

    @patch(f"{VIEW}.analyze_recitation")
    def test_consent_is_mandatory(self, analyze):
        self.assertEqual(self.upload(consent="false").status_code, 400)
        self.assertEqual(self.upload(consent="").status_code, 400)
        analyze.assert_not_called()

    @patch(f"{VIEW}.analyze_recitation")
    def test_malformed_audio_does_not_reach_provider(self, analyze):
        response = self.upload(audio_file=SimpleUploadedFile("fake.wav", b"not wav", "audio/wav"))
        self.assertEqual(response.status_code, 400)
        analyze.assert_not_called()

    @patch(f"{SERVICE}._decode_compressed", return_value=wav_fixture())
    @patch(f"{SERVICE}.transcribe", return_value="كتاب علم")
    @patch(f"{SERVICE}.get_verse", return_value=VERSE)
    def test_compressed_uploads_are_converted_before_provider(self, lookup, transcribe, decode):
        for extension, content_type in (("mp3", "audio/mpeg"), ("m4a", "audio/mp4")):
            with self.subTest(extension=extension):
                response = self.upload(audio_file=SimpleUploadedFile(
                    f"original.{extension}", b"encoded-audio", content_type,
                ))
                self.assertEqual(response.status_code, 200)
                decode.assert_called_with(b"encoded-audio", extension)
                transcribe.assert_called_with(wav_fixture())
        self.assertEqual(decode.call_count, 2)

    @patch(f"{SERVICE}._decode_compressed")
    @patch(f"{VIEW}.analyze_recitation")
    def test_compressed_audio_cannot_be_decoded_without_consent(self, analyze, decode):
        response = self.upload(consent="false", audio_file=SimpleUploadedFile(
            "original.m4a", b"encoded-audio", "audio/mp4",
        ))
        self.assertEqual(response.status_code, 400)
        decode.assert_not_called()
        analyze.assert_not_called()

    @patch(f"{SERVICE}._decode_compressed", side_effect=RecitationUnavailable)
    @patch(f"{VIEW}.analyze_recitation")
    def test_decoder_unavailable_does_not_reach_provider(self, analyze, decode):
        response = self.upload(audio_file=SimpleUploadedFile(
            "original.mp3", b"encoded-audio", "audio/mpeg",
        ))
        self.assertEqual(response.status_code, 503)
        analyze.assert_not_called()

    @patch(f"{SERVICE}.transcribe", return_value="كتاب علم")
    @patch(f"{SERVICE}.get_verse", return_value=VERSE)
    def test_upload_returns_real_word_alignment(self, lookup, transcribe):
        response = self.upload()
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["word_match_percent"], 100)
        self.assertEqual(response.data["verse"], VERSE)
        transcribe.assert_called_once_with(wav_fixture())

    @patch(f"{SERVICE}.transcribe", return_value="")
    @patch(f"{SERVICE}.get_verse", return_value=VERSE)
    def test_no_transcript_is_explicit(self, lookup, transcribe):
        response = self.upload()
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["status"], "no_transcript")
        self.assertIsNone(response.data["word_match_percent"])

    @patch(f"{VIEW}.analyze_recitation", side_effect=RecitationUnavailable("private details"))
    def test_service_error_does_not_leak_details(self, analyze):
        response = self.upload()
        self.assertEqual(response.status_code, 503)
        self.assertNotIn("private details", str(response.data))

    @patch(f"{VIEW}.analyze_recitation", return_value={"status": "analyzed"})
    def test_uploads_are_rate_limited(self, analyze):
        for _ in range(5):
            self.assertEqual(self.upload().status_code, 200)
        self.assertEqual(self.upload().status_code, 429)
        self.assertEqual(analyze.call_count, 5)
