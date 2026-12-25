import uuid

from django.conf import settings
from django.db import models


class MobileTestDeposit(models.Model):
    """Idempotency record for simulated credits, never a real payment receipt."""

    wallet = models.ForeignKey("payments.Wallet", on_delete=models.CASCADE)
    request_id = models.UUIDField()
    wallet_transaction = models.OneToOneField(
        "payments.WalletTransaction", on_delete=models.CASCADE,
        related_name="mobile_test_deposit",
    )

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["wallet", "request_id"], name="mobile_test_deposit_request_unique",
            ),
        ]


class MobileMessageRequest(models.Model):
    """One logical mobile send, with its message and recipient notification."""

    conversation = models.ForeignKey("bookings.Conversation", on_delete=models.CASCADE)
    sender = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    request_id = models.UUIDField()
    message = models.OneToOneField(
        "bookings.Message", on_delete=models.CASCADE,
        related_name="mobile_send_request",
    )
    notification = models.OneToOneField(
        "notifications.Notification", on_delete=models.SET_NULL,
        related_name="mobile_message_request", null=True, blank=True,
    )

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["conversation", "sender", "request_id"],
                name="mobile_message_request_unique",
            ),
        ]


class MobileLessonCompletion(models.Model):
    """Receipt for one completed simulated award and its scholar credit."""

    job = models.OneToOneField(
        "bookings.Job", on_delete=models.CASCADE, related_name="mobile_completion",
    )
    escrow = models.OneToOneField(
        "payments.EscrowRecord", on_delete=models.CASCADE, related_name="mobile_completion",
    )
    credit = models.OneToOneField(
        "payments.WalletTransaction", on_delete=models.CASCADE,
        related_name="mobile_lesson_credit",
    )
    student_notification = models.OneToOneField(
        "notifications.Notification", on_delete=models.SET_NULL, null=True, blank=True,
        related_name="mobile_student_completion",
    )
    # The original scholar notification is the payment receipt.
    scholar_notification = models.OneToOneField(
        "notifications.Notification", on_delete=models.SET_NULL, null=True, blank=True,
        related_name="mobile_scholar_completion",
    )
    scholar_project_notification = models.OneToOneField(
        "notifications.Notification", on_delete=models.SET_NULL, null=True, blank=True,
        related_name="mobile_scholar_project_completion",
    )
    completed_at = models.DateTimeField(auto_now_add=True)


class MobileLessonReview(models.Model):
    """One verified review for one completed mobile lesson."""

    completion = models.OneToOneField(
        MobileLessonCompletion, on_delete=models.CASCADE, related_name="review",
    )
    rating = models.PositiveSmallIntegerField()
    comment = models.CharField(max_length=1000, blank=True, default="")
    notification = models.OneToOneField(
        "notifications.Notification", on_delete=models.SET_NULL, null=True, blank=True,
        related_name="mobile_lesson_review",
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=models.Q(rating__gte=1, rating__lte=5),
                name="mobile_lesson_review_rating_range",
            ),
        ]



class MobileRecitationAttempt(models.Model):
    """A learner's explicitly saved, server-scored wording practice result."""

    class Source(models.TextChoices):
        MANUAL = "manual", "Manual"
        AUTOMATIC = "automatic", "Automatic"

    student = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="mobile_recitation_attempts",
    )
    attempt_id = models.UUIDField()
    source = models.CharField(max_length=9, choices=Source.choices)
    surah = models.PositiveSmallIntegerField()
    ayah = models.PositiveSmallIntegerField()
    end_ayah = models.PositiveSmallIntegerField()
    word_match_percent = models.PositiveSmallIntegerField()
    correct_count = models.PositiveSmallIntegerField()
    different_count = models.PositiveSmallIntegerField()
    missing_count = models.PositiveSmallIntegerField()
    extra_count = models.PositiveSmallIntegerField()
    # Canonical expected Quran words only, never the learner's transcript.
    review_words = models.JSONField(default=list, blank=True)
    practiced_at = models.DateTimeField()
    saved_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-practiced_at", "-id"]
        indexes = [
            models.Index(fields=["student", "-practiced_at", "-id"], name="mobile_recitation_history_idx"),
        ]
        constraints = [
            models.UniqueConstraint(fields=["student", "attempt_id"], name="mobile_recitation_attempt_unique"),
            models.CheckConstraint(
                condition=models.Q(surah__gte=1, surah__lte=114, ayah__gte=1, ayah__lte=286,
                                   end_ayah__gte=models.F("ayah"), end_ayah__lte=286)
                & models.Q(end_ayah__lte=models.F("ayah") + 9),
                name="mobile_recitation_range_valid",
            ),
            models.CheckConstraint(
                condition=models.Q(word_match_percent__lte=100, correct_count__lte=300,
                                   different_count__lte=300, missing_count__lte=300, extra_count__lte=300),
                name="mobile_recitation_counts_valid",
            ),
            models.CheckConstraint(
                condition=models.Q(source__in=["manual", "automatic"]),
                name="mobile_recitation_source_valid",
            ),
        ]



class MobileScholarAvailability(models.Model):
    """A scholar's concrete availability window, stored as aware UTC times."""

    scholar = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="mobile_availability",
    )
    starts_at = models.DateTimeField()
    ends_at = models.DateTimeField()
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["starts_at", "pk"]
        indexes = [
            models.Index(fields=["scholar", "starts_at"], name="mobile_availability_start_idx"),
        ]
        constraints = [
            models.UniqueConstraint(
                fields=["scholar", "starts_at", "ends_at"], name="mobile_availability_unique",
            ),
            models.CheckConstraint(
                condition=models.Q(ends_at__gt=models.F("starts_at")),
                name="mobile_availability_time_valid",
            ),
        ]


class MobileLessonSchedule(models.Model):
    """One time arrangement per awarded request, independent of the wallet."""

    class Status(models.TextChoices):
        PENDING = "pending", "Pending confirmation"
        SCHEDULED = "scheduled", "Scheduled"
        CANCELLED = "cancelled", "Cancelled"
        COMPLETED = "completed", "Completed"

    job = models.OneToOneField(
        "bookings.Job", on_delete=models.CASCADE, related_name="mobile_schedule",
    )
    student = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="mobile_student_schedules",
    )
    scholar = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="mobile_scholar_schedules",
    )
    status = models.CharField(max_length=12, choices=Status.choices, default=Status.PENDING)
    starts_at = models.DateTimeField()
    ends_at = models.DateTimeField()
    # An initial pending schedule uses starts_at/ends_at. A pending change
    # holds an alternative range without moving the confirmed time.
    proposed_starts_at = models.DateTimeField(null=True, blank=True)
    proposed_ends_at = models.DateTimeField(null=True, blank=True)
    proposed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="mobile_schedule_proposals",
        null=True, blank=True,
    )
    revision = models.PositiveIntegerField(default=1)
    reminder_sent_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["starts_at", "pk"]
        indexes = [
            models.Index(fields=["student", "status", "starts_at"], name="mobile_schedule_student_idx"),
            models.Index(fields=["scholar", "status", "starts_at"], name="mobile_schedule_scholar_idx"),
            models.Index(fields=["status", "starts_at"], name="mobile_schedule_due_idx"),
        ]
        constraints = [
            models.CheckConstraint(
                condition=models.Q(ends_at__gt=models.F("starts_at"), revision__gte=1)
                & ~models.Q(student=models.F("scholar")),
                name="mobile_schedule_range_valid",
            ),
            models.CheckConstraint(
                condition=models.Q(proposed_by__isnull=True)
                | models.Q(proposed_by=models.F("student"))
                | models.Q(proposed_by=models.F("scholar")),
                name="mobile_schedule_proposer_valid",
            ),
            models.CheckConstraint(
                condition=(
                    models.Q(status="pending", proposed_by__isnull=False,
                             proposed_starts_at__isnull=True, proposed_ends_at__isnull=True)
                    | models.Q(status="scheduled", proposed_by__isnull=False,
                               proposed_starts_at__isnull=False, proposed_ends_at__isnull=False,
                               proposed_ends_at__gt=models.F("proposed_starts_at"))
                    | models.Q(status__in=["scheduled", "cancelled", "completed"], proposed_by__isnull=True,
                               proposed_starts_at__isnull=True, proposed_ends_at__isnull=True)
                ),
                name="mobile_schedule_state_valid",
            ),
        ]


class MobileLiveLesson(models.Model):
    """WebRTC signaling state for one confirmed interval (not a recording)."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    schedule = models.ForeignKey(
        MobileLessonSchedule, on_delete=models.CASCADE, related_name="live_rooms",
    )
    starts_at = models.DateTimeField()
    ends_at = models.DateTimeField()
    generation = models.PositiveIntegerField(default=1)
    offer = models.TextField(blank=True, default="")
    answer = models.TextField(blank=True, default="")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["schedule", "starts_at", "ends_at"], name="mobile_live_interval_unique",
            ),
            models.CheckConstraint(
                condition=models.Q(ends_at__gt=models.F("starts_at"), generation__gte=1),
                name="mobile_live_interval_valid",
            ),
        ]


class MobileLiveParticipant(models.Model):
    """Server-observed signaling presence, not proof of media or teaching."""

    room = models.ForeignKey(MobileLiveLesson, on_delete=models.CASCADE, related_name="participants")
    role = models.CharField(max_length=7, choices=[("student", "Student"), ("tutor", "Scholar")])
    client_id = models.UUIDField(null=True, blank=True)
    first_joined_at = models.DateTimeField(null=True, blank=True)
    last_seen_at = models.DateTimeField(null=True, blank=True)
    presence_ms = models.PositiveBigIntegerField(default=0)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["room", "role"], name="mobile_live_role_unique"),
            models.CheckConstraint(
                condition=models.Q(role__in=["student", "tutor"]),
                name="mobile_live_role_valid",
            ),
        ]
