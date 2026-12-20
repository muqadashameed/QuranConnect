from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("mobile_api", "0001_initial"),
        ("bookings", "0006_delete_notification"),
        ("notifications", "0002_notification_proposal"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.CreateModel(
            name="MobileMessageRequest",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True,
                                           serialize=False, verbose_name="ID")),
                ("request_id", models.UUIDField()),
                ("conversation", models.ForeignKey(
                    on_delete=django.db.models.deletion.CASCADE, to="bookings.conversation",
                )),
                ("sender", models.ForeignKey(
                    on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL,
                )),
                ("message", models.OneToOneField(
                    on_delete=django.db.models.deletion.CASCADE,
                    related_name="mobile_send_request", to="bookings.message",
                )),
                ("notification", models.OneToOneField(
                    blank=True, null=True, on_delete=django.db.models.deletion.SET_NULL,
                    related_name="mobile_message_request", to="notifications.notification",
                )),
            ],
            options={
                "constraints": [
                    models.UniqueConstraint(
                        fields=("conversation", "sender", "request_id"),
                        name="mobile_message_request_unique",
                    ),
                ],
            },
        ),
    ]
