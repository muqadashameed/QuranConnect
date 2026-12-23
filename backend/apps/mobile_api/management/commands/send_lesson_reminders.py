from django.core.management.base import BaseCommand, CommandError

from apps.mobile_api.scheduling_service import send_due_reminders


class Command(BaseCommand):
    help = "Create once-per-confirmed-time in-app reminders for lessons starting in the next 30 minutes."

    def add_arguments(self, parser):
        parser.add_argument("--limit", type=int, default=200)

    def handle(self, *args, **options):
        limit = options["limit"]
        if not 1 <= limit <= 1000:
            raise CommandError("Choose a limit between 1 and 1000.")
        count = send_due_reminders(limit=limit)
        self.stdout.write(self.style.SUCCESS(f"Created reminders for {count} lesson(s)."))
