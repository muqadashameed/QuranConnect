from decimal import Decimal
from unittest.mock import patch
from uuid import uuid4

from django.contrib.auth import get_user_model
from django.test import override_settings
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from apps.bookings.models import Job
from apps.payments.models import EscrowRecord, Wallet, WalletTransaction

from .models import MobileTestDeposit


User = get_user_model()
BASE = "/api/v1/wallet/"
HISTORY = BASE + "transactions/"
DEPOSIT = BASE + "test-deposits/"


class WalletTests(APITestCase):
    def setUp(self):
        self.student = User.objects.create_user(username="wallet_student", role="student")
        self.other = User.objects.create_user(username="wallet_other", role="student")
        self.scholar = User.objects.create_user(username="wallet_scholar", role="tutor")
        self.other_scholar = User.objects.create_user(username="wallet_other_scholar", role="tutor")
        self.tokens = {
            user.pk: Token.objects.create(user=user).key
            for user in (self.student, self.other, self.scholar, self.other_scholar)
        }

    def authorize(self, user):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.tokens[user.pk]}")

    def deposit(self, amount="25.50", request_id=None, **extra):
        return self.client.post(DEPOSIT, {
            "amount": amount,
            "request_id": str(request_id or uuid4()),
            **extra,
        }, format="json")

    def create_escrow(self, student, scholar, amount, state):
        job = Job.objects.create(
            student=student, title="Test learning request", description="Example",
            budget="$10.00 - $50.00", course="Tajweed", schedule="Evenings",
            duration="One lesson", preferred_gender="Any", status="Awarded",
            awarded_teacher=scholar,
        )
        return EscrowRecord.objects.create(
            job=job, student=student, tutor=scholar,
            locked_amount=Decimal(amount), current_state=state,
        )

    def test_authentication_required_for_all_endpoints(self):
        self.assertEqual(self.client.get(BASE).status_code, 401)
        self.assertEqual(self.client.get(HISTORY).status_code, 401)
        self.assertEqual(self.deposit().status_code, 401)

    def test_new_student_has_zero_balance_without_creating_a_wallet(self):
        self.authorize(self.student)
        result = self.client.get(BASE)
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result.data, {
            "currency": "USD", "available_balance": "0.00",
            "held_balance": "0.00", "can_add_test_funds": True,
        })
        self.assertEqual(self.client.get(HISTORY).data["results"], [])
        self.assertFalse(Wallet.objects.filter(user=self.student).exists())

    def test_deposit_creates_own_wallet_credit_and_idempotency_record(self):
        self.authorize(self.student)
        result = self.deposit("25.50", user=self.other.pk, balance="99999.99")
        self.assertEqual(result.status_code, 201, result.data)
        self.assertEqual(result.data["wallet"]["available_balance"], "25.50")
        self.assertFalse(result.data["replayed"])
        wallet = Wallet.objects.get(user=self.student)
        self.assertEqual(wallet.balance, Decimal("25.50"))
        entry = WalletTransaction.objects.get(wallet=wallet)
        self.assertEqual(entry.amount, Decimal("25.50"))
        self.assertEqual(entry.transaction_type, "credit")
        self.assertEqual(entry.note, "Simulated test deposit")
        self.assertEqual(MobileTestDeposit.objects.get(wallet=wallet).wallet_transaction, entry)
        self.assertFalse(Wallet.objects.filter(user=self.other).exists())

    def test_fractional_deposit_uses_exact_decimal_arithmetic(self):
        self.authorize(self.student)
        self.assertEqual(self.deposit("0.10").status_code, 201)
        self.assertEqual(self.deposit("0.20").status_code, 201)
        self.assertEqual(self.client.get(BASE).data["available_balance"], "0.30")

    def test_repeated_request_is_idempotent(self):
        self.authorize(self.student)
        key = uuid4()
        first = self.deposit(request_id=key)
        self.assertEqual(first.status_code, 201)
        self.assertEqual(self.deposit("5.00").status_code, 201)
        replay = self.deposit(request_id=key)
        self.assertEqual(replay.status_code, 200, replay.data)
        self.assertTrue(replay.data["replayed"])
        self.assertEqual(replay.data["transaction"]["id"], first.data["transaction"]["id"])
        self.assertEqual(replay.data["wallet"]["available_balance"], "30.50")
        self.assertEqual(WalletTransaction.objects.count(), 2)

    def test_request_id_reuse_with_different_amount_is_rejected(self):
        self.authorize(self.student)
        key = uuid4()
        self.assertEqual(self.deposit("10.00", key).status_code, 201)
        self.assertEqual(self.deposit("11.00", key).status_code, 409)
        self.assertEqual(self.client.get(BASE).data["available_balance"], "10.00")
        self.assertEqual(WalletTransaction.objects.count(), 1)

    def test_same_request_id_is_scoped_to_each_wallet(self):
        key = uuid4()
        self.authorize(self.student)
        self.assertEqual(self.deposit("10.00", key).status_code, 201)
        self.authorize(self.other)
        self.assertEqual(self.deposit("15.00", key).status_code, 201)
        self.assertEqual(Wallet.objects.get(user=self.student).balance, Decimal("10.00"))
        self.assertEqual(Wallet.objects.get(user=self.other).balance, Decimal("15.00"))

    def test_scholar_may_read_but_cannot_credit_own_wallet(self):
        self.authorize(self.scholar)
        self.assertFalse(self.client.get(BASE).data["can_add_test_funds"])
        self.assertEqual(self.deposit().status_code, 403)
        self.assertFalse(Wallet.objects.filter(user=self.scholar).exists())

    @override_settings(MOBILE_DEV_ALLOW_TEST_DEPOSITS=False)
    def test_test_deposit_switch_disables_funding(self):
        self.authorize(self.student)
        self.assertFalse(self.client.get(BASE).data["can_add_test_funds"])
        self.assertEqual(self.deposit().status_code, 403)
        self.assertFalse(Wallet.objects.exists())

    def test_invalid_amounts_and_request_ids_do_not_create_credits(self):
        self.authorize(self.student)
        for amount in ("0", "-1.00", "1000.01", "1.001", "NaN", "Infinity", "abc", None):
            with self.subTest(amount=amount):
                self.assertEqual(self.deposit(amount).status_code, 400)
        self.assertEqual(self.deposit(request_id="not-a-uuid").status_code, 400)
        self.assertEqual(self.client.post(DEPOSIT, {"amount": "1.00"}, format="json").status_code, 400)
        self.assertFalse(Wallet.objects.exists())
        self.assertFalse(WalletTransaction.objects.exists())

    def test_balance_limit_is_enforced(self):
        self.authorize(self.student)
        wallet = Wallet.objects.create(user=self.student, balance=Decimal("99999999.90"))
        self.assertEqual(self.deposit("0.10").status_code, 400)
        wallet.refresh_from_db()
        self.assertEqual(wallet.balance, Decimal("99999999.90"))
        self.assertFalse(WalletTransaction.objects.exists())

    def test_history_paginates_and_never_includes_other_wallets(self):
        self.authorize(self.student)
        wallet = Wallet.objects.create(user=self.student)
        other = Wallet.objects.create(user=self.other)
        ids = [
            WalletTransaction.objects.create(
                wallet=wallet, amount=Decimal("1.00"), transaction_type="credit",
            ).pk
            for _ in range(21)
        ]
        WalletTransaction.objects.create(wallet=other, amount=Decimal("999.00"), transaction_type="credit")
        first = self.client.get(HISTORY)
        self.assertEqual(first.data["count"], 21)
        self.assertEqual([item["id"] for item in first.data["results"]], list(reversed(ids[1:])))
        second = self.client.get(HISTORY + "?page=2")
        self.assertEqual([item["id"] for item in second.data["results"]], [ids[0]])
        self.assertIsNone(second.data["next"])

    def test_history_does_not_resolve_other_students_titles_or_unlinked_credits(self):
        escrow = self.create_escrow(self.other, self.other_scholar, "12.50", "released")
        wallet = Wallet.objects.create(user=self.student)
        debit = WalletTransaction.objects.create(
            wallet=wallet, amount=Decimal("12.50"), transaction_type="debit",
            note=f"Escrow reserved for request #{escrow.job_id}",
        )
        credit = WalletTransaction.objects.create(
            wallet=wallet, amount=Decimal("12.50"), transaction_type="credit",
            note=f"Escrow released for request #{escrow.job_id}",
        )
        self.authorize(self.student)
        history = self.client.get(HISTORY).data["results"]
        self.assertEqual({entry["id"]: entry["note"] for entry in history}, {
            debit.pk: "Escrow reserved", credit.pk: "Escrow released",
        })

    def test_student_and_scholar_see_only_own_active_escrow_total(self):
        self.create_escrow(self.student, self.scholar, "12.50", "held")
        self.create_escrow(self.student, self.scholar, "2.50", "frozen")
        self.create_escrow(self.student, self.scholar, "100.00", "released")
        self.create_escrow(self.student, self.scholar, "50.00", "refunded")
        self.create_escrow(self.other, self.other_scholar, "99.00", "held")
        self.authorize(self.student)
        self.assertEqual(self.client.get(BASE).data["held_balance"], "15.00")
        self.authorize(self.scholar)
        self.assertEqual(self.client.get(BASE).data["held_balance"], "15.00")

    def test_deposit_is_atomic_if_the_credit_ledger_write_fails(self):
        self.authorize(self.student)
        wallet = Wallet.objects.create(user=self.student, balance=Decimal("5.00"))
        with patch("apps.mobile_api.wallet_service.WalletTransaction.objects.create",
                   side_effect=RuntimeError("simulated ledger failure")):
            with self.assertRaises(RuntimeError):
                self.deposit()
        wallet.refresh_from_db()
        self.assertEqual(wallet.balance, Decimal("5.00"))
        self.assertFalse(WalletTransaction.objects.exists())
        self.assertFalse(MobileTestDeposit.objects.exists())

    def test_banned_account_cannot_read_or_deposit(self):
        self.authorize(self.student)
        self.student.is_banned = True
        self.student.save(update_fields=["is_banned"])
        self.assertEqual(self.client.get(BASE).status_code, 401)
        self.assertEqual(self.deposit().status_code, 401)
        self.assertFalse(Wallet.objects.exists())
