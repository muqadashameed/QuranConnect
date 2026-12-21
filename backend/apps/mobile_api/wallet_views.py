from rest_framework import status
from rest_framework.response import Response

from apps.payments.models import WalletTransaction

from .learning_views import LearningRequestPagination
from .views import PrivateAPIView
from .wallet_serializers import (
    TestDepositSerializer, WalletTransactionSerializer, transaction_display_notes,
)
from .wallet_service import add_test_funds, wallet_summary


class WalletSummaryView(PrivateAPIView):
    def get(self, request):
        return Response(wallet_summary(request.user))


class WalletTransactionListView(PrivateAPIView):
    def get(self, request):
        entries = WalletTransaction.objects.filter(
            wallet__user=request.user,
        ).order_by("-created_at", "-pk")
        paginator = LearningRequestPagination()
        page = paginator.paginate_queryset(entries, request, view=self)
        return paginator.get_paginated_response(
            WalletTransactionSerializer(
                page, many=True,
                context={"display_notes": transaction_display_notes(page, request.user)},
            ).data,
        )


class TestDepositView(PrivateAPIView):
    def post(self, request):
        serializer = TestDepositSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        entry, replayed = add_test_funds(request.user, **serializer.validated_data)
        return Response(
            {
                "wallet": wallet_summary(request.user),
                "transaction": WalletTransactionSerializer(entry).data,
                "replayed": replayed,
            },
            status=status.HTTP_200_OK if replayed else status.HTTP_201_CREATED,
        )
