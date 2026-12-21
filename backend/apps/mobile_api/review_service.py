from decimal import Decimal, ROUND_HALF_UP

from django.db import transaction
from django.db.models import Count, F, Sum
from rest_framework.exceptions import APIException, PermissionDenied

from apps.notifications.models import Notification

from .completion_service import _locked_job, _records
from .models import MobileLessonReview
from .review_serializers import LessonReviewSerializer


class ReviewConflict(APIException):
    status_code = 409

    def __init__(self, detail, code):
        super().__init__({"detail": detail, "code": code})


def received_reviews(scholar):
    """Only valid, owned completion-linked reviews contribute to the rating."""
    return MobileLessonReview.objects.filter(
        completion__job__awarded_teacher=scholar,
        completion__job__student__role="student",
        completion__job__status="Closed",
        completion__escrow__current_state="released",
        completion__escrow__job_id=F("completion__job_id"),
        completion__escrow__student_id=F("completion__job__student_id"),
        completion__escrow__tutor=scholar,
        completion__credit__wallet__user=scholar,
        completion__credit__transaction_type="credit",
        completion__credit__amount=F("completion__escrow__locked_amount"),
        completion__credit__amount__gt=0,
    ).exclude(
        completion__job__student=scholar,
    ).select_related("completion__job__student").order_by("-created_at", "-pk")


def rating_summary(queryset):
    totals = queryset.aggregate(count=Count("pk"), total=Sum("rating"))
    count = totals["count"]
    average = (
        (Decimal(totals["total"]) / count).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
        if count else None
    )
    return {"average_rating": f"{average:.2f}" if average is not None else None,
            "review_count": count}


def _status(user, job, teacher, receipt, review, replayed=False):
    if receipt is None:
        blocker_code = "lesson_not_completed"
        blocker_message = "The lesson must be completed before it can be reviewed."
    elif review is not None:
        blocker_code = "already_reviewed"
        blocker_message = "This project already has a review."
    elif user.role != "student":
        blocker_code = "student_review_required"
        blocker_message = "Only the student can review this completed project."
    else:
        blocker_code = blocker_message = None

    return {
        "request_id": job.pk,
        "request_title": job.title,
        "scholar_name": teacher.get_full_name() or teacher.username,
        "can_review": blocker_code is None,
        "blocker_code": blocker_code,
        "blocker_message": blocker_message,
        "review": LessonReviewSerializer(review).data if review is not None else None,
        "rating_summary": rating_summary(received_reviews(teacher)),
        "replayed": replayed,
    }


def _existing_review(receipt):
    if receipt is None:
        return None
    return MobileLessonReview.objects.select_related("completion__job__student").filter(
        completion=receipt,
    ).first()


@transaction.atomic
def lesson_review_status(user, job_id):
    # Same participant scope, job-first locking and verified receipt checks
    # as the completion service. Never rely on "Closed" alone.
    job = _locked_job(user, job_id)
    _, teacher, receipt = _records(job)
    return _status(user, job, teacher, receipt, _existing_review(receipt))


@transaction.atomic
def submit_lesson_review(student, job_id, rating, comment):
    if student.role != "student":
        raise PermissionDenied("Only students can submit lesson reviews.")
    job = _locked_job(student, job_id)
    _, teacher, receipt = _records(job)
    if receipt is None:
        raise ReviewConflict("Complete the lesson before submitting a review.", "lesson_not_completed")

    existing = _existing_review(receipt)
    if existing is not None:
        if existing.rating != rating or existing.comment != comment:
            raise ReviewConflict("This project already has a review.", "already_reviewed")
        # Same normalized payload is a retry, not a second review.
        return _status(student, job, teacher, receipt, existing, replayed=True)

    alert = Notification.objects.create(
        user=teacher, type="review", title="New scholar review",
        body=f'You received a {rating}-star review for "{job.title}".',
    )
    review = MobileLessonReview.objects.create(
        completion=receipt, rating=rating, comment=comment, notification=alert,
    )
    return _status(student, job, teacher, receipt, review)
