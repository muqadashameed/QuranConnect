from rest_framework.response import Response

from .award_service import award_proposal
from .views import PrivateAPIView


class ProposalAwardView(PrivateAPIView):
    def post(self, request, pk, proposal_id):
        result = award_proposal(request.user, pk, proposal_id)
        return Response(result)
