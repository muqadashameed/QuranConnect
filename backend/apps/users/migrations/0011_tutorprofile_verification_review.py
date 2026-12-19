from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("users", "0010_tutorprofile_subjects"),
    ]

    operations = [
        migrations.AddField(
            model_name="tutorprofile", name="verification_submitted_at",
            field=models.DateTimeField(blank=True, null=True),
        ),
        migrations.AddField(
            model_name="tutorprofile", name="verification_reviewed_at",
            field=models.DateTimeField(blank=True, null=True),
        ),
        migrations.AddField(
            model_name="tutorprofile", name="verification_reviewed_by",
            field=models.ForeignKey(
                blank=True, null=True, on_delete=django.db.models.deletion.SET_NULL,
                related_name="reviewed_scholar_profiles", to=settings.AUTH_USER_MODEL,
            ),
        ),
        migrations.AddField(
            model_name="tutorprofile", name="verification_review_note",
            field=models.CharField(blank=True, default="", max_length=500),
        ),
    ]
