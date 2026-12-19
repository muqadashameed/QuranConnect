from django.contrib.auth import authenticate, get_user_model
from django.db import transaction
from rest_framework import status
from rest_framework.authtoken.models import Token
from rest_framework.parsers import JSONParser
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.renderers import JSONRenderer
from rest_framework.response import Response
from rest_framework.throttling import AnonRateThrottle
from rest_framework.views import APIView

from .authentication import MobileTokenAuthentication, TOKEN_LIFETIME, can_use_mobile
from .serializers import LoginSerializer, RegisterSerializer, account_data


class RegisterThrottle(AnonRateThrottle):
    scope = "mobile_register"
    rate = "10/min"


class LoginThrottle(AnonRateThrottle):
    scope = "mobile_login"
    rate = "15/min"


class PublicAPIView(APIView):
    authentication_classes = []
    permission_classes = [AllowAny]
    parser_classes = [JSONParser]
    renderer_classes = [JSONRenderer]


class PrivateAPIView(APIView):
    authentication_classes = [MobileTokenAuthentication]
    permission_classes = [IsAuthenticated]
    parser_classes = [JSONParser]
    renderer_classes = [JSONRenderer]


class HealthView(PublicAPIView):
    def get(self, request):
        return Response({"status": "ok"})


class RegisterView(PublicAPIView):
    throttle_classes = [RegisterThrottle]

    def post(self, request):
        serializer = RegisterSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        user = serializer.save()
        return Response({"user": account_data(user)}, status=status.HTTP_201_CREATED)


class LoginView(PublicAPIView):
    throttle_classes = [LoginThrottle]

    def post(self, request):
        serializer = LoginSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        user = authenticate(request=request, **serializer.validated_data)
        if user is None or not can_use_mobile(user):
            return Response(
                {"detail": "Invalid credentials or account unavailable."},
                status=status.HTTP_401_UNAUTHORIZED,
            )
        with transaction.atomic():
            user = get_user_model().objects.select_for_update().get(pk=user.pk)
            if not can_use_mobile(user):
                return Response(
                    {"detail": "Invalid credentials or account unavailable."},
                    status=status.HTTP_401_UNAUTHORIZED,
                )
            Token.objects.filter(user=user).delete()
            token = Token.objects.create(user=user)
        return Response({
            "token": token.key,
            "expires_at": token.created + TOKEN_LIFETIME,
            "user": account_data(user),
        })


class MeView(PrivateAPIView):
    def get(self, request):
        return Response({"user": account_data(request.user)})


class LogoutView(PrivateAPIView):
    def post(self, request):
        request.auth.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)
