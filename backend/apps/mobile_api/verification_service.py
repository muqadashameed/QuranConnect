import logging
from uuid import uuid4

from django.contrib.auth import get_user_model
from django.core.exceptions import ValidationError
from django.db import transaction
from django.utils import timezone

from apps.notifications.models import Notification
from apps.users.models import TutorProfile

logger = logging.getLogger(__name__)


def has_stored_document(field):
    return bool(field and field.storage.exists(field.name))


def verification_data(profile):
    state = profile.verification_status if profile else "unverified"
    return {
        "verification_status": state,
        "verified": bool(profile and profile.is_verified and state == "approved"),
        "can_submit": state in ("unverified", "rejected"),
        "higher_qualification": (profile.higher_qualification or "") if profile else "",
        "institute_name": (profile.institute_name or "") if profile else "",
        "teaching_experience": profile.teaching_experience if profile else None,
        "subjects": profile.subjects if profile else "",
        "has_certificate": bool(profile and has_stored_document(profile.certification)),
        "has_identity_image": bool(profile and has_stored_document(profile.cnic_image)),
        "submitted_at": profile.verification_submitted_at if profile else None,
        "reviewed_at": profile.verification_reviewed_at if profile else None,
        "review_note": profile.verification_review_note if profile else "",
    }


class VerificationConflict(Exception):
    pass


def _delete_documents(documents):
    for storage, name in documents:
        try:
            storage.delete(name)
        except OSError:
            logger.warning("Could not remove a replaced mobile verification document.")


def submit_verification(user, data):
    # Serialize first-time submissions even when a TutorProfile does not exist.
    written = []
    try:
        with transaction.atomic():
            locked_user = get_user_model().objects.select_for_update().get(pk=user.pk)
            if (
                locked_user.role != "tutor" or not locked_user.is_active
                or locked_user.is_banned or locked_user.is_staff or locked_user.is_superuser
            ):
                raise ValidationError("This account cannot submit scholar documents.")
            profile = TutorProfile.objects.select_for_update().filter(user=locked_user).first()
            if profile and profile.verification_status not in ("unverified", "rejected"):
                raise VerificationConflict("Your verification is already pending or approved.")
            if profile is None:
                profile = TutorProfile(user=locked_user)

            # Remove replaced files only after the new submission commits.
            old_files = []
            if profile.verification_submitted_at:
                for field in (profile.certification, profile.cnic_image):
                    if field:
                        old_files.append((field.storage, field.name))

            profile.higher_qualification = data["higher_qualification"]
            profile.institute_name = data["institute_name"]
            profile.teaching_experience = data["teaching_experience"]
            profile.subjects = data["subjects"]

            for attr in ("certification", "cnic_image"):
                uploaded, extension = data[attr]
                field = getattr(profile, attr)
                field.save(uuid4().hex + extension, uploaded, save=False)
                written.append((field.storage, field.name))

            profile.is_verified = False
            profile.verification_status = "pending"
            profile.verification_submitted_at = timezone.now()
            profile.verification_reviewed_at = None
            profile.verification_reviewed_by = None
            profile.verification_review_note = ""
            profile.save()
            if old_files:
                transaction.on_commit(lambda: _delete_documents(old_files), robust=True)
    except Exception:
        # The database transaction cannot roll back storage writes.
        _delete_documents(written)
        raise
    return profile


def can_review(user):
    return (
        user.is_active and user.is_staff and user.has_perm("users.change_tutorprofile")
    )


def review_verification(profile_id, reviewer, decision, note="", *, expected_submission):
    if not can_review(reviewer):
        raise ValidationError("Only authorized staff can review verification.")
    if decision not in ("approved", "rejected"):
        raise ValidationError("Select an approval or rejection decision.")
    note = note.strip()
    if len(note) > 500:
        raise ValidationError("Review notes must be 500 characters or fewer.")
    if decision == "rejected" and not note:
        raise ValidationError("Provide a reason so the scholar can correct the submission.")

    with transaction.atomic():
        profile = (
            TutorProfile.objects.select_for_update(of=("self",))
            .select_related("user").get(
                pk=profile_id, verification_submitted_at__isnull=False, user__role="tutor",
            )
        )
        if profile.verification_status != "pending":
            raise VerificationConflict("This submission has already been reviewed.")
        if profile.verification_submitted_at.isoformat() != expected_submission:
            raise VerificationConflict("The scholar submitted newer documents. Reload and review them first.")
        if decision == "approved":
            if not profile.user.is_active or profile.user.is_banned:
                raise ValidationError("This account is not active.")
            if not (
                profile.higher_qualification and profile.institute_name
                and profile.teaching_experience is not None
                and has_stored_document(profile.certification)
                and has_stored_document(profile.cnic_image)
            ):
                raise ValidationError("Both documents and qualification details are required.")

        profile.verification_status = decision
        profile.is_verified = decision == "approved"
        profile.verification_reviewed_at = timezone.now()
        profile.verification_reviewed_by = reviewer
        profile.verification_review_note = note
        profile.save(update_fields=[
            "verification_status", "is_verified", "verification_reviewed_at",
            "verification_reviewed_by", "verification_review_note",
        ])
        Notification.objects.create(
            user=profile.user,
            type="verification",
            title="Scholar verification approved" if profile.is_verified else "Scholar verification rejected",
            body=(
                "Your scholar documents were approved. You can now submit proposals."
                if profile.is_verified else f"Please correct your submission and try again. {note}"
            ),
        )
    return profile
