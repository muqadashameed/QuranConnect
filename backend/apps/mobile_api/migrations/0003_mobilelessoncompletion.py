from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("mobile_api", "0002_mobilemessagerequest"),
        ("notifications", "0003_completion_notification_type"),
        ("payments", "0002_escrowrecord"),
        ("bookings", "0006_delete_notification"),
    ]

    operations = [
        migrations.CreateModel(
            name="MobileLessonCompletion",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True,
                                           serialize=False, verbose_name="ID")),
                ("job", models.OneToOneField(
                    on_delete=django.db.models.deletion.CASCADE,
                    related_name="mobile_completion", to="bookings.job",
                )),
                ("escrow", models.OneToOneField(
                    on_delete=django.db.models.deletion.CASCADE,
                    related_name="mobile_completion", to="payments.escrowrecord",
                )),
                ("credit", models.OneToOneField(
                    on_delete=django.db.models.deletion.CASCADE,
                    related_name="mobile_lesson_credit", to="payments.wallettransaction",
                )),
                ("student_notification", models.OneToOneField(
                    blank=True, null=True, on_delete=django.db.models.deletion.SET_NULL,
                    related_name="mobile_student_completion", to="notifications.notification",
                )),
                ("scholar_notification", models.OneToOneField(
                    blank=True, null=True, on_delete=django.db.models.deletion.SET_NULL,
                    related_name="mobile_scholar_completion", to="notifications.notification",
                )),
                ("completed_at", models.DateTimeField(auto_now_add=True)),
            ],
        ),
    ]
