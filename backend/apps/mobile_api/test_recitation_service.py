import io
import math
import random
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


def pcm_wav(samples, rate=16000):
    stream = io.BytesIO()
    with wave.open(stream, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(rate)
        wav.writeframes(struct.pack(f"<{len(samples)}h", *samples))
    return stream.getvalue()


def speech_like_wav(rate=16000, seconds=2, amplitude=4000):
    # Generated English Flite speech, not a learner recording or Quran text.
    # A checked-in fixture allows real neural VAD tests even on macOS builds
    # of FFmpeg that lack the Flite filter. Adjust level/rate deterministically.
    path = Path(__file__).with_name("test_fixtures") / "synthetic_speech.wav"
    with wave.open(str(path), "rb") as wav:
        pcm = wav.readframes(wav.getnframes())
        original_rate = wav.getframerate()
    signal = struct.unpack(f"<{len(pcm) // 2}h", pcm)
    peak = max(abs(sample) for sample in signal)
    samples = []
    for i in range(rate * seconds):
        position = i * original_rate / rate
        index = int(position)
        if index >= len(signal):
            samples.append(0)
            continue
        fraction = position - index
        following = signal[min(index + 1, len(signal) - 1)]
        value = signal[index] * (1 - fraction) + following * fraction
        samples.append(round(value * amplitude / peak))
    return pcm_wav(samples, rate)


def noise_wav(rate=16000, seconds=4, amplitude=250):
    rng = random.Random(42)
    return pcm_wav([rng.randint(-amplitude, amplitude) for _ in range(rate * seconds)], rate)


def room_noise_wav():
    # Generated noise with intermittent bursts and changing spectral
    # balance, unlike a constant hiss or the previous low-frequency hum.
    rng = random.Random(327)
    rate = 16000
    low, mid = 0.0, 0.0
    samples = []
    for i in range(rate * 5):
        t = i / rate
        noise = rng.gauss(0, 1)
        low = 0.98 * low + 0.02 * noise
        mid = 0.85 * mid + 0.15 * noise
        envelope = 0.2 + 0.8 * math.sin(2 * math.pi * 0.7 * t) ** 2
        envelope += 2 * math.exp(-((t - 2.2) / 0.06) ** 2)
        samples.append(round(250 * envelope * (0.8 * low + 0.2 * mid + 0.04 * noise)))
    return pcm_wav(samples)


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


class VoiceActivityTests(TestCase):
    def test_mic_noise_passes_energy_gate_but_not_voice_gate(self):
        for amplitude in (50, 250, 1000, 3000):
            raw = noise_wav(amplitude=amplitude)
            with self.subTest(amplitude=amplitude):
                self.assertEqual(prepare_wav(io.BytesIO(raw)), raw)
                with self.assertRaisesRegex(InvalidRecording, "No clear voice detected"):
                    prepare_audio(named_audio("noise.wav", raw))

    def test_modulated_harmonics_without_speech_are_rejected(self):
        # Periodicity and a changing envelope alone do not prove speech.
        rate = 16000
        for amplitude in (250, 4000):
            samples = [
                round(amplitude * (0.15 + 0.85 * math.sin(math.pi * i / rate * 3) ** 2) * (
                    0.5 * math.sin(2 * math.pi * 140 * i / rate)
                    + 0.3 * math.sin(2 * math.pi * 700 * i / rate)
                    + 0.2 * math.sin(2 * math.pi * 1260 * i / rate)
                ))
                for i in range(rate * 2)
            ]
            with self.subTest(amplitude=amplitude), self.assertRaisesRegex(
                InvalidRecording, "No clear voice detected",
            ):
                prepare_audio(named_audio("tones.wav", pcm_wav(samples, rate)))

    def test_stationary_noise_with_silent_padding_is_rejected(self):
        rng = random.Random(42)
        samples = [0] * 16000 + [rng.randint(-3000, 3000) for _ in range(48000)] + [0] * 16000
        with self.assertRaisesRegex(InvalidRecording, "No clear voice detected"):
            prepare_audio(named_audio("noise.wav", pcm_wav(samples)))

    def test_modulated_low_frequency_rumble_is_not_recitation(self):
        # Reproduce the measured failure using a generated signal rather
        # than retaining the learner's private microphone recording.
        rate, amplitude = 16000, 220
        rng = random.Random(345)
        samples = []
        for i in range(rate * 6):
            t = i / rate
            rumble = (0.7 * math.sin(2 * math.pi * 35 * t)
                      + 0.4 * math.sin(2 * math.pi * 60 * t)
                      + 0.35 * math.sin(2 * math.pi * 80 * t)
                      + 0.1 * math.sin(2 * math.pi * 160 * t))
            envelope = 0.45 + 0.55 * math.sin(2 * math.pi * 0.6 * t) ** 2
            envelope += 1.2 * math.exp(-((t - 1.1) / 0.09) ** 2)
            samples.append(round(amplitude * rumble * envelope + rng.gauss(0, amplitude * 0.025)))
        raw = pcm_wav(samples, rate)
        self.assertEqual(prepare_wav(io.BytesIO(raw)), raw)
        with self.assertRaisesRegex(InvalidRecording, "No clear voice detected"):
            prepare_audio(named_audio("rumble.wav", raw))

    def test_quiet_spoken_voice_is_accepted(self):
        raw = speech_like_wav(amplitude=250)
        self.assertEqual(prepare_audio(named_audio("quiet.wav", raw)), raw)

    def test_irregular_quiet_room_noise_is_rejected(self):
        raw = room_noise_wav()
        self.assertEqual(prepare_wav(io.BytesIO(raw)), raw)
        with self.assertRaisesRegex(InvalidRecording, "No clear voice detected"):
            prepare_audio(named_audio("room.wav", raw))

    def test_detector_state_is_isolated_per_recording(self):
        voice = speech_like_wav()
        noise = noise_wav()
        self.assertEqual(prepare_audio(named_audio("voice.wav", voice)), voice)
        with self.assertRaises(InvalidRecording):
            prepare_audio(named_audio("noise.wav", noise))
        self.assertEqual(prepare_audio(named_audio("voice.wav", voice)), voice)

    def test_stationary_electrical_hum_does_not_count_as_speech(self):
        rate = 16000
        hum = pcm_wav([int(800 * math.sin(2 * math.pi * 60 * i / rate))
                       for i in range(rate * 4)], rate)
        with self.assertRaisesRegex(InvalidRecording, "No clear voice detected"):
            prepare_audio(named_audio("hum.wav", hum))

    def test_voiced_fixtures_are_accepted_without_changing_audio(self):
        for rate in (8000, 16000, 22050, 44100, 48000):
            for amplitude in (500, 4000):
                with self.subTest(rate=rate, amplitude=amplitude):
                    raw = speech_like_wav(rate=rate, amplitude=amplitude)
                    self.assertEqual(prepare_audio(named_audio("voice.wav", raw)), raw)

    @patch(f"{SERVICE}._speech_session", side_effect=ImportError("missing model"))
    def test_missing_detector_fails_closed(self, session):
        with self.assertRaises(RecitationUnavailable):
            prepare_audio(named_audio("voice.wav", speech_like_wav()))

    @skipUnless(shutil.which("ffmpeg"), "FFmpeg is not installed")
    def test_quiet_generated_speech_is_accepted(self):
        filters = subprocess.check_output(["ffmpeg", "-hide_banner", "-filters"], text=True)
        if " flite " not in filters:
            self.skipTest("FFmpeg has no Flite speech synthesizer")
        for volume in ("1", "0.03"):
            pcm = subprocess.check_output([
                "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin",
                "-f", "lavfi", "-i", "flite=text='This is a test recording. Please listen to my voice.':voice=slt",
                "-af", f"volume={volume}", "-ac", "1", "-ar", "16000",
                "-f", "s16le", "pipe:1",
            ], timeout=15)
            raw = pcm_wav(struct.unpack(f"<{len(pcm) // 2}h", pcm))
            with self.subTest(volume=volume):
                self.assertEqual(prepare_audio(named_audio("voice.wav", raw)), raw)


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
                # Generated speech, no Quran text or personal recording.
                source = Path(directory) / "voice.wav"
                source.write_bytes(speech_like_wav())
                path = Path(directory) / f"voice.{extension}"
                subprocess.run(
                    ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin",
                     "-i", str(source),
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
    def test_noise_only_compressed_audio_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "noise.wav"
            # Preserve the default encoder regression; exercise the low
            # bitrates that introduce the strongest envelope fluctuations.
            for amplitude in (250, 3000):
                source.write_bytes(noise_wav(amplitude=amplitude))
                for extension in ("mp3", "m4a"):
                    for bitrate in (None, "8k", "16k", "32k"):
                        path = Path(directory) / f"noise-{amplitude}-{bitrate}.{extension}"
                        options = ["-b:a", bitrate] if bitrate else []
                        subprocess.run(
                            ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin",
                             "-i", str(source), *options, str(path)], check=True, timeout=15,
                        )
                        with self.subTest(extension=extension, bitrate=bitrate, amplitude=amplitude):
                            with self.assertRaises(InvalidRecording):
                                prepare_audio(named_audio(path.name, path.read_bytes()))

    @skipUnless(shutil.which("ffmpeg"), "FFmpeg is not installed")
    def test_low_bitrate_quiet_voiced_audio_is_still_accepted(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "voice.wav"
            source.write_bytes(speech_like_wav(amplitude=500))
            for extension in ("mp3", "m4a"):
                path = Path(directory) / f"quiet.{extension}"
                subprocess.run(
                    ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin",
                     "-i", str(source), "-b:a", "8k", str(path)], check=True, timeout=15,
                )
                with self.subTest(extension=extension):
                    self.assertTrue(prepare_audio(named_audio(path.name, path.read_bytes())))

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

