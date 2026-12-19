from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("notifications", "0002_notification_proposal"),
    ]

    operations = [
        migrations.AlterField(
            model_name="notification", name="type",
            field=models.CharField(
                choices=[
                    ("proposal", "Proposal"), ("award", "Award"),
                    ("message", "Message"), ("dispute", "Dispute"),
                    ("verification", "Verification"),
                ],
                max_length=20,
            ),
        ),
    ]
