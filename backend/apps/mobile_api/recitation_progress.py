"""Explicitly saved, private practice history. No audio or raw transcript storage."""

from collections import Counter
from datetime import datetime, time, timedelta
from uuid import uuid4

from django.core import signing
from django.db.models import Avg, Count, Max
from django.db.models.functions import TruncDate
from django.utils import timezone

from .models import MobileRecitationAttempt
from .recitation_progress_serializers import HistoryClaimsSerializer

HISTORY_SALT = "quranconnect.mobile.recitation.history.v1"
HISTORY_TTL = 15 * 60


class InvalidHistoryToken(Exception):
    pass


class HistoryConflict(Exception):
    pass


def with_history_token(user, result, *, source, attempt_id=None, practiced_at=None):
    """Offer an opt-in save token only for a completed student word comparison."""
    if (user.role != "student" or result.get("status") != "analyzed"
            or result.get("word_match_percent") is None):
        return result
    counts = Counter(word["status"] for word in result["words"])
    review = {}
    for word in result["words"]:
        status = word["status"]
        if status not in {"missing", "wrong"}:
            continue
        # Only canonical expected words. Never include the recognized text,
        # including for extra words that have no canonical counterpart.
        expected = word["expected"]
        row = review.setdefault(expected, {
            "word": expected, "missing_count": 0, "different_count": 0,
        })
        row["missing_count" if status == "missing" else "different_count"] += 1
    verse = result["verse"]
    claims = {
        "attempt_id": str(attempt_id or uuid4()),
        "source": source,
        "surah": verse["surah"],
        "ayah": verse["ayah"],
        "end_ayah": verse.get("end_ayah", verse["ayah"]),
        "word_match_percent": result["word_match_percent"],
        "correct_count": counts["correct"],
        "different_count": counts["wrong"],
        "missing_count": counts["missing"],
        "extra_count": counts["extra"],
        "review_words": sorted(review.values(), key=lambda row: row["word"]),
        "practiced_at": practiced_at or timezone.now().isoformat(),
    }
    # An unusable progress token must not invalidate an otherwise valid
    # practice result. Only canonical, bounded, internally consistent data
    # may become history; no provider-specific or learner text is included.
    serializer = HistoryClaimsSerializer(data=claims)
    if not serializer.is_valid():
        return result
    return {
        **result,
        "history_token": signing.dumps(
            {"user": str(user.pk), "claims": claims}, salt=HISTORY_SALT, compress=True,
        ),
    }


def save_history(user, token):
    """Verify authenticity/ownership and save one immutable logical attempt."""
    try:
        payload = signing.loads(token, salt=HISTORY_SALT, max_age=HISTORY_TTL)
        if not isinstance(payload, dict) or payload.get("user") != str(user.pk):
            raise signing.BadSignature()
        serializer = HistoryClaimsSerializer(data=payload.get("claims"))
        if not serializer.is_valid():
            raise signing.BadSignature()
        claims = dict(serializer.validated_data)
        if claims["practiced_at"] > timezone.now() + timedelta(seconds=5):
            raise signing.BadSignature()
    except (signing.BadSignature, TypeError, ValueError, KeyError):
        raise InvalidHistoryToken() from None
    attempt_id = claims.pop("attempt_id")
    attempt, created = MobileRecitationAttempt.objects.get_or_create(
        student=user, attempt_id=attempt_id, defaults=claims,
    )
    if not created and any(getattr(attempt, key) != value for key, value in claims.items()):
        # One recording/detection is one attempt. A second confirmation of
        # that recording cannot overwrite the first saved result or inflate
        # progress. A genuine repeat recording gets a fresh attempt ID.
        raise HistoryConflict()
    return attempt, created


def history_data(attempt):
    reference = f"Quran {attempt.surah}:{attempt.ayah}"
    if attempt.end_ayah != attempt.ayah:
        reference += f"-{attempt.end_ayah}"
    return {
        "id": str(attempt.attempt_id),
        "source": attempt.source,
        "surah": attempt.surah,
        "ayah": attempt.ayah,
        "end_ayah": attempt.end_ayah,
        "reference": reference,
        "word_match_percent": attempt.word_match_percent,
        "correct_count": attempt.correct_count,
        "different_count": attempt.different_count,
        "missing_count": attempt.missing_count,
        "extra_count": attempt.extra_count,
        "review_words": attempt.review_words,
        "practiced_at": attempt.practiced_at,
        "saved_at": attempt.saved_at,
    }


def _average(value):
    return round(float(value), 1) if value is not None else None


def _streaks(days, today):
    """Calendar-day streak; yesterday is still active until today ends."""
    active = set(days)
    current = 0
    day = today if today in active else today - timedelta(days=1)
    while day in active:
        current += 1
        day -= timedelta(days=1)
    longest = run = 0
    previous = None
    for day in sorted(active):
        run = run + 1 if previous is not None and day == previous + timedelta(days=1) else 1
        longest = max(longest, run)
        previous = day
    return current, longest


def progress_summary(user, zone, *, now=None):
    """Lifetime saved-attempt metrics and seven local calendar days."""
    now = now or timezone.now()
    today = now.astimezone(zone).date()
    attempts = MobileRecitationAttempt.objects.filter(student=user, practiced_at__lte=now)
    totals = attempts.aggregate(
        total_attempts=Count("pk"),
        average=Avg("word_match_percent"),
        best=Max("word_match_percent"),
        last=Max("practiced_at"),
    )
    # Count distinct referenced ayahs, not scores or mastery. Overlapping
    # passages/retries do not inflate coverage.
    ayahs = set()
    ranges = attempts.order_by().values_list("surah", "ayah", "end_ayah").distinct()
    for surah, start, end in ranges.iterator(chunk_size=500):
        ayahs.update((surah, ayah) for ayah in range(start, end + 1))

    daily = {
        row["day"]: row
        for row in attempts.order_by().annotate(day=TruncDate("practiced_at", tzinfo=zone))
        .values("day").annotate(attempts=Count("pk"), average=Avg("word_match_percent"))
        .order_by("day")
    }
    current, longest = _streaks(daily, today)
    weekly = []
    for offset in range(6, -1, -1):
        date = today - timedelta(days=offset)
        row = daily.get(date)
        weekly.append({
            "date": date.isoformat(),
            "attempts": row["attempts"] if row else 0,
            "average_word_match_percent": _average(row["average"]) if row else None,
        })

    # A recent, actionable review list; group exact canonical expected-word
    # spellings. This measures recognition differences, not pronunciation.
    start = datetime.combine(today - timedelta(days=29), time.min, tzinfo=zone)
    review = {}
    for words in attempts.filter(practiced_at__gte=start).order_by().values_list(
        "review_words", flat=True,
    ).iterator(chunk_size=500):
        for word in words:
            row = review.setdefault(word["word"], {
                "word": word["word"], "missing_count": 0, "different_count": 0,
            })
            row["missing_count"] += word["missing_count"]
            row["different_count"] += word["different_count"]
    top_words = sorted(
        review.values(), key=lambda row: (-(row["missing_count"] + row["different_count"]), row["word"]),
    )[:10]
    return {
        "timezone": str(zone),
        "as_of": today.isoformat(),
        "total_attempts": totals["total_attempts"],
        "distinct_ayahs": len(ayahs),
        "average_word_match_percent": _average(totals["average"]),
        "best_word_match_percent": totals["best"],
        "last_practiced_at": totals["last"],
        "current_streak_days": current,
        "longest_streak_days": longest,
        "weekly": weekly,
        "review_words_last_30_days": top_words,
    }
