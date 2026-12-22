import io
import struct
import os
import sys
import shutil
import subprocess
import tempfile
from pathlib import Path
import wave
from types import SimpleNamespace
from unittest import TestCase, skipUnless
from unittest.mock import Mock, patch

from .recitation_service import (
    InvalidRecording, RecitationUnavailable, VerseNotFound, analyze_recitation,
    compare_words, get_verse, prepare_audio, prepare_wav, transcribe,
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
        size = int(seconds * rate * channels * width)
        pattern = b"\x00" if silent else b"\x01\x01\xff\xfe"
        wav.writeframes((pattern * (size // len(pattern) + 1))[:size])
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

    def test_near_silence_dc_offset_and_isolated_click_are_rejected(self):
        samples = [
            [1, -1] * 4000,
            [500] * 8000,
            [0] * 4000 + [30000] + [0] * 3999,
        ]
        for pcm in samples:
            stream = io.BytesIO()
            with wave.open(stream, "wb") as wav:
                wav.setnchannels(1)
                wav.setsampwidth(2)
                wav.setframerate(8000)
                wav.writeframes(struct.pack("<8000h", *pcm))
            with self.assertRaisesRegex(InvalidRecording, "silent or too quiet"):
                prepare_wav(io.BytesIO(stream.getvalue()))

    def test_quiet_but_sustained_signal_is_accepted(self):
        stream = io.BytesIO()
        with wave.open(stream, "wb") as wav:
            wav.setnchannels(1)
            wav.setsampwidth(2)
            wav.setframerate(8000)
            wav.writeframes(struct.pack("<8000h", *([25, -25] * 4000)))
        self.assertEqual(prepare_wav(io.BytesIO(stream.getvalue())), stream.getvalue())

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


def named_audio(name, raw):
    audio = io.BytesIO(raw)
    audio.name = name
    return audio


class CompressedRecordingTests(TestCase):
    @patch(f"{SERVICE}.shutil.which", return_value=None)
    def test_missing_decoder_is_unavailable(self, which):
        with self.assertRaises(RecitationUnavailable):
            prepare_audio(named_audio("test.m4a", b"audio"))

    @patch(f"{SERVICE}._decode_compressed")
    def test_extension_and_size_are_checked_before_decoder(self, decode):
        for name, raw in (
            ("recording.ogg", b"audio"), ("empty.mp3", b""),
            ("large.m4a", b"x" * (6 * 1024 * 1024 + 1)),
        ):
            with self.subTest(name=name), self.assertRaises(InvalidRecording):
                prepare_audio(named_audio(name, raw))
        decode.assert_not_called()

    @patch(f"{SERVICE}.shutil.which", return_value="/fake/ffmpeg")
    @patch(f"{SERVICE}.subprocess.run", side_effect=subprocess.TimeoutExpired("ffmpeg", 15))
    def test_decoder_timeout_is_handled(self, run, which):
        with self.assertRaises(InvalidRecording):
            prepare_audio(named_audio("test.mp3", b"audio"))

    @skipUnless(shutil.which("ffmpeg"), "FFmpeg is not installed")
    def test_real_mp3_and_m4a_are_decoded_to_clean_pcm(self):
        with tempfile.TemporaryDirectory() as directory:
            for extension in ("mp3", "m4a"):
                # Generated tone, no Quran text or personal recording.
                path = Path(directory) / f"tone.{extension}"
                subprocess.run(
                    ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin",
                     "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
                     "-ac", "2", "-metadata", "artist=fixture-person", str(path)],
                    check=True, timeout=15,
                )
                result = prepare_audio(named_audio(path.name.upper(), path.read_bytes()))
                with self.subTest(extension=extension), wave.open(io.BytesIO(result), "rb") as wav:
                    self.assertEqual(wav.getnchannels(), 1)
                    self.assertEqual(wav.getsampwidth(), 2)
                    self.assertEqual(wav.getframerate(), 16000)
                    self.assertTrue(1 <= wav.getnframes() / 16000 <= 60)
                    self.assertTrue(any(wav.readframes(wav.getnframes())))
                    self.assertNotIn(b"fixture-person", result)

    @skipUnless(shutil.which("ffmpeg"), "FFmpeg is not installed")
    def test_malformed_compressed_audio_is_rejected(self):
        for extension in ("mp3", "m4a"):
            with self.subTest(extension=extension), self.assertRaises(InvalidRecording):
                prepare_audio(named_audio(f"bad.{extension}", b"not audio"))

    @skipUnless(shutil.which("ffmpeg"), "FFmpeg is not installed")
    def test_short_silent_and_overlong_compressed_audio_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            for label, source, duration in (
                ("short", "sine=frequency=440", "0.3"),
                ("silent", "anullsrc=r=16000:cl=mono", "2"),
                ("overlong", "sine=frequency=440", "62"),
            ):
                path = Path(directory) / f"{label}.m4a"
                subprocess.run(
                    ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin",
                     "-f", "lavfi", "-i", source, "-t", duration, str(path)],
                    check=True, timeout=15,
                )
                with self.subTest(label=label), self.assertRaises(InvalidRecording):
                    prepare_audio(named_audio(path.name, path.read_bytes()))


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
            language="ar", temperature=0.0, response_format="verbose_json",
        )

    def test_high_no_speech_and_low_confidence_abstains(self):
        client = Mock()
        client.audio.transcriptions.create.return_value = SimpleNamespace(
            text="unreliable transcript", segments=[
                {"no_speech_prob": 0.96, "avg_logprob": -1.5},
                SimpleNamespace(no_speech_prob=0.90, avg_logprob=-1.2),
            ],
        )
        with patch.dict(os.environ, {"GROQ_API_KEY": "test-only-key"}, clear=True), patch.dict(
            sys.modules, {"groq": SimpleNamespace(Groq=Mock(return_value=client))},
        ):
            self.assertEqual(transcribe(wav_fixture()), "")
            client.audio.transcriptions.create.return_value.segments.append(
                {"no_speech_prob": 0.05, "avg_logprob": -0.2},
            )
            self.assertEqual(transcribe(wav_fixture()), "unreliable transcript")

    def test_confident_decoder_cannot_override_very_high_no_speech(self):
        client = Mock()
        with patch.dict(os.environ, {"GROQ_API_KEY": "test-only-key"}, clear=True), patch.dict(
            sys.modules, {"groq": SimpleNamespace(Groq=Mock(return_value=client))},
        ):
            for segment in (
                {"no_speech_prob": 0.97, "avg_logprob": -0.1},
                {"no_speech_prob": 0.71, "avg_logprob": -1.1},
                {"no_speech_prob": 0.97},
            ):
                with self.subTest(segment=segment):
                    client.audio.transcriptions.create.return_value = SimpleNamespace(
                        text="اشتركوا في القناة", segments=[segment],
                    )
                    self.assertEqual(transcribe(wav_fixture()), "")
            for segment in (
                {"no_speech_prob": 0.71, "avg_logprob": -0.1},
                {"no_speech_prob": 0.1, "avg_logprob": -1.5},
                {"avg_logprob": -0.4},
            ):
                with self.subTest(segment=segment):
                    client.audio.transcriptions.create.return_value = SimpleNamespace(
                        text="كتاب علم", segments=[segment],
                    )
                    self.assertEqual(transcribe(wav_fixture()), "كتاب علم")

    @patch(f"{SERVICE}.transcribe", return_value="اشتركوا في القناة")
    @patch(f"{SERVICE}.get_verse", return_value=VERSE)
    def test_caption_artifact_is_not_scored_in_manual_mode(self, lookup, provider):
        result = analyze_recitation(2, 1, wav_fixture())
        self.assertEqual(result["status"], "no_transcript")
        self.assertEqual(result["transcript"], "")
        self.assertIsNone(result["word_match_percent"])
        self.assertEqual(result["words"], [])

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
