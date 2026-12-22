"""Opt-in recitation wording practice against an explicitly selected Quran verse."""

from array import array
from collections import deque
import io
import logging
import math
import os
import shutil
import subprocess
import tempfile
import sys
import unicodedata
import wave
from pathlib import Path

from .ai_tutor_service import _reference

logger = logging.getLogger(__name__)
MAX_AUDIO_BYTES = 6 * 1024 * 1024
MAX_SECONDS = 60
MAX_WORDS = 300
MAX_PASSAGE_AYAHS = 10
DEFAULT_TRANSCRIPTION_MODEL = "whisper-large-v3"
DISCLAIMER = (
    "Automated transcription-based wording match, not a Tajweed pronunciation "
    "assessment. Speech recognition can make mistakes; consult a qualified teacher."
)


class InvalidRecording(Exception):
    """Unsupported, silent or malformed recording."""


class VerseNotFound(Exception):
    """The selected verse is not in the existing index."""


class RecitationUnavailable(Exception):
    """The index or transcription provider is unavailable."""


def _require_audio_activity(pcm, rate):
    """Reject silence, near-silence, DC offset and isolated clicks before ASR.

    This is an energy gate, not a voice or pronunciation classifier. Count
    at least 200 ms of nontrivial AC energy in 50 ms windows.
    """
    samples = array("h")
    samples.frombytes(pcm)
    if sys.byteorder != "little":
        samples.byteswap()
    window = max(1, rate // 20)
    active = 0
    for offset in range(0, len(samples) - window + 1, window):
        chunk = samples[offset:offset + window]
        mean = sum(chunk) / window
        variance = sum((sample - mean) ** 2 for sample in chunk) / window
        if variance >= 20 ** 2:
            active += 1
            if active >= 4:
                return
    raise InvalidRecording(
        "The recording is silent or too quiet. Try recording closer to the microphone."
    )


def prepare_wav(upload):
    """Validate and reconstruct bounded PCM audio, stripping file metadata."""
    raw = upload.read(MAX_AUDIO_BYTES + 1)
    if not raw or len(raw) > MAX_AUDIO_BYTES:
        raise InvalidRecording("Choose a WAV recording up to 6 MiB.")
    try:
        with wave.open(io.BytesIO(raw), "rb") as recording:
            rate, frames = recording.getframerate(), recording.getnframes()
            if (
                recording.getnchannels() != 1 or recording.getsampwidth() != 2
                or recording.getcomptype() != "NONE" or not 8000 <= rate <= 48000
            ):
                raise InvalidRecording("Use mono 16-bit PCM WAV, 8–48 kHz.")
            if not rate <= frames <= MAX_SECONDS * rate:
                raise InvalidRecording("Record between 1 and 60 seconds.")
            pcm = recording.readframes(frames)
            if len(pcm) != frames * 2:
                raise InvalidRecording("The recording is incomplete.")
            _require_audio_activity(pcm, rate)
        result = io.BytesIO()
        with wave.open(result, "wb") as clean:
            clean.setnchannels(1)
            clean.setsampwidth(2)
            clean.setframerate(rate)
            clean.writeframes(pcm)
        return result.getvalue()
    except (wave.Error, EOFError, OSError, ValueError):
        raise InvalidRecording("The recording is not a valid PCM WAV file.") from None


def _decode_compressed(raw, extension):
    """Decode one local MP3/M4A stream; never pass user filenames or URLs."""
    executable = shutil.which("ffmpeg")
    if executable is None:
        raise RecitationUnavailable("Install FFmpeg to import MP3 or M4A.")

    try:
        with tempfile.TemporaryDirectory(prefix="qc-recitation-") as directory:
            source = Path(directory) / f"recording.{extension}"
            source.write_bytes(raw)
            # Explicit input demuxer, local-only protocols, no external MOV
            # tracks, bounded decoding time/output, and no provider secrets in
            # the subprocess environment. A seekable file supports M4A with
            # the moov atom at the end.
            options = ["-f", "mp3"] if extension == "mp3" else [
                "-f", "mov", "-enable_drefs", "0", "-use_absolute_path", "0",
            ]
            completed = subprocess.run(
                [
                    executable, "-hide_banner", "-loglevel", "error",
                    "-nostdin", "-xerror", "-max_alloc", "67108864",
                    "-threads", "1", "-protocol_whitelist", "file,pipe",
                    *options, "-i", str(source), "-map", "0:a:0",
                    "-vn", "-sn", "-dn", "-t", str(MAX_SECONDS + 1),
                    "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le",
                    "-fs", str((MAX_SECONDS + 1) * 16000 * 2),
                    "-f", "s16le", "pipe:1",
                ],
                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL, timeout=15, check=True,
                env={"PATH": os.defpath, "LANG": "C"},
            )
    except subprocess.TimeoutExpired:
        raise InvalidRecording("The recording took too long to decode.") from None
    except subprocess.CalledProcessError:
        raise InvalidRecording("The recording is not a readable MP3 or M4A file.") from None
    except OSError:
        raise RecitationUnavailable("Audio conversion is temporarily unavailable.") from None

    pcm = completed.stdout
    # Decode one extra second rather than truncating overlong recordings
    # to a valid length. Never accept a partial sample.
    rate = 16000
    if len(pcm) % 2 or not rate * 2 <= len(pcm) <= MAX_SECONDS * rate * 2:
        raise InvalidRecording("Record between 1 and 60 seconds.")
    _require_audio_activity(pcm, rate)
    stream = io.BytesIO()
    with wave.open(stream, "wb") as clean:
        clean.setnchannels(1)
        clean.setsampwidth(2)
        clean.setframerate(rate)
        clean.writeframes(pcm)
    return stream.getvalue()


def _vad_samples(pcm, source_rate):
    """Return native-endian mono PCM at 8/16 kHz for the detector only.

    Average adjacent samples when downsampling to avoid aliasing as far as
    practical for this lightweight gate. No resampling of the uploaded
    waveform used for transcription, and no FFmpeg dependency for WAV.
    """
    samples = array("h")
    samples.frombytes(pcm)
    if sys.byteorder != "little":
        samples.byteswap()
    rate = 8000 if source_rate < 16000 else 16000
    if rate == source_rate:
        return samples, rate
    count = len(samples) * rate // source_rate
    resampled = array("h")
    for i in range(count):
        start = i * source_rate // rate
        end = (i + 1) * source_rate // rate
        resampled.append(round(sum(samples[start:end]) / (end - start)))
    return resampled, rate


def _has_periodic_voicing(samples, rate):
    """Look for repeatable pitch in near-stationary audio, not intelligibility.

    Downsample the detector's 16 kHz copy to 8 kHz. Five 40 ms frames
    with normalized autocorrelation >= 0.6 at plausible pitch lags
    provide a conservative exemption for sustained voiced recitation.
    No higher volume threshold is imposed; this is not a pitch score.
    """
    if rate == 16000:
        samples = [(samples[i] + samples[i + 1]) / 2
                   for i in range(0, len(samples) - 1, 2)]
    count = 0
    for offset in range(0, len(samples) - 319, 320):
        frame = samples[offset:offset + 320]
        mean = sum(frame) / 320
        centered = [value - mean for value in frame]
        squares = [0.0]
        for value in centered:
            squares.append(squares[-1] + value * value)
        if squares[-1] < 320 * 20 ** 2:
            continue
        # 8 kHz, lag 16–123 samples: roughly 65–500 Hz. Multiples of
        # shorter pitch periods also match; avoid a zero-lag peak.
        for lag in range(16, 124):
            cross = sum(a * b for a, b in zip(centered[:-lag], centered[lag:]))
            left = squares[320 - lag]
            right = squares[-1] - squares[lag]
            if cross > 0 and left > 0 and right > 0 and cross * cross >= 0.36 * left * right:
                count += 1
                if count >= 5:
                    return True
                break
    return False


def _is_stationary_noise(energy, samples, rate):
    """Reject flat background energy despite codec-induced frame variation."""
    active = sorted(level for level in energy if level >= 20 ** 2)
    if not active:
        return True
    lower = active[len(active) // 10]
    upper = active[(len(active) - 1) * 9 // 10]
    # Preserve the original very-flat veto for sustained hiss/hum.
    if upper <= lower * 1.21:
        return True

    # Lossy MP3/AAC compression can introduce short bursts and frame-level
    # energy variation even for stationary noise. Average contiguous 100 ms
    # blocks (five 20 ms frames); ignore padding and transitions into silence.
    smoothed = sorted(
        sum(energy[i:i + 5]) / 5
        for i in range(0, len(energy) - 4, 5)
        if all(level >= 20 ** 2 for level in energy[i:i + 5])
    )
    if len(smoothed) < 5:
        return False
    lower = smoothed[len(smoothed) // 10]
    upper = smoothed[(len(smoothed) - 1) * 9 // 10]
    # Use a wider RMS tolerance only with a second, independent check
    # for periodic voicing, so a quiet sustained vowel is not rejected
    # merely because its envelope is relatively even.
    return upper <= lower * 1.35 ** 2 and not _has_periodic_voicing(samples, rate)


def _speech_band_copy(samples, rate):
    """Second-order 150 Hz high-pass on a detector-only copy.

    Compare remaining AC power against the original to identify recordings
    dominated by low-frequency microphone/room rumble. Do not alter the
    recording played by the learner or sent for transcription.
    """
    omega = 2 * math.pi * 150 / rate
    cosine = math.cos(omega)
    alpha = math.sin(omega) / math.sqrt(2)
    norm = 1 + alpha
    b0 = (1 + cosine) / (2 * norm)
    b1, b2 = -2 * b0, b0
    a1, a2 = -2 * cosine / norm, (1 - alpha) / norm
    previous, older = samples[0], samples[0]
    last, before_last = 0.0, 0.0
    filtered = array("h")
    filtered_power = 0.0
    for sample in samples:
        value = (b0 * sample + b1 * previous + b2 * older
                 - a1 * last - a2 * before_last)
        older, previous = previous, sample
        before_last, last = last, value
        filtered_power += value * value
        filtered.append(max(-32768, min(32767, round(value))))
    total_power = sum(sample * sample for sample in samples) - sum(samples) ** 2 / len(samples)
    return filtered, filtered_power / total_power if total_power > 0 else 0.0


def _has_sustained_speech(samples, rate, detector):
    frame_size = rate // 50
    recent = deque(maxlen=30)
    for offset in range(0, len(samples) - frame_size + 1, frame_size):
        recent.append(detector.is_speech(samples[offset:offset + frame_size].tobytes(), rate))
        if sum(recent) >= 12:
            return True
    return False


def _require_speech_activity(wav_bytes):
    """Gate noise-only audio locally before either upload endpoint calls Groq.

    WebRTC VAD mode 2 distinguishes speech-like activity from many kinds of
    noise. Require at least 240 ms of voiced 20 ms frames within 600 ms,
    rather than trusting a single positive frame (e.g. startup noise).
    A very flat energy envelope is additional evidence of stationary noise.
    These thresholds are heuristics, not a Tajweed or speech-quality score.
    """
    try:
        import webrtcvad
    except ImportError:
        raise RecitationUnavailable("Voice activity detection is not configured.") from None

    with wave.open(io.BytesIO(wav_bytes), "rb") as recording:
        samples, rate = _vad_samples(
            recording.readframes(recording.getnframes()), recording.getframerate(),
        )

    frame_size = rate // 50  # 20 ms
    vad = webrtcvad.Vad(2)
    voiced = deque(maxlen=30)
    sustained = False
    energy = []
    try:
        for offset in range(0, len(samples) - frame_size + 1, frame_size):
            frame = samples[offset:offset + frame_size]
            mean = sum(frame) / frame_size
            energy.append(sum((sample - mean) ** 2 for sample in frame) / frame_size)
            # Continue measuring the envelope even after a voiced window.
            if not sustained:
                voiced.append(vad.is_speech(frame.tobytes(), rate))
                sustained = sum(voiced) >= 12
    except Exception as exc:
        logger.warning("Mobile voice activity detector unavailable (%s)", type(exc).__name__)
        raise RecitationUnavailable() from None

    # Loud stationary noise can also fool VAD; smooth over compressed
    # frame variability and look for periodic voicing before rejecting.
    rejected = not sustained or _is_stationary_noise(energy, samples, rate)
    if not rejected:
        try:
            speech_band, remaining_power = _speech_band_copy(samples, rate)
            # The real silent-emulator regression retained only ~17% of its
            # power after high-pass filtering, and mode 2 misclassified the
            # rumble as sustained speech. In this noise-dominated case only,
            # require corroboration by stricter VAD on either the original
            # or the high-passed copy. Quiet ordinary speech still uses mode 2.
            if remaining_power < 0.25:
                rejected = not (
                    _has_sustained_speech(samples, rate, webrtcvad.Vad(3))
                    or _has_sustained_speech(speech_band, rate, webrtcvad.Vad(3))
                )
        except Exception as exc:
            logger.warning("Mobile rumble check unavailable (%s)", type(exc).__name__)
            raise RecitationUnavailable() from None
    if rejected:
        raise InvalidRecording(
            "No clear voice detected. The recording may be silent or contain only background noise. "
            "Please record again in a quiet place."
        )


def prepare_audio(upload):
    """Validate WAV/MP3/M4A and reject noise-only recordings before ASR."""
    extension = Path(upload.name).suffix.lower()
    if extension == ".wav":
        wav_bytes = prepare_wav(upload)
    elif extension in {".mp3", ".m4a"}:
        raw = upload.read(MAX_AUDIO_BYTES + 1)
        if not raw or len(raw) > MAX_AUDIO_BYTES:
            raise InvalidRecording("Choose a recording up to 6 MiB.")
        wav_bytes = _decode_compressed(raw, extension[1:])
    else:
        raise InvalidRecording("Choose a WAV, MP3 or M4A recording.")
    _require_speech_activity(wav_bytes)
    return wav_bytes


def _collection():
    from django.conf import settings

    configured = os.environ.get("MOBILE_AI_TUTOR_CHROMA_PATH", "").strip()
    directory = (
        Path(configured).expanduser() if configured
        else settings.BASE_DIR / "apps" / "ai_tutor" / "chroma_db"
    )
    if not (directory / "chroma.sqlite3").is_file():
        raise RecitationUnavailable("The Quran index is not configured.")
    import chromadb

    return chromadb.PersistentClient(path=str(directory)).get_collection("islamic_knowledge")


def get_verse(surah, ayah):
    """Read the exact record, never a nearest-neighbor guess."""
    record_id = f"{surah}:{ayah}"
    try:
        result = _collection().get(ids=[record_id], include=["documents", "metadatas"])
        if not result["ids"]:
            raise VerseNotFound()
        if result["ids"] != [record_id]:
            raise RecitationUnavailable("Invalid Quran index record.")
        reference = _reference(record_id, result["documents"][0], result["metadatas"][0])
        if not reference or reference["source"] != "Quran" or not _tokens(reference["arabic"]):
            raise RecitationUnavailable("Invalid Quran index record.")
        return {
            "surah": surah, "ayah": ayah, "reference": reference["label"],
            "arabic": reference["arabic"], "excerpt": reference["excerpt"],
        }
    except (VerseNotFound, RecitationUnavailable):
        raise
    except Exception as exc:
        logger.warning("Mobile Quran index unavailable (%s)", type(exc).__name__)
        raise RecitationUnavailable() from None


def _combine_verses(verses):
    """Build a contiguous passage from canonical records, with no guessed text."""
    first, last = verses[0], verses[-1]
    if len(verses) == 1:
        return first
    return {
        "surah": first["surah"], "ayah": first["ayah"], "end_ayah": last["ayah"],
        "reference": f"Quran {first['surah']}:{first['ayah']}-{last['ayah']}",
        "arabic": " ".join(verse["arabic"] for verse in verses),
        "excerpt": "\n\n".join(verse["excerpt"] for verse in verses),
    }


def get_passage(surah, ayah, end_ayah):
    """Read each exact ayah for a bounded, same-surah range."""
    if not ayah < end_ayah < ayah + MAX_PASSAGE_AYAHS:
        raise VerseNotFound()
    verses = [get_verse(surah, number) for number in range(ayah, end_ayah + 1)]
    passage = _combine_verses(verses)
    if len(_tokens(passage["arabic"])) > MAX_WORDS:
        raise RecitationUnavailable("Unsupported passage length.")
    return passage


def transcribe(wav_bytes):
    """Send only canonical audio; do not prompt the recognizer with the target verse."""
    key = os.environ.get("GROQ_API_KEY", "").strip()
    if not key:
        raise RecitationUnavailable("The transcription provider is not configured.")
    from groq import Groq

    model = os.environ.get("MOBILE_RECITATION_MODEL", "").strip() or DEFAULT_TRANSCRIPTION_MODEL
    client = Groq(api_key=key, timeout=25.0, max_retries=0)
    response = client.audio.transcriptions.create(
        file=("recitation.wav", wav_bytes, "audio/wav"),
        model=model, language="ar", temperature=0.0, response_format="verbose_json",
    )
    # Groq exposes Whisper's segment-level estimates in verbose JSON. Abstain
    # when all segments strongly suggest non-speech, even when the decoder
    # confidently invents text. Moderate non-speech estimates additionally
    # require low transcription confidence. Preserve mixed/uncertain speech.
    # Do not drop individual words/segments or infer a Tajweed score.
    segments = getattr(response, "segments", None)
    if isinstance(segments, (list, tuple)) and segments:
        def likely_non_speech(segment):
            get = segment.get if isinstance(segment, dict) else lambda key: getattr(segment, key, None)
            probability, confidence = get("no_speech_prob"), get("avg_logprob")
            return isinstance(probability, (float, int)) and (
                probability >= 0.95
                or (
                    probability >= 0.6 and isinstance(confidence, (float, int))
                    and confidence <= -1.0
                )
            )
        if all(likely_non_speech(segment) for segment in segments):
            return ""
    return response.text


def _tokens(text):
    """Keep Arabic display words; ignore punctuation and Quranic stop symbols."""
    words, current = [], []
    for char in unicodedata.normalize("NFKC", text):
        category = unicodedata.category(char)
        if 0x06D6 <= ord(char) <= 0x06ED:
            # Quranic pause and annotation symbols are not spoken words.
            continue
        if 0x0600 <= ord(char) <= 0x06FF and category.startswith("L"):
            current.append(char)
        elif current and 0x0600 <= ord(char) <= 0x06FF and category.startswith("M"):
            current.append(char)
        else:
            if current:
                words.append("".join(current))
                current = []
    if current:
        words.append("".join(current))
    return [word for word in words if _variants(word) - {""}]


def _variants(word):
    # Uthmani and ordinary Arabic spellings differ. Retain both interpretations
    # of dagger alef, not the vocalization marks; this is NOT phonetic scoring.
    mapped = word.translate(str.maketrans("أإآٱى", "ااااي"))
    def normalize(expand):
        return "".join(
            "ا" if char == "\u0670" else char
            for char in mapped
            if char != "\u0640" and (
                unicodedata.category(char).startswith("L")
                or (expand and char == "\u0670")
            )
        )
    return {normalize(False), normalize(True)} - {""}


def compare_words(expected, heard):
    """Minimum-edit word alignment with deterministic ties and bounded work."""
    expected_words, heard_words = _tokens(expected), _tokens(heard)
    if not expected_words or len(expected_words) > MAX_WORDS or len(heard_words) > MAX_WORDS:
        raise RecitationUnavailable("Unsupported transcript or verse length.")
    if not heard_words:
        return None, []
    a = [_variants(word) for word in expected_words]
    b = [_variants(word) for word in heard_words]
    rows, cols = len(a), len(b)
    cost = [[0] * (cols + 1) for _ in range(rows + 1)]
    for i in range(rows + 1):
        cost[i][0] = i
    for j in range(cols + 1):
        cost[0][j] = j
    for i in range(1, rows + 1):
        for j in range(1, cols + 1):
            cost[i][j] = min(
                cost[i - 1][j - 1] + (not bool(a[i - 1] & b[j - 1])),
                cost[i - 1][j] + 1, cost[i][j - 1] + 1,
            )
    feedback = []
    i, j = rows, cols
    while i or j:
        matches = bool(i and j and a[i - 1] & b[j - 1])
        if i and j and cost[i][j] == cost[i - 1][j - 1] + (not matches):
            feedback.append({
                "expected": expected_words[i - 1], "heard": heard_words[j - 1],
                "status": "correct" if matches else "wrong",
            })
            i, j = i - 1, j - 1
        elif i and cost[i][j] == cost[i - 1][j] + 1:
            feedback.append({"expected": expected_words[i - 1], "heard": None, "status": "missing"})
            i -= 1
        else:
            feedback.append({"expected": None, "heard": heard_words[j - 1], "status": "extra"})
            j -= 1
    feedback.reverse()
    score = round(100 * sum(word["status"] == "correct" for word in feedback) / len(feedback))
    return score, feedback


# Exact, standalone non-Quran caption boilerplate seen in silent/noisy ASR
# results. Do not filter ordinary Arabic words or delete parts of a recitation.
# A genuinely spoken caption is also not a usable Quran recitation.
_UNRELIABLE_CAPTIONS = (
    "اشتركوا في القناة",
    "اشترك في القناة",
    "شكرا على المشاهدة",
    "ترجمة نانسي قنقر",
)


def _is_caption_only(transcript):
    heard = [_variants(word) for word in _tokens(transcript)]
    for caption in _UNRELIABLE_CAPTIONS:
        expected = [_variants(word) for word in _tokens(caption)]
        if len(heard) == len(expected) and all(a & b for a, b in zip(heard, expected)):
            return True
    return False


def _recognized_transcript(wav_bytes):
    transcript = transcribe(wav_bytes)
    if not isinstance(transcript, str) or len(transcript) > 4000:
        raise RecitationUnavailable("Invalid provider response.")
    # No recognized Arabic speech or known caption artifacts: no verse scan,
    # no displayed hallucinated transcript and no wording score.
    if not _tokens(transcript) or _is_caption_only(transcript):
        return ""
    return transcript.strip()


def result_from_transcript(verse, transcript):
    score, words = compare_words(verse["arabic"], transcript)
    return {
        "status": "analyzed" if score is not None else "no_transcript",
        "verse": verse, "transcript": transcript,
        "word_match_percent": score, "words": words, "disclaimer": DISCLAIMER,
    }


def analyze_recitation(surah, ayah, wav_bytes):
    verse = get_verse(surah, ayah)
    try:
        return result_from_transcript(verse, _recognized_transcript(wav_bytes))
    except RecitationUnavailable:
        raise
    except Exception as exc:
        logger.warning("Mobile transcription unavailable (%s)", type(exc).__name__)
        raise RecitationUnavailable() from None


MAX_CANDIDATES = 5
INDEX_PAGE_SIZE = 512
MAX_INDEX_RECORDS = 8000


def _indexed_verses():
    """Walk only Quran records, in bounded pages; never invent a verse."""
    try:
        collection = _collection()
        seen = set()
        offset = 0
        while offset <= MAX_INDEX_RECORDS:
            rows = collection.get(
                where={"source": "Quran"}, include=["documents", "metadatas"],
                limit=INDEX_PAGE_SIZE, offset=offset,
            )
            ids, documents, metadata = rows["ids"], rows["documents"], rows["metadatas"]
            if not (len(ids) == len(documents) == len(metadata) <= INDEX_PAGE_SIZE):
                raise RecitationUnavailable("Invalid Quran index page.")
            if not ids:
                break
            if offset + len(ids) > MAX_INDEX_RECORDS:
                raise RecitationUnavailable("Unexpected Quran index size.")
            for record_id, document, meta in zip(ids, documents, metadata):
                reference = _reference(record_id, document, meta)
                if reference is None or reference["source"] != "Quran":
                    continue
                if record_id in seen:
                    continue
                seen.add(record_id)
                yield {
                    "surah": reference["surah_number"], "ayah": reference["ayah_number"],
                    "reference": reference["label"], "arabic": reference["arabic"],
                    "excerpt": reference["excerpt"],
                }
            offset += len(ids)
            if len(ids) < INDEX_PAGE_SIZE:
                break
        if not seen:
            raise RecitationUnavailable("The Quran index has no usable verses.")
    except RecitationUnavailable:
        raise
    except Exception as exc:
        logger.warning("Mobile Quran detection index unavailable (%s)", type(exc).__name__)
        raise RecitationUnavailable() from None


def find_verse_candidates(transcript, verses):
    """Prefer whole-verse matches; offer conservative near matches, never certainty."""
    heard = [_variants(word) for word in _tokens(transcript)]
    if not heard:
        return [], False
    if len(heard) > MAX_WORDS:
        raise RecitationUnavailable("Unsupported transcript length.")
    heard_forms = set().union(*heard)
    exact, near = [], []
    indexed = {(verse["surah"], verse["ayah"]): verse for verse in verses}
    word_forms = {key: [_variants(word) for word in _tokens(verse["arabic"])]
                  for key, verse in indexed.items()}
    for key, verse in indexed.items():
        expected = word_forms[key]
        if not expected or len(expected) > MAX_WORDS:
            continue
        if len(expected) == len(heard) and all(a & b for a, b in zip(expected, heard)):
            exact.append(verse)
            continue
        # Short phrases, isolated shared words and partial verses are too
        # ambiguous for approximate matching. Only consider near-full matches.
        longest = max(len(expected), len(heard))
        if len(heard) < 4 or min(len(expected), len(heard)) * 100 < 70 * longest:
            continue
        # Cheap upper bound before performing the word alignment.
        overlap = sum(bool(forms & heard_forms) for forms in expected)
        if overlap < 3 or overlap * 100 < 70 * longest:
            continue
        score, words = compare_words(verse["arabic"], transcript)
        matched = sum(word["status"] == "correct" for word in words)
        if score is not None and score >= 70 and matched >= 3:
            near.append((score, verse))

    # Only exact normalized matches are accepted for multiple ayahs. Each
    # full constituent must match the next transcript words; missing index
    # records, gaps, reversed words and cross-surah boundaries cannot match.
    for surah, start in indexed:
        matched_verses = []
        offset = 0
        for ayah in range(start, start + MAX_PASSAGE_AYAHS):
            key = (surah, ayah)
            forms = word_forms.get(key)
            if not forms or offset + len(forms) > len(heard):
                break
            if not all(a & b for a, b in zip(forms, heard[offset:offset + len(forms)])):
                break
            matched_verses.append(indexed[key])
            offset += len(forms)
            if offset == len(heard):
                if len(matched_verses) > 1:
                    exact.append(_combine_verses(matched_verses))
                break

    # Identical short verses occur in different places. Show the references
    # separately and require the learner's confirmation even for exact matches.
    if exact:
        ordered = sorted(exact, key=lambda verse: (verse["surah"], verse["ayah"], verse.get("end_ayah", verse["ayah"])))
    else:
        ordered = [verse for _, verse in sorted(
            near, key=lambda item: (-item[0], item[1]["surah"], item[1]["ayah"]),
        )]
    return ordered[:MAX_CANDIDATES], len(ordered) > MAX_CANDIDATES


def detect_recitation(wav_bytes):
    """Transcribe once and retrieve possible references without calculating a result."""
    try:
        transcript = _recognized_transcript(wav_bytes)
        if not _tokens(transcript):
            return {"status": "no_transcript", "transcript": transcript,
                    "candidates": [], "more_candidates": False}
        candidates, more = find_verse_candidates(transcript, _indexed_verses())
        return {
            "status": "matches" if candidates else "no_match",
            "transcript": transcript, "candidates": candidates, "more_candidates": more,
        }
    except RecitationUnavailable:
        raise
    except Exception as exc:
        logger.warning("Mobile recitation detection unavailable (%s)", type(exc).__name__)
        raise RecitationUnavailable() from None
