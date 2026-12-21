from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("notifications", "0004_completion_notification_type"),
    ]

    operations = [
        migrations.AlterField(
            model_name="notification",
            name="type",
            field=models.CharField(
                max_length=20,
                choices=[
                    ("proposal", "Proposal"), ("award", "Award"),
                    ("message", "Message"), ("dispute", "Dispute"),
                    ("verification", "Verification"), ("completion", "Lesson completion"),
                    ("review", "Scholar review"),
                ],
            ),
        ),
    ]
