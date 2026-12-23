import re
from collections import defaultdict
from decimal import Decimal

from rest_framework import serializers

from apps.payments.models import EscrowRecord, WalletTransaction

from .models import MobileLessonCompletion


MAX_TEST_DEPOSIT = Decimal("1000.00")


class TestDepositSerializer(serializers.Serializer):
    amount = serializers.DecimalField(
        max_digits=6, decimal_places=2,
        min_value=Decimal("0.01"), max_value=MAX_TEST_DEPOSIT,
    )
    request_id = serializers.UUIDField()


# Ledger notes remain unchanged for completion's original-debit integrity check.
# Resolve titles only through records belonging to the wallet's authenticated
# owner. Never expose a different student's project by trusting a note alone.
_RESERVATION = re.compile(r"Escrow reserved for request #([1-9][0-9]{0,18})")
_RELEASE = re.compile(r"Escrow released for request #[1-9][0-9]*")


def transaction_display_notes(entries, user):
    notes = {}
    reservations = {}
    credits = {}
    for entry in entries:
        match = _RESERVATION.fullmatch(entry.note)
        if entry.transaction_type == "debit" and match:
            notes[entry.pk] = "Escrow reserved"
            job_id = int(match.group(1))
            if job_id <= 9223372036854775807:
                reservations[entry.pk] = (job_id, entry.amount)
        elif entry.transaction_type == "credit" and _RELEASE.fullmatch(entry.note):
            notes[entry.pk] = "Escrow released"
            credits[entry.pk] = entry.amount

    if reservations:
        matches = defaultdict(list)
        for escrow in EscrowRecord.objects.filter(
            job_id__in={job_id for job_id, _ in reservations.values()},
            student=user, job__student=user,
        ).select_related("job"):
            matches[escrow.job_id].append(escrow)
        for entry_id, (job_id, amount) in reservations.items():
            escrows = matches[job_id]
            if len(escrows) == 1 and escrows[0].locked_amount == amount:
                title = escrows[0].job.title.strip()
                if title:
                    notes[entry_id] = f"Escrow reserved for {title}"

    if credits:
        for receipt in MobileLessonCompletion.objects.filter(
            credit_id__in=credits, credit__wallet__user=user,
            job__awarded_teacher=user, escrow__tutor=user,
        ).select_related("job", "escrow"):
            if (
                receipt.job.status == "Closed"
                and receipt.escrow.current_state == "released"
                and receipt.escrow.job_id == receipt.job_id
                and receipt.escrow.student_id == receipt.job.student_id
                and receipt.escrow.locked_amount == credits[receipt.credit_id]
            ):
                title = receipt.job.title.strip()
                if title:
                    notes[receipt.credit_id] = f"Escrow released for {title}"
    return notes


class WalletTransactionSerializer(serializers.ModelSerializer):
    note = serializers.SerializerMethodField()

    def get_note(self, obj):
        return self.context.get("display_notes", {}).get(obj.pk, obj.note)

    class Meta:
        model = WalletTransaction
        fields = ("id", "transaction_type", "amount", "note", "created_at")
        read_only_fields = fields

