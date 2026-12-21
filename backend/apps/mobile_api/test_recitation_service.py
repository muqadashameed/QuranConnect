import io
import os
import sys
import wave
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock, patch

from .recitation_service import (
    InvalidRecording, RecitationUnavailable, VerseNotFound, analyze_recitation,
    compare_words, get_verse, prepare_wav, transcribe,
)

SERVICE = "apps.mobile_api.recitation_service"
# Synthetic text fixtures only; not a representation of any particular ayah.
VERSE = {"surah": 2, "ayah": 1, "reference": "Quran 2:1",
         "arabic": "كِتَابٌ عِلْمٌ", "excerpt": "Fixture text."}


def wav_fixture(seconds=1, channels=1, width=2, rate=8000, silent=False):
    stream = io.BytesIO()
    with wave.open(stream, "wb") as wav:
        wav.setnchannels(channels)
        wav.setsampwidth(width)
        wav.setframerate(rate)
        wav.writeframes(bytes([0 if silent else 1]) * int(seconds * rate * channels * width))
    return stream.getvalue()


class RecordingTests(TestCase):
    def test_valid_wav_is_reconstructed(self):
        raw = wav_fixture()
        sanitized = prepare_wav(io.BytesIO(raw + b"private metadata"))
        self.assertEqual(sanitized, raw)
        self.assertNotIn(b"private metadata", sanitized)

    def test_invalid_wav_is_rejected(self):
        for raw in (b"", b"not audio", wav_fixture()[:50], wav_fixture(silent=True)):
            with self.subTest(raw=raw[:10]), self.assertRaises(InvalidRecording):
                prepare_wav(io.BytesIO(raw))

    def test_duration_and_format_limits(self):
        for raw in (wav_fixture(seconds=0.5), wav_fixture(seconds=61),
                    wav_fixture(channels=2), wav_fixture(width=1), wav_fixture(rate=4000)):
            with self.subTest(raw=raw[:44]), self.assertRaises(InvalidRecording):
                prepare_wav(io.BytesIO(raw))

    def test_large_upload_is_rejected(self):
        with self.assertRaises(InvalidRecording):
            prepare_wav(io.BytesIO(b"x" * (6 * 1024 * 1024 + 1)))

    def test_accepts_maximum_duration(self):
        raw = wav_fixture(seconds=60, rate=48000)
        self.assertEqual(prepare_wav(io.BytesIO(raw)), raw)


class WordMatchTests(TestCase):
    def test_ignores_vocalization_and_alef_spelling(self):
        score, words = compare_words("ٱلصَّـٰبِرِينَ ٱلرَّحْمَـٰنِ", "الصابرين الرحمن")
        self.assertEqual(score, 100)
        self.assertEqual([word["status"] for word in words], ["correct", "correct"])

    def test_missing_word(self):
        score, words = compare_words("كتاب علم نور", "كتاب نور")
        self.assertEqual(score, 67)
        self.assertEqual(words[1], {"expected": "علم", "heard": None, "status": "missing"})

    def test_extra_word(self):
        score, words = compare_words("كتاب نور", "كتاب علم نور")
        self.assertEqual(score, 67)
        self.assertEqual(words[1], {"expected": None, "heard": "علم", "status": "extra"})

    def test_wrong_word(self):
        score, words = compare_words("كتاب علم", "كتاب نور")
        self.assertEqual(score, 50)
        self.assertEqual(words[1]["status"], "wrong")

    def test_no_arabic_transcript_is_not_scored(self):
        for text in ("", "No speech", "123", "!!!"):
            self.assertEqual(compare_words("كتاب علم", text), (None, []))

    def test_repeated_word_is_not_silently_dropped(self):
        score, words = compare_words("كتاب علم", "كتاب كتاب علم")
        self.assertEqual(score, 67)
        self.assertEqual(sum(word["status"] == "extra" for word in words), 1)

    def test_long_transcript_is_rejected(self):
        with self.assertRaises(RecitationUnavailable):
            compare_words("كتاب", "علم " * 301)


class VerseLookupTests(TestCase):
    @patch(f"{SERVICE}._collection")
    def test_exact_id_and_legacy_ayah_number(self, collection):
        collection.return_value.get.return_value = {
            "ids": ["2:1"], "documents": ["Fixture text."],
            "metadatas": [{"source": "Quran", "surah_number": 2,
                           "ayah_number": "1", "arabic_text": VERSE["arabic"]}],
        }
        self.assertEqual(get_verse(2, 1), VERSE)
        collection.return_value.get.assert_called_once_with(
            ids=["2:1"], include=["documents", "metadatas"],
        )

    @patch(f"{SERVICE}._collection")
    def test_absent_verse(self, collection):
        collection.return_value.get.return_value = {"ids": []}
        with self.assertRaises(VerseNotFound):
            get_verse(2, 1)

    @patch(f"{SERVICE}._collection")
    def test_invalid_metadata_cannot_be_used(self, collection):
        collection.return_value.get.return_value = {
            "ids": ["2:1"], "documents": ["Fixture text."],
            "metadatas": [{"source": "Quran", "surah_number": 2,
                           "ayah_number": "2", "arabic_text": VERSE["arabic"]}],
        }
        with self.assertRaises(RecitationUnavailable):
            get_verse(2, 1)


class RecitationServiceTests(TestCase):
    def test_provider_payload_excludes_verse_and_user_details(self):
        client = Mock()
        client.audio.transcriptions.create.return_value = SimpleNamespace(text="كتاب")
        wav = wav_fixture()
        with patch.dict(os.environ, {"GROQ_API_KEY": "test-only-key"}, clear=True), patch.dict(
            sys.modules, {"groq": SimpleNamespace(Groq=Mock(return_value=client))},
        ):
            self.assertEqual(transcribe(wav), "كتاب")
        client.audio.transcriptions.create.assert_called_once_with(
            file=("recitation.wav", wav, "audio/wav"), model="whisper-large-v3",
            language="ar", temperature=0.0, response_format="json",
        )

    @patch(f"{SERVICE}.transcribe")
    @patch(f"{SERVICE}.get_verse", side_effect=VerseNotFound)
    def test_missing_verse_prevents_external_upload(self, lookup, provider):
        with self.assertRaises(VerseNotFound):
            analyze_recitation(2, 1, wav_fixture())
        provider.assert_not_called()

    @patch(f"{SERVICE}.transcribe", return_value="كتاب علم")
    @patch(f"{SERVICE}.get_verse", return_value=VERSE)
    def test_success(self, lookup, provider):
        result = analyze_recitation(2, 1, wav_fixture())
        self.assertEqual(result["status"], "analyzed")
        self.assertEqual(result["word_match_percent"], 100)
        self.assertEqual(result["verse"], VERSE)
        self.assertIn("not a Tajweed pronunciation assessment", result["disclaimer"])

    @patch(f"{SERVICE}.transcribe", return_value="")
    @patch(f"{SERVICE}.get_verse", return_value=VERSE)
    def test_empty_transcript_has_no_score(self, lookup, provider):
        result = analyze_recitation(2, 1, wav_fixture())
        self.assertEqual(result["status"], "no_transcript")
        self.assertIsNone(result["word_match_percent"])
        self.assertEqual(result["words"], [])

    @patch(f"{SERVICE}.transcribe", side_effect=RuntimeError("private details"))
    @patch(f"{SERVICE}.get_verse", return_value=VERSE)
    def test_provider_error_is_sanitized(self, lookup, provider):
        with self.assertRaises(RecitationUnavailable) as error:
            analyze_recitation(2, 1, wav_fixture())
        self.assertNotIn("private details", str(error.exception))
