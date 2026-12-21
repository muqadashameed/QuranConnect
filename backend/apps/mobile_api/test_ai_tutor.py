import json
import os
import sys
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock, patch

from django.contrib.auth import get_user_model
from django.core.cache import cache
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from .ai_tutor_service import (
    TutorUnavailable,
    _reference,
    _resolve_answer,
    ask_tutor,
    generate_answer,
)

SERVICE = "apps.mobile_api.ai_tutor_service"
URL = "/api/v1/ai-tutor/ask/"
# Synthetic fixtures test reference handling, not scripture accuracy.
QURAN = _reference("2:153", "Fixture translation", {
    "source": "Quran", "surah_number": 2, "ayah_number": 153,
    "arabic_text": "Fixture Arabic",
})
HADITH = _reference("sahih-bukhari_1", "Fixture hadith", {
    "source": "Hadith", "collection": "Sahih al-Bukhari", "hadith_number": "1",
    "status": "Sahih",
})


class TutorServiceTests(TestCase):
    def test_default_provider_model_is_gpt_oss_120b(self):
        for override in (None, "", "   "):
            with self.subTest(override=override):
                client = Mock()
                client.chat.completions.create.return_value = SimpleNamespace(
                    choices=[SimpleNamespace(message=SimpleNamespace(content="{}"))],
                )
                provider = Mock(return_value=client)
                env = {"GROQ_API_KEY": "test-only-key"}
                if override is not None:
                    env["MOBILE_AI_TUTOR_MODEL"] = override
                with patch.dict(os.environ, env, clear=True), patch.dict(
                    sys.modules, {"groq": SimpleNamespace(Groq=provider)},
                ):
                    self.assertEqual(generate_answer("Fixture question", [QURAN]), "{}")
                self.assertEqual(
                    client.chat.completions.create.call_args.kwargs["model"],
                    "openai/gpt-oss-120b",
                )

    def test_provider_model_remains_configurable(self):
        client = Mock()
        client.chat.completions.create.return_value = SimpleNamespace(
            choices=[SimpleNamespace(message=SimpleNamespace(content="{}"))],
        )
        with patch.dict(os.environ, {
            "GROQ_API_KEY": "test-only-key",
            "MOBILE_AI_TUTOR_MODEL": " openai/gpt-oss-20b ",
        }, clear=True), patch.dict(
            sys.modules, {"groq": SimpleNamespace(Groq=Mock(return_value=client))},
        ):
            generate_answer("Fixture question", [QURAN])
        self.assertEqual(
            client.chat.completions.create.call_args.kwargs["model"],
            "openai/gpt-oss-20b",
        )

    def test_valid_source_identifiers(self):
        self.assertEqual(QURAN["label"], "Quran 2:153")
        self.assertEqual(HADITH["label"], "Sahih al-Bukhari, Hadith 1")
        self.assertEqual(HADITH["grade"], "Sahih")

    def test_legacy_quran_ayah_strings_are_normalized(self):
        # IDs and field types observed in the original local index.
        for surah, ayah in ((23, 111), (20, 135), (41, 35), (18, 69), (22, 35)):
            with self.subTest(surah=surah, ayah=ayah):
                record_id = f"{surah}:{ayah}"
                result = _reference(record_id, "Fixture translation", {
                    "source": "Quran", "surah_number": surah, "ayah_number": str(ayah),
                    "arabic_text": "Fixture Arabic",
                })
                self.assertIsNotNone(result)
                self.assertEqual(result["id"], f"quran:{record_id}")
                self.assertEqual(result["label"], f"Quran {record_id}")
                self.assertEqual(result["ayah_number"], ayah)
                self.assertIs(type(result["ayah_number"]), int)

    def test_legacy_quran_rejects_malformed_ayah_values(self):
        for ayah in ("", "0", "01", "+1", " 1", "1 ", "1.0", "١", "287",
                     "123456789012345", True, 1.0, None):
            with self.subTest(ayah=ayah):
                result = _reference("2:1", "Fixture", {
                    "source": "Quran", "surah_number": 2, "ayah_number": ayah,
                })
                self.assertIsNone(result)

    def test_legacy_quran_metadata_cannot_override_record_identifier(self):
        self.assertIsNone(_reference("23:112", "Fixture", {
            "source": "Quran", "surah_number": 23, "ayah_number": "111",
        }))
        self.assertIsNone(_reference("24:111", "Fixture", {
            "source": "Quran", "surah_number": 23, "ayah_number": "111",
        }))

    def test_rejects_inconsistent_quran_metadata(self):
        meta = {"source": "Quran", "surah_number": 2, "ayah_number": 153}
        self.assertIsNone(_reference("2:154", "Fixture", meta))
        self.assertIsNone(_reference("2:153", "", meta))
        self.assertIsNone(_reference("115:1", "Fixture", {
            "source": "Quran", "surah_number": 115, "ayah_number": 1,
        }))

    def test_rejects_unsupported_or_ungraded_hadith(self):
        meta = {"source": "Hadith", "collection": "Sahih al-Bukhari",
                "hadith_number": "1", "status": "Unknown"}
        self.assertIsNone(_reference("sahih-bukhari_1", "Fixture", meta))
        self.assertIsNone(_reference("other_1", "Fixture", {**meta, "status": "Sahih"}))

    def test_reference_labels_and_excerpts_come_from_index(self):
        result = _resolve_answer(
            json.dumps({"answer": "Fixture explanation.",
                        "source_ids": [HADITH["id"], QURAN["id"], HADITH["id"]]}),
            [QURAN, HADITH],
        )
        self.assertEqual(result["status"], "answered")
        self.assertEqual(result["references"], [HADITH, QURAN])
        self.assertIn("not a fatwa", result["disclaimer"])

    def test_invented_reference_is_not_returned_even_with_valid_reference(self):
        result = _resolve_answer(
            json.dumps({"answer": "Untrusted explanation.",
                        "source_ids": [QURAN["id"], "quran:999:999"]}),
            [QURAN],
        )
        self.assertEqual(result["status"], "no_sources")
        self.assertEqual(result["references"], [])
        self.assertNotIn("Untrusted explanation", result["answer"])

    def test_no_source_selection_returns_no_sources(self):
        result = _resolve_answer('{"answer":"Untrusted text","source_ids":[]}', [QURAN])
        self.assertEqual(result["status"], "no_sources")
        self.assertNotIn("Untrusted text", result["answer"])

    def test_invalid_provider_payload_raises_safe_error(self):
        for raw in ("not JSON", "[]", '{"answer": 1, "source_ids": []}'):
            with self.subTest(raw=raw), self.assertRaises(TutorUnavailable):
                _resolve_answer(raw, [QURAN])

    @patch(f"{SERVICE}.generate_answer")
    @patch(f"{SERVICE}.retrieve_sources", return_value=[])
    def test_empty_index_does_not_call_provider(self, retrieve, generate):
        self.assertEqual(ask_tutor("What is patience?")["status"], "no_sources")
        generate.assert_not_called()

    @patch(f"{SERVICE}.generate_answer", side_effect=RuntimeError("private details"))
    @patch(f"{SERVICE}.retrieve_sources", return_value=[QURAN])
    def test_provider_failure_is_sanitized(self, retrieve, generate):
        with self.assertRaises(TutorUnavailable) as error:
            ask_tutor("What is patience?")
        self.assertNotIn("private details", str(error.exception))


class TutorEndpointTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.student = get_user_model().objects.create_user(
            username="ai_tutor_student", role="student",
        )
        token = Token.objects.create(user=self.student)
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {token.key}")

    @patch("apps.mobile_api.ai_tutor_views.ask_tutor")
    def test_authentication_required(self, ask):
        self.client.credentials()
        self.assertEqual(self.client.post(URL, {"question": "What is patience?"}).status_code, 401)
        ask.assert_not_called()

    @patch("apps.mobile_api.ai_tutor_views.ask_tutor")
    def test_banned_user_cannot_call_tutor(self, ask):
        self.student.is_banned = True
        self.student.save(update_fields=["is_banned"])
        self.assertEqual(self.client.post(URL, {"question": "What is patience?"}).status_code, 401)
        ask.assert_not_called()

    @patch("apps.mobile_api.ai_tutor_views.ask_tutor")
    def test_question_validation(self, ask):
        for value in ("", "  ", "ab", "x" * 501, 123, None, ["question"]):
            with self.subTest(value=value):
                response = self.client.post(URL, {"question": value}, format="json")
                self.assertEqual(response.status_code, 400)
        self.assertEqual(self.client.post(URL, {}, format="json").status_code, 400)
        ask.assert_not_called()

    @patch("apps.mobile_api.ai_tutor_views.ask_tutor")
    def test_answer_and_references_return_to_authenticated_user(self, ask):
        ask.return_value = {
            "status": "answered", "answer": "Fixture explanation.",
            "references": [QURAN], "disclaimer": "Check sources.",
        }
        result = self.client.post(URL, {"question": "  What is patience?  "}, format="json")
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result.data, ask.return_value)
        ask.assert_called_once_with("What is patience?")

    @patch("apps.mobile_api.ai_tutor_views.ask_tutor", side_effect=TutorUnavailable("private key"))
    def test_service_unavailability_returns_503_without_details(self, ask):
        result = self.client.post(URL, {"question": "What is patience?"}, format="json")
        self.assertEqual(result.status_code, 503)
        self.assertNotIn("private key", str(result.data))

    @patch("apps.mobile_api.ai_tutor_views.ask_tutor")
    def test_user_rate_limit_stops_provider_calls(self, ask):
        ask.return_value = {"status": "no_sources", "references": [], "answer": "Try again."}
        for _ in range(10):
            self.assertEqual(self.client.post(
                URL, {"question": "What is patience?"}, format="json",
            ).status_code, 200)
        self.assertEqual(self.client.post(
            URL, {"question": "What is patience?"}, format="json",
        ).status_code, 429)
        self.assertEqual(ask.call_count, 10)
