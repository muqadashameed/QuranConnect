import re
from decimal import Decimal

from django.contrib.auth import get_user_model
from django.db import transaction
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import APIException, PermissionDenied

from apps.bookings.models import Conversation, Job, Proposal
from apps.notifications.models import Notification
from apps.payments.models import EscrowRecord, Wallet, WalletTransaction
from apps.users.models import TutorProfile

from .proposal_serializers import ProposalSerializer
from .wallet_service import test_deposits_enabled, wallet_summary


class AwardConflict(APIException):
    status_code = 409

    def __init__(self, detail, code="award_conflict"):
        super().__init__({"detail": detail, "code": code})


def proposed_amount(proposal):
    # The existing web model stores rates as text. Never accept an amount
    # supplied by the caller or silently round a malformed stored rate.
    rate = proposal.hourly_rate
    if not re.fullmatch(r"[0-9]{1,7}(?:\.[0-9]{1,2})?", rate):
        raise AwardConflict("This proposal has an invalid hourly rate.", "invalid_rate")
    amount = Decimal(rate)
    if amount <= 0:
        raise AwardConflict("This proposal has an invalid hourly rate.", "invalid_rate")
    return amount.quantize(Decimal("0.01"))


def award_result(student, proposal, escrow, conversation, replayed):
    return {
        "proposal": ProposalSerializer(proposal).data,
        "escrow": {
            "id": escrow.pk,
            "currency": "USD",
            "locked_amount": f"{escrow.locked_amount:.2f}",
            "state": escrow.current_state,
        },
        "conversation_id": conversation.pk,
        "wallet": wallet_summary(student),
        "replayed": replayed,
    }


@transaction.atomic
def award_proposal(student, job_id, proposal_id):
    """Award a request and reserve one hourly rate using local test funds."""
    if student.role != "student" or not test_deposits_enabled():
        raise PermissionDenied("Simulated proposal awards are not available for this account.")

    # Match proposal submission's Job-first lock order. This serializes
    # competing awards and new proposals for the same request.
    job = get_object_or_404(
        Job.objects.select_for_update(), pk=job_id, student=student,
    )
    proposal = get_object_or_404(
        Proposal.objects.select_for_update(), pk=proposal_id, job=job,
    )

    if job.status == "Awarded" and proposal.status == "Awarded" and (
        proposal.teacher_id is not None and job.awarded_teacher_id == proposal.teacher_id
    ):
        # A retry after a lost response must not debit or notify again.
        escrow = EscrowRecord.objects.filter(
            job=job, student=student, tutor_id=proposal.teacher_id,
            current_state__in=("held", "frozen"),
        ).first()
        conversation = Conversation.objects.filter(
            job=job, student=student, teacher_id=proposal.teacher_id,
        ).first()
        if escrow and conversation and EscrowRecord.objects.filter(job=job).count() == 1:
            return award_result(student, proposal, escrow, conversation, True)
        raise AwardConflict("This request already has an award requiring review.")

    if job.status != "Open" or job.awarded_teacher_id is not None:
        raise AwardConflict("This learning request is no longer open.")
    if proposal.status != "Pending":
        raise AwardConflict("Only pending proposals can be accepted.")
    if Proposal.objects.filter(job=job, status="Awarded").exists():
        raise AwardConflict("This request already has an awarded proposal.")
    if EscrowRecord.objects.filter(job=job).exists():
        raise AwardConflict("This request already has an escrow record.")

    teacher = get_user_model().objects.select_for_update().filter(
        pk=proposal.teacher_id, role="tutor", is_active=True, is_banned=False,
        is_staff=False, is_superuser=False,
    ).first()
    if teacher is None:
        raise AwardConflict("This scholar is no longer available.", "scholar_unavailable")
    profile = TutorProfile.objects.select_for_update().filter(user=teacher).first()
    if not profile or not profile.is_verified or profile.verification_status != "approved":
        raise AwardConflict("This scholar is not currently verified.", "scholar_unavailable")

    amount = proposed_amount(proposal)
    # Match the deposit service's wallet row lock. Awards for different
    # requests by the same student cannot spend the same wallet balance.
    wallet = Wallet.objects.select_for_update().filter(user=student).first()
    if wallet is None or wallet.balance < amount:
        raise AwardConflict(
            "Insufficient wallet funds. Add test funds before accepting this proposal.",
            "insufficient_funds",
        )

    wallet.balance -= amount
    wallet.save(update_fields=["balance"])
    WalletTransaction.objects.create(
        wallet=wallet, transaction_type="debit", amount=amount,
        note=f"Escrow reserved for request #{job.pk}",
    )
    escrow = EscrowRecord.objects.create(
        job=job, student=student, tutor=teacher,
        locked_amount=amount, current_state="held",
    )
    proposal.status = "Awarded"
    proposal.save(update_fields=["status"])
    Proposal.objects.filter(job=job, status="Pending").exclude(pk=proposal.pk).update(
        status="Rejected",
    )
    job.status = "Awarded"
    job.awarded_teacher = teacher
    job.save(update_fields=["status", "awarded_teacher"])
    # The conversation is shared with future messaging functionality.
    conversation, _ = Conversation.objects.get_or_create(
        job=job, teacher=teacher, defaults={"student": student},
    )
    if conversation.student_id != student.pk:
        raise AwardConflict("This request has an inconsistent conversation.")

    Notification.objects.create(
        user=teacher, type="award", title="Your proposal was accepted",
        body=f'Your proposal for "{job.title}" was accepted. USD {amount:.2f} is held in escrow.',
    )
    # ProposalSerializer reads the updated Job object from the relationship.
    proposal.job = job
    return award_result(student, proposal, escrow, conversation, False)
