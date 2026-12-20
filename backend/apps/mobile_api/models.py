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
