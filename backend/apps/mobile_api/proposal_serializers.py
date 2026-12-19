from decimal import Decimal

from rest_framework import serializers

from apps.bookings.models import Proposal


class ProposalSerializer(serializers.ModelSerializer):
    job_id = serializers.IntegerField(read_only=True)
    job_title = serializers.CharField(source="job.title", read_only=True)
    job_status = serializers.CharField(source="job.status", read_only=True)
    scholar_name = serializers.SerializerMethodField()

    class Meta:
        model = Proposal
        fields = (
            "id", "job_id", "job_title", "job_status", "scholar_name",
            "hourly_rate", "proposal_text", "availability", "status", "created_at",
        )
        read_only_fields = fields

    def get_scholar_name(self, obj):
        if obj.teacher is None:
            return "Unavailable scholar"
        return obj.teacher.get_full_name() or obj.teacher.username


class CreateProposalSerializer(serializers.Serializer):
    hourly_rate = serializers.DecimalField(
        max_digits=9, decimal_places=2, min_value=Decimal("0.01")
    )
    proposal_text = serializers.CharField(max_length=4000)
    availability = serializers.CharField(
        max_length=100, required=False, default="To be discussed"
    )
