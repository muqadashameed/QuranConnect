"""Opt-in recitation wording practice against an explicitly selected Quran verse."""

import io
import logging
import os
import unicodedata
import wave
from pathlib import Path

from .ai_tutor_service import _reference

logger = logging.getLogger(__name__)
MAX_AUDIO_BYTES = 6 * 1024 * 1024
MAX_SECONDS = 60
MAX_WORDS = 300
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
            if len(pcm) != frames * 2 or not any(pcm):
                raise InvalidRecording("The recording is incomplete or silent.")
        result = io.BytesIO()
        with wave.open(result, "wb") as clean:
            clean.setnchannels(1)
            clean.setsampwidth(2)
            clean.setframerate(rate)
            clean.writeframes(pcm)
        return result.getvalue()
    except (wave.Error, EOFError, OSError, ValueError):
        raise InvalidRecording("The recording is not a valid PCM WAV file.") from None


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
        model=model, language="ar", temperature=0.0, response_format="json",
    )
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


def analyze_recitation(surah, ayah, wav_bytes):
    verse = get_verse(surah, ayah)
    try:
        transcript = transcribe(wav_bytes)
        if not isinstance(transcript, str) or len(transcript) > 4000:
            raise RecitationUnavailable("Invalid provider response.")
        transcript = transcript.strip()
        score, words = compare_words(verse["arabic"], transcript)
        return {
            "status": "analyzed" if score is not None else "no_transcript",
            "verse": verse, "transcript": transcript,
            "word_match_percent": score, "words": words, "disclaimer": DISCLAIMER,
        }
    except RecitationUnavailable:
        raise
    except Exception as exc:
        logger.warning("Mobile transcription unavailable (%s)", type(exc).__name__)
        raise RecitationUnavailable() from None
