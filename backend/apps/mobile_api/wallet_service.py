from decimal import Decimal

from django.conf import settings
from django.db import transaction
from django.db.models import Sum
from rest_framework.exceptions import APIException, PermissionDenied, ValidationError

from apps.payments.models import EscrowRecord, Wallet, WalletTransaction

from .models import MobileTestDeposit


ZERO = Decimal("0.00")
MAX_BALANCE = Decimal("99999999.99")


class DepositConflict(APIException):
    status_code = 409
    default_detail = "This deposit request ID has already been used with another amount."
    default_code = "deposit_conflict"


def test_deposits_enabled():
    # This switch is defined only in the isolated mobile-development settings.
    return (
        settings.ROOT_URLCONF == "config.mobile_dev_urls"
        and bool(getattr(settings, "MOBILE_DEV_ALLOW_TEST_DEPOSITS", False))
    )


def wallet_summary(user):
    wallet = Wallet.objects.filter(user=user).first()
    party = "student" if user.role == "student" else "tutor"
    held = EscrowRecord.objects.filter(
        **{party: user}, current_state__in=("held", "frozen"),
    ).aggregate(total=Sum("locked_amount"))["total"] or ZERO

    return {
        "currency": "USD",
        "available_balance": f"{(wallet.balance if wallet else ZERO):.2f}",
        "held_balance": f"{held:.2f}",
        "can_add_test_funds": user.role == "student" and test_deposits_enabled(),
    }


def lock_wallet(user):
    """Create a missing wallet safely, then acquire the row lock for writes."""
    wallet, _ = Wallet.objects.get_or_create(user=user)
    return Wallet.objects.select_for_update().get(pk=wallet.pk)


@transaction.atomic
def add_test_funds(user, amount, request_id):
    if user.role != "student" or not test_deposits_enabled():
        raise PermissionDenied("Test deposits are not available for this account.")

    wallet = lock_wallet(user)
    previous = (
        MobileTestDeposit.objects.select_related("wallet_transaction")
        .filter(wallet=wallet, request_id=request_id).first()
    )
    if previous:
        if previous.wallet_transaction.amount != amount:
            raise DepositConflict()
        return previous.wallet_transaction, True

    if wallet.balance + amount > MAX_BALANCE:
        raise ValidationError({"amount": "The wallet balance limit would be exceeded."})

    wallet.balance += amount
    wallet.save(update_fields=["balance"])
    entry = WalletTransaction.objects.create(
        wallet=wallet,
        transaction_type="credit",
        amount=amount,
        note="Simulated test deposit",
    )
    MobileTestDeposit.objects.create(
        wallet=wallet, request_id=request_id, wallet_transaction=entry,
    )
    return entry, False
