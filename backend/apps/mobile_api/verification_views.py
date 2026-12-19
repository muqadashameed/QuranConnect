from django.core.exceptions import ValidationError as DjangoValidationError
from rest_framework import status
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.parsers import MultiPartParser
from rest_framework.response import Response

from apps.users.models import TutorProfile

from .verification_serializers import MAX_DOCUMENT_BYTES, VerificationSubmissionSerializer
from .verification_service import VerificationConflict, submit_verification, verification_data
from .views import PrivateAPIView


class ScholarVerificationView(PrivateAPIView):
    parser_classes = [MultiPartParser]

    def get(self, request):
        if request.user.role != "tutor":
            raise PermissionDenied("Only scholars can access verification.")
        profile = TutorProfile.objects.filter(user=request.user).first()
        return Response(verification_data(profile))

    def post(self, request):
        if request.user.role != "tutor":
            raise PermissionDenied("Only scholars can submit verification documents.")

        try:
            content_length = int(request.META.get("CONTENT_LENGTH") or 0)
        except (TypeError, ValueError):
            raise ValidationError("Invalid request length.")
        if content_length > (2 * MAX_DOCUMENT_BYTES + 65536):
            return Response(
                {"detail": "Documents must be 5 MB each or smaller."},
                status=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            )

        serializer = VerificationSubmissionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            profile = submit_verification(request.user, serializer.validated_data)
        except VerificationConflict as error:
            return Response({"detail": str(error)}, status=status.HTTP_409_CONFLICT)
        except DjangoValidationError as error:
            raise PermissionDenied(error.messages[0])
        return Response(verification_data(profile), status=status.HTTP_201_CREATED)
