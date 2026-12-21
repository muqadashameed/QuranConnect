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
