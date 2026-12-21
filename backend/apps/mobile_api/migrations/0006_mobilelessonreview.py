from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("mobile_api", "0005_split_legacy_completion_alerts"),
        ("notifications", "0005_review_notification_type"),
    ]

    operations = [
        migrations.CreateModel(
            name="MobileLessonReview",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True,
                                           serialize=False, verbose_name="ID")),
                ("completion", models.OneToOneField(
                    on_delete=django.db.models.deletion.CASCADE,
                    related_name="review", to="mobile_api.mobilelessoncompletion",
                )),
                ("rating", models.PositiveSmallIntegerField()),
                ("comment", models.CharField(blank=True, default="", max_length=1000)),
                ("notification", models.OneToOneField(
                    blank=True, null=True, on_delete=django.db.models.deletion.SET_NULL,
                    related_name="mobile_lesson_review", to="notifications.notification",
                )),
                ("created_at", models.DateTimeField(auto_now_add=True)),
            ],
            options={
                "constraints": [
                    models.CheckConstraint(
                        condition=models.Q(rating__gte=1, rating__lte=5),
                        name="mobile_lesson_review_rating_range",
                    ),
                ],
            },
        ),
    ]
