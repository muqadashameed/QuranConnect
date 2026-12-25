from django.contrib.auth import get_user_model
from django.db import transaction
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import APIException, PermissionDenied

from apps.bookings.models import Job, Proposal
from apps.notifications.models import Notification
from apps.payments.models import EscrowRecord, WalletTransaction

from .authentication import can_use_mobile
from .live_lesson_service import clear_schedule_signals
from .models import MobileLessonCompletion
from .scheduling_service import complete_scheduled_time
from .wallet_service import MAX_BALANCE, lock_wallet, test_deposits_enabled, wallet_summary


class CompletionConflict(APIException):
    status_code = 409

    def __init__(self, detail, code="completion_conflict"):
        super().__init__({"detail": detail, "code": code})


def _locked_job(user, job_id):
    # Job-first locking matches the award, proposal and messaging services.
    queryset = Job.objects.select_for_update()
    if user.role == "student":
        queryset = queryset.filter(student=user)
    elif user.role == "tutor":
        queryset = queryset.filter(awarded_teacher=user, status__in=("Awarded", "Closed"))
    else:
        raise PermissionDenied("Lesson completion is unavailable for this account.")
    return get_object_or_404(queryset, pk=job_id)


def _records(job):
    if job.status not in ("Awarded", "Closed") or not job.awarded_teacher_id:
        raise CompletionConflict("This request has not been awarded.", "not_awarded")

    # Never pick the first of multiple escrow or award records.
    escrows = list(EscrowRecord.objects.select_for_update().filter(job=job)[:2])
    if len(escrows) != 1:
        raise CompletionConflict("This request needs escrow review.", "escrow_inconsistent")
    escrow = escrows[0]
    if (
        escrow.student_id != job.student_id
        or escrow.tutor_id != job.awarded_teacher_id
        or escrow.student_id == escrow.tutor_id
        or not escrow.locked_amount.is_finite()
        or not 0 < escrow.locked_amount <= MAX_BALANCE
    ):
        raise CompletionConflict("This request needs escrow review.", "escrow_inconsistent")

    awards = list(Proposal.objects.filter(job=job, status="Awarded").values_list("teacher_id", flat=True)[:2])
    if awards != [job.awarded_teacher_id]:
        raise CompletionConflict("This request needs award review.", "award_inconsistent")

    # Verify the original mobile award's debit exists. An independently
    # created escrow row alone must never mint simulated wallet funds.
    reserved = WalletTransaction.objects.filter(
        wallet__user_id=job.student_id, transaction_type="debit",
        amount=escrow.locked_amount, note=f"Escrow reserved for request #{job.pk}",
    )
    if reserved.count() != 1:
        raise CompletionConflict("The original wallet reservation needs review.", "reservation_inconsistent")

    teacher = get_user_model().objects.select_for_update().get(pk=escrow.tutor_id)
    if teacher.role != "tutor":
        raise CompletionConflict("The selected scholar needs account review.", "scholar_unavailable")

    receipt = MobileLessonCompletion.objects.select_related("credit__wallet").filter(job=job).first()
    if receipt is not None and (
        receipt.escrow_id != escrow.pk
        or escrow.current_state != "released"
        or job.status != "Closed"
        or receipt.credit.wallet.user_id != teacher.pk
        or receipt.credit.transaction_type != "credit"
        or receipt.credit.amount != escrow.locked_amount
    ):
        raise CompletionConflict("This completion receipt needs review.", "completion_inconsistent")

    return escrow, teacher, receipt


def _blocker(user, job, escrow, teacher, receipt):
    if receipt is not None:
        return ("already_completed", "This lesson is already completed.")
    if escrow.current_state == "frozen":
        return ("escrow_frozen", "This escrow is frozen and needs review.")
    if escrow.current_state == "refunded":
        return ("escrow_refunded", "This escrow was refunded.")
    if escrow.current_state == "released":
        return ("escrow_released", "This escrow was already released.")
    if job.status != "Awarded" or escrow.current_state != "held":
        return ("completion_conflict", "This request cannot be completed in its current state.")
    if not can_use_mobile(teacher):
        return ("scholar_unavailable", "The selected scholar is unavailable; escrow needs review.")
    if not test_deposits_enabled():
        return ("simulation_disabled", "Simulated lesson completion is disabled.")
    if user.role != "student":
        return ("student_confirmation_required", "The student must confirm lesson completion.")
    return None


def _result(user, job, escrow, teacher, receipt, replayed=False):
    blocker = _blocker(user, job, escrow, teacher, receipt)
    return {
        "request_id": job.pk,
        "request_title": job.title,
        "request_status": job.status,
        "scholar_name": teacher.get_full_name() or teacher.username,
        "escrow": {
            "id": escrow.pk,
            "currency": "USD",
            "locked_amount": f"{escrow.locked_amount:.2f}",
            "state": escrow.current_state,
        },
        "can_complete": blocker is None,
        "blocker_code": blocker[0] if blocker else None,
        "blocker_message": blocker[1] if blocker else None,
        "completed_at": receipt.completed_at if receipt else None,
        "wallet": wallet_summary(user),
        "replayed": replayed,
    }


@transaction.atomic
def lesson_completion_status(user, job_id):
    job = _locked_job(user, job_id)
    escrow, teacher, receipt = _records(job)
    return _result(user, job, escrow, teacher, receipt)


@transaction.atomic
def complete_lesson(student, job_id):
    """Release an already reserved amount once, using only local simulated funds."""
    if student.role != "student" or not test_deposits_enabled():
        raise PermissionDenied("Only students can confirm simulated lesson completion.")

    job = _locked_job(student, job_id)
    escrow, teacher, receipt = _records(job)
    if receipt is not None:
        # A confirmed completion can be replayed even when its chat is closed.
        return _result(student, job, escrow, teacher, receipt, replayed=True)

    blocker = _blocker(student, job, escrow, teacher, receipt)
    if blocker is not None:
        raise CompletionConflict(blocker[1], blocker[0])

    wallet = lock_wallet(teacher)
    amount = escrow.locked_amount
    if wallet.balance + amount > MAX_BALANCE:
        raise CompletionConflict("The scholar wallet balance limit would be exceeded.", "wallet_limit")

    wallet.balance += amount
    wallet.save(update_fields=["balance"])
    credit = WalletTransaction.objects.create(
        wallet=wallet, transaction_type="credit", amount=amount,
        note=f"Escrow released for request #{job.pk}",
    )
    # The student's wallet was debited at award. Do not debit it again.
    escrow.current_state = "released"
    escrow.save(update_fields=["current_state", "updated_at"])
    job.status = "Closed"
    job.save(update_fields=["status"])
    student_alert = Notification.objects.create(
        user=student, type="completion", title="Lesson completed",
        body=f'You confirmed "{job.title}". Simulated USD {amount:.2f} was released to your scholar.',
    )
    project_alert = Notification.objects.create(
        user=teacher, type="completion", title="Project completed",
        body=f'The student confirmed completion of "{job.title}".',
    )
    scholar_alert = Notification.objects.create(
        user=teacher, type="completion", title="Payment received",
        body=f'Simulated USD {amount:.2f} for "{job.title}" is now available in your wallet.',
    )
    receipt = MobileLessonCompletion.objects.create(
        job=job, escrow=escrow, credit=credit,
        student_notification=student_alert, scholar_notification=scholar_alert,
        scholar_project_notification=project_alert,
    )
    complete_scheduled_time(job)
    schedule = getattr(job, "mobile_schedule", None)
    if schedule is not None:
        clear_schedule_signals(schedule)
    return _result(student, job, escrow, teacher, receipt)

