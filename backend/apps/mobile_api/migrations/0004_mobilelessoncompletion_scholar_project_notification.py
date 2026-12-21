from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("mobile_api", "0003_mobilelessoncompletion"),
    ]

    operations = [
        migrations.AddField(
            model_name="mobilelessoncompletion",
            name="scholar_project_notification",
            field=models.OneToOneField(
                blank=True, null=True, on_delete=django.db.models.deletion.SET_NULL,
                related_name="mobile_scholar_project_completion",
                to="notifications.notification",
            ),
        ),
    ]
