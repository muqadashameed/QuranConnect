from decimal import Decimal

from rest_framework import serializers

from apps.payments.models import WalletTransaction


MAX_TEST_DEPOSIT = Decimal("1000.00")


class TestDepositSerializer(serializers.Serializer):
    amount = serializers.DecimalField(
        max_digits=6, decimal_places=2,
        min_value=Decimal("0.01"), max_value=MAX_TEST_DEPOSIT,
    )
    request_id = serializers.UUIDField()


class WalletTransactionSerializer(serializers.ModelSerializer):
    class Meta:
        model = WalletTransaction
        fields = ("id", "transaction_type", "amount", "note", "created_at")
        read_only_fields = fields
