from unittest.mock import patch

from django.contrib.auth import get_user_model
from django.core import signing
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from .recitation_service import RecitationUnavailable, VerseNotFound
from .test_recitation_service import VERSE, noise_wav, room_noise_wav, speech_like_wav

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
            "audio_file": SimpleUploadedFile("practice.wav", speech_like_wav(), "audio/wav"),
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

    @patch(f"{SERVICE}.transcribe")
    def test_noise_only_audio_rejected_before_manual_transcription(self, provider):
        for raw in (noise_wav(), room_noise_wav()):
            with self.subTest(size=len(raw)):
                response = self.upload(audio_file=SimpleUploadedFile("noise.wav", raw, "audio/wav"))
                self.assertEqual(response.status_code, 400)
                self.assertIn("No clear voice detected", str(response.data["audio_file"]))
                provider.assert_not_called()

    @patch(f"{VIEW}.analyze_recitation")
    def test_malformed_audio_does_not_reach_provider(self, analyze):
        response = self.upload(audio_file=SimpleUploadedFile("fake.wav", b"not wav", "audio/wav"))
        self.assertEqual(response.status_code, 400)
        analyze.assert_not_called()

    @patch(f"{SERVICE}._decode_compressed", return_value=speech_like_wav())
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
                transcribe.assert_called_with(speech_like_wav())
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
        transcribe.assert_called_once_with(speech_like_wav())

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


class AutomaticDetectionEndpointTests(APITestCase):
    setUp = RecitationEndpointTests.setUp

    def detect(self, **overrides):
        payload = {"consent": "true",
                   "audio_file": SimpleUploadedFile("practice.wav", speech_like_wav(), "audio/wav")}
        payload.update(overrides)
        return self.client.post(ROOT + "detect/", payload, format="multipart")

    def confirm(self, token, **overrides):
        payload = {"detection_token": token, "surah": 2, "ayah": 1}
        payload.update(overrides)
        return self.client.post(ROOT + "confirm/", payload, format="json")

    def token(self):
        from .recitation_views import DETECTION_SALT
        return signing.dumps({"user": str(self.student.pk), "transcript": "كتاب علم"},
                             salt=DETECTION_SALT)

    @patch(f"{SERVICE}.transcribe", return_value="كتاب علم")
    @patch(f"{SERVICE}._indexed_verses", return_value=[VERSE])
    @patch(f"{VIEW}.get_verse", return_value=VERSE)
    def test_detect_confirm_reuses_transcript_without_second_upload(self, lookup, index, provider):
        response = self.detect()
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["candidates"], [VERSE])
        self.assertNotIn("word_match_percent", response.data)
        self.assertNotIn("words", response.data)
        confirmation = self.confirm(response.data["detection_token"])
        self.assertEqual(confirmation.status_code, 200)
        self.assertEqual(confirmation.data["word_match_percent"], 100)
        self.assertEqual(confirmation.data["verse"], VERSE)
        provider.assert_called_once_with(speech_like_wav())

    @patch(f"{SERVICE}.transcribe", return_value="أعوذ بالله من الشيطان الرجيم بسم الله الرحمن الرحيم")
    @patch(f"{SERVICE}._indexed_verses")
    @patch(f"{VIEW}.get_verse")
    def test_opening_taawwudh_basmala_detect_and_confirm(self, lookup, index, provider):
        basmala = {**VERSE, "surah": 1, "ayah": 1, "reference": "Quran 1:1",
                   "arabic": "بسم الله الرحمن الرحيم"}
        lookup.return_value = basmala
        index.return_value = [basmala]
        detected = self.detect()
        self.assertEqual(detected.status_code, 200)
        self.assertEqual(detected.data["status"], "matches")
        self.assertEqual(detected.data["candidates"], [basmala])
        self.assertEqual(detected.data["transcript"], provider.return_value)
        confirmed = self.confirm(detected.data["detection_token"], surah=1, ayah=1)
        self.assertEqual(confirmed.status_code, 200)
        self.assertEqual(confirmed.data["word_match_percent"], 100)
        self.assertEqual(confirmed.data["transcript"], provider.return_value)
        provider.assert_called_once()

    @patch(f"{SERVICE}.transcribe", return_value="كتاب علم نور قلم")
    @patch(f"{SERVICE}._indexed_verses")
    @patch(f"{SERVICE}.get_verse")
    def test_passage_detection_confirmation_without_repeat_upload(self, lookup, index, provider):
        first, second = VERSE, {**VERSE, "ayah": 2, "reference": "Quran 2:2", "arabic": "نور قلم"}
        index.return_value = [second, first]
        lookup.side_effect = lambda surah, ayah: {1: first, 2: second}[ayah]
        detected = self.detect()
        self.assertEqual(detected.status_code, 200)
        self.assertEqual(detected.data["candidates"][0]["reference"], "Quran 2:1-2")
        confirmed = self.confirm(detected.data["detection_token"], end_ayah=2)
        self.assertEqual(confirmed.status_code, 200)
        self.assertEqual(confirmed.data["verse"]["end_ayah"], 2)
        self.assertEqual(confirmed.data["word_match_percent"], 100)
        provider.assert_called_once()

    @patch(f"{VIEW}.get_passage")
    def test_invalid_ranges_never_read_index(self, lookup):
        for end in (1, 11, 287):
            self.assertEqual(self.confirm(self.token(), end_ayah=end).status_code, 400)
        lookup.assert_not_called()

    @patch(f"{VIEW}.detect_recitation")
    @patch(f"{VIEW}.get_verse")
    def test_authentication_and_consent_are_required(self, lookup, detect):
        self.assertEqual(self.detect(consent="false").status_code, 400)
        self.client.credentials()
        self.assertEqual(self.detect().status_code, 401)
        self.assertEqual(self.confirm(self.token()).status_code, 401)
        detect.assert_not_called()
        lookup.assert_not_called()

    @patch(f"{VIEW}.get_verse")
    def test_tampered_and_other_user_tokens_rejected(self, lookup):
        from .recitation_views import DETECTION_SALT
        foreign = signing.dumps({"user": "another-account", "transcript": "كتاب علم"},
                                salt=DETECTION_SALT)
        for token in (self.token() + "tampered", foreign):
            self.assertEqual(self.confirm(token).status_code, 400)
        lookup.assert_not_called()

    @patch(f"{VIEW}.get_verse")
    @patch(f"{VIEW}.signing.loads", side_effect=signing.SignatureExpired)
    def test_expired_token_prompts_new_detection(self, loads, lookup):
        response = self.confirm(self.token())
        self.assertEqual(response.status_code, 400)
        self.assertIn("detection_token", response.data)
        self.assertEqual(loads.call_args.kwargs["max_age"], 600)
        lookup.assert_not_called()

    @patch(f"{VIEW}.get_verse", return_value=VERSE)
    @patch(f"{SERVICE}.transcribe")
    def test_manual_fallback_can_confirm_existing_transcript(self, transcribe, lookup):
        response = self.confirm(self.token())
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["word_match_percent"], 100)
        transcribe.assert_not_called()

    @patch(f"{SERVICE}.transcribe")
    def test_noise_only_audio_rejected_before_automatic_transcription(self, provider):
        for raw in (noise_wav(), room_noise_wav()):
            with self.subTest(size=len(raw)):
                response = self.detect(audio_file=SimpleUploadedFile("noise.wav", raw, "audio/wav"))
                self.assertEqual(response.status_code, 400)
                self.assertIn("No clear voice detected", str(response.data["audio_file"]))
                provider.assert_not_called()

    @patch(f"{VIEW}.detect_recitation")
    def test_invalid_audio_does_not_reach_transcription(self, detect):
        response = self.detect(audio_file=SimpleUploadedFile("bad.wav", b"invalid", "audio/wav"))
        self.assertEqual(response.status_code, 400)
        detect.assert_not_called()

    @patch(f"{VIEW}.detect_recitation", return_value={
        "status": "no_match", "transcript": "نور", "candidates": [], "more_candidates": False,
    })
    @patch(f"{VIEW}.analyze_recitation", return_value={"status": "analyzed"})
    def test_automatic_and_manual_share_upload_rate_limit(self, analyze, detect):
        for _ in range(4):
            self.assertEqual(self.detect().status_code, 200)
        payload = {"surah": 2, "ayah": 1, "consent": "true",
                   "audio_file": SimpleUploadedFile("practice.wav", speech_like_wav(), "audio/wav")}
        self.assertEqual(self.client.post(ROOT + "analyze/", payload, format="multipart").status_code, 200)
        self.assertEqual(self.detect().status_code, 429)
        self.assertEqual(detect.call_count, 4)


