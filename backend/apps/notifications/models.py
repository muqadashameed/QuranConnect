from django.conf import settings
from django.db import models


class Notification(models.Model):
    TYPE_CHOICES = [
        ("proposal", "Proposal"),
        ("award", "Award"),
        ("message", "Message"),
        ("dispute", "Dispute"),
        ("verification", "Verification"),
        ("completion", "Lesson completion"),
        ("review", "Scholar review"),
        ("schedule", "Lesson scheduling"),
    ]

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="notifications",
    )
    type = models.CharField(max_length=20, choices=TYPE_CHOICES)
    title = models.CharField(max_length=255)
    body = models.TextField()
    is_read = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)

    # Older web notifications have no linked proposal. A new mobile proposal
    # can generate at most one submission notification.
    proposal = models.OneToOneField(
        "bookings.Proposal",
        null=True,
        blank=True,
        on_delete=models.SET_NULL,
        related_name="submission_notification",
    )

    def __str__(self):
        return f"{self.user.username} - {self.title}"

    class Meta:
        db_table = "notification_table"

