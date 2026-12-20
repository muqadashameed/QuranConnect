from django.urls import path

from .wallet_views import TestDepositView, WalletSummaryView, WalletTransactionListView

app_name = "mobile_wallet"

urlpatterns = [
    path("", WalletSummaryView.as_view(), name="summary"),
    path("transactions/", WalletTransactionListView.as_view(), name="transactions"),
    path("test-deposits/", TestDepositView.as_view(), name="test-deposit"),
]
