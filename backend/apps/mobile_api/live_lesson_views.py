from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle

from .live_lesson_serializers import ActionSerializer, JoinSerializer
from .live_lesson_service import join_room, room_action, room_status
from .views import PrivateAPIView


class LiveLessonThrottle(UserRateThrottle):
    scope = "mobile_live_lesson"
    rate = "90/min"


class LiveLessonView(PrivateAPIView):
    throttle_classes = [LiveLessonThrottle]

    def finalize_response(self, request, response, *args, **kwargs):
        response = super().finalize_response(request, response, *args, **kwargs)
        response["Cache-Control"] = "no-store"
        return response


class RoomStatusView(LiveLessonView):
    def get(self, request, pk):
        return Response(room_status(request.user, pk))


class JoinRoomView(LiveLessonView):
    def post(self, request, pk):
        serializer = JoinSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        return Response(join_room(request.user, pk, **serializer.validated_data))


class RoomActionView(LiveLessonView):
    def post(self, request, pk):
        serializer = ActionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        return Response(room_action(request.user, pk, **serializer.validated_data))
