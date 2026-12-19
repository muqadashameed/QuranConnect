from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("notifications", "0001_initial"),
        ("bookings", "0006_delete_notification"),
    ]

    operations = [
        migrations.AddField(
            model_name="notification",
            name="proposal",
            field=models.OneToOneField(
                blank=True,
                null=True,
                on_delete=django.db.models.deletion.SET_NULL,
                related_name="submission_notification",
                to="bookings.proposal",
            ),
        ),
    ]
