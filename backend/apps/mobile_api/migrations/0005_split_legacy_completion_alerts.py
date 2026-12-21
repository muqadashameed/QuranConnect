from django.db import migrations


def split_legacy_alerts(apps, schema_editor):
    Receipt = apps.get_model("mobile_api", "MobileLessonCompletion")
    Notification = apps.get_model("notifications", "Notification")
    db = schema_editor.connection.alias
    # Only upgrade intact receipts with their original recipient's payment
    # alert. Do not resurrect deleted alerts or infer completion from a note.
    receipts = Receipt.objects.using(db).filter(
        scholar_project_notification__isnull=True,
        scholar_notification__type="completion",
        scholar_notification__title="Lesson payment released",
    ).select_related("job", "escrow", "credit__wallet", "scholar_notification")

    for receipt in receipts.iterator():
        job, escrow, credit = receipt.job, receipt.escrow, receipt.credit
        payment = receipt.scholar_notification
        if (
            job.status != "Closed" or escrow.current_state != "released"
            or not job.student_id or not job.awarded_teacher_id
            or job.student_id == job.awarded_teacher_id
            or escrow.job_id != job.pk or escrow.student_id != job.student_id
            or escrow.tutor_id != job.awarded_teacher_id
            or credit.wallet.user_id != escrow.tutor_id
            or credit.transaction_type != "credit"
            or credit.amount != escrow.locked_amount or credit.amount <= 0
            or payment.user_id != escrow.tutor_id
        ):
            continue
        payment.title = "Payment received"
        payment.body = f'Simulated USD {credit.amount:.2f} for "{job.title}" is now available in your wallet.'
        # Preserve read status and time of the original payment alert.
        payment.save(using=db, update_fields=["title", "body"])
        project = Notification.objects.using(db).create(
            user_id=escrow.tutor_id, type="completion", title="Project completed",
            body=f'The student confirmed completion of "{job.title}".',
        )
        # Show the actual completion time, not the migration execution time.
        Notification.objects.using(db).filter(pk=project.pk).update(created_at=receipt.completed_at)
        receipt.scholar_project_notification_id = project.pk
        receipt.save(using=db, update_fields=["scholar_project_notification"])


class Migration(migrations.Migration):
    dependencies = [
        ("mobile_api", "0004_mobilelessoncompletion_scholar_project_notification"),
    ]

    # This data migration intentionally has no reverse: reversing would
    # discard real notification history and read status.
    operations = [migrations.RunPython(split_legacy_alerts)]
