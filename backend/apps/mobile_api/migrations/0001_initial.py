import django.db.models.deletion
from django.db import migrations, models


class Migration(migrations.Migration):
    initial = True
    dependencies = [
        ("payments", "0002_escrowrecord"),
    ]

    operations = [
        migrations.CreateModel(
            name="MobileTestDeposit",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                ("request_id", models.UUIDField()),
                ("wallet", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, to="payments.wallet")),
                ("wallet_transaction", models.OneToOneField(on_delete=django.db.models.deletion.CASCADE, related_name="mobile_test_deposit", to="payments.wallettransaction")),
            ],
            options={
                "constraints": [
                    models.UniqueConstraint(fields=("wallet", "request_id"), name="mobile_test_deposit_request_unique"),
                ],
            },
        ),
    ]
