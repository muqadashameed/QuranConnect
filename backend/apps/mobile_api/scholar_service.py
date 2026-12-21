from django.db.models import Avg, Count, DecimalField, F, IntegerField, OuterRef, Q, Subquery, Value
from django.db.models.functions import Coalesce, Lower, Round
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import ValidationError

from apps.bookings.models import Job
from apps.users.models import TutorProfile

from .learning_serializers import COURSE_CHOICES, GENDER_CHOICES
from .review_service import received_reviews


def discoverable_scholars():
    """Professional directory only; never join or serialize private documents."""
    # Correlate the existing trusted review scope to each scholar. Both
    # aggregates are calculated in SQL before filtering, ordering and paging.
    reviews = (
        received_reviews(OuterRef("user_id"))
        .order_by()
        .values("completion__job__awarded_teacher_id")
    )
    decimal_rating = DecimalField(max_digits=4, decimal_places=2)
    average = reviews.annotate(value=Round(
        Avg("rating", output_field=decimal_rating), precision=2,
    )).values("value")
    count = reviews.annotate(value=Count("pk")).values("value")

    return (
        TutorProfile.objects.filter(
            user__role="tutor", user__is_active=True, user__is_banned=False,
            user__is_staff=False, user__is_superuser=False,
            is_verified=True, verification_status="approved",
        )
        .select_related("user")
        .annotate(
            average_rating=Subquery(average, output_field=decimal_rating),
            review_count=Coalesce(
                Subquery(count, output_field=IntegerField()), Value(0),
            ),
        )
        .order_by(
            F("average_rating").desc(nulls_last=True), "-review_count",
            Lower("user__first_name"), Lower("user__last_name"),
            Lower("user__username"), "pk",
        )
    )


def directory_results(student, filters):
    scholars = discoverable_scholars()
    matched_request = None

    request_id = filters.get("request_id")
    if request_id is not None:
        # Do not reveal whether another student's request exists. Only open,
        # owned requests can provide recommendation criteria.
        job = get_object_or_404(Job, pk=request_id, student=student, status="Open")
        if job.course not in COURSE_CHOICES or job.preferred_gender not in GENDER_CHOICES:
            raise ValidationError({"request_id": "This request has unsupported learning preferences."})

        # Subjects are existing verified profile text, not predictions of
        # schedule, price, willingness to teach, or an AI suitability score.
        scholars = scholars.filter(subjects__icontains=job.course)
        if job.preferred_gender != "Any":
            scholars = scholars.filter(user__gender=job.preferred_gender.lower())
        matched_request = {
            "id": job.pk, "title": job.title, "course": job.course,
            "preferred_gender": job.preferred_gender,
        }

    for term in filters.get("search", "").split():
        scholars = scholars.filter(
            Q(user__first_name__icontains=term)
            | Q(user__last_name__icontains=term)
            | Q(user__first_name="", user__last_name="", user__username__icontains=term)
        )
    if filters.get("subject"):
        scholars = scholars.filter(subjects__icontains=filters["subject"])
    if filters.get("qualification"):
        scholars = scholars.filter(higher_qualification__icontains=filters["qualification"])
    if "gender" in filters:
        scholars = scholars.filter(user__gender=filters["gender"])
    if "min_rating" in filters:
        scholars = scholars.filter(average_rating__gte=filters["min_rating"])
    return scholars, matched_request
