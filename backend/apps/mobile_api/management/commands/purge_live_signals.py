from django.core.management.base import BaseCommand

from apps.mobile_api.live_lesson_service import purge_expired_signals


class Command(BaseCommand):
    help = "Clear expired WebRTC signaling material and client leases (retain presence metadata)."

    def handle(self, *args, **options):
        count = purge_expired_signals()
        self.stdout.write(self.style.SUCCESS(f"Cleared {count} expired live room(s)."))
