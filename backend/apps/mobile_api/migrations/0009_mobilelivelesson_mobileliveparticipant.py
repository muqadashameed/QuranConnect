import uuid

import django.db.models.deletion
from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [
        ("mobile_api", "0008_mobilelessonschedule_mobilescholaravailability"),
    ]

    operations = [
        migrations.CreateModel(
            name="MobileLiveLesson",
            fields=[
                ("id", models.UUIDField(default=uuid.uuid4, editable=False, primary_key=True, serialize=False)),
                ("starts_at", models.DateTimeField()),
                ("ends_at", models.DateTimeField()),
                ("generation", models.PositiveIntegerField(default=1)),
                ("offer", models.TextField(blank=True, default="")),
                ("answer", models.TextField(blank=True, default="")),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("schedule", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE,
                                               related_name="live_rooms", to="mobile_api.mobilelessonschedule")),
            ],
            options={"constraints": [
                models.UniqueConstraint(fields=("schedule", "starts_at", "ends_at"), name="mobile_live_interval_unique"),
                models.CheckConstraint(
                    condition=models.Q(ends_at__gt=models.F("starts_at"), generation__gte=1),
                    name="mobile_live_interval_valid",
                ),
            ]},
        ),
        migrations.CreateModel(
            name="MobileLiveParticipant",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                ("role", models.CharField(choices=[("student", "Student"), ("tutor", "Scholar")], max_length=7)),
                ("client_id", models.UUIDField(blank=True, null=True)),
                ("first_joined_at", models.DateTimeField(blank=True, null=True)),
                ("last_seen_at", models.DateTimeField(blank=True, null=True)),
                ("presence_ms", models.PositiveBigIntegerField(default=0)),
                ("room", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE,
                                           related_name="participants", to="mobile_api.mobilelivelesson")),
            ],
            options={"constraints": [
                models.UniqueConstraint(fields=("room", "role"), name="mobile_live_role_unique"),
                models.CheckConstraint(condition=models.Q(role__in=["student", "tutor"]),
                                       name="mobile_live_role_valid"),
            ]},
        ),
    ]
