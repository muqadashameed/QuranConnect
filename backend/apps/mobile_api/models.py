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
