from rest_framework.exceptions import PermissionDenied
from rest_framework.response import Response
from rest_framework.throttling import UserRateThrottle

from .learning_views import LearningRequestPagination
from .scheduling_serializers import (
    CalendarQuerySerializer, ProposalSerializer, ResponseSerializer, RevisionSerializer, TimeRangeSerializer,
)
from .scheduling_service import (
    add_availability, availability_data, availability_rows, calendar_rows, cancel_time,
    get_request, propose_time, remove_availability, request_data, respond_to_time, visible_requests,
)
from .views import PrivateAPIView


class SchedulingThrottle(UserRateThrottle):
    scope = "mobile_scheduling"
    rate = "90/min"


class ScheduleView(PrivateAPIView):
    throttle_classes = [SchedulingThrottle]

    def page(self, rows, request, transform):
        paginator = LearningRequestPagination()
        page = paginator.paginate_queryset(rows, request=request, view=self)
        return paginator.get_paginated_response([transform(row) for row in page])

    def validated(self, serializer_class, data):
        serializer = serializer_class(data=data)
        serializer.is_valid(raise_exception=True)
        return serializer.validated_data


class RequestListView(ScheduleView):
    def get(self, request):
        return self.page(visible_requests(request.user), request, lambda job: request_data(job, request.user))


class RequestDetailView(ScheduleView):
    def get(self, request, pk):
        return Response(request_data(get_request(request.user, pk), request.user))


class LessonCalendarView(ScheduleView):
    def get(self, request):
        data = self.validated(CalendarQuerySerializer, request.query_params)
        return self.page(
            calendar_rows(request.user, **data), request,
            lambda schedule: request_data(schedule.job, request.user, schedule),
        )


class ProposeTimeView(ScheduleView):
    def post(self, request, pk):
        data = self.validated(ProposalSerializer, request.data)
        return Response(propose_time(request.user, pk, **data))


class RespondToTimeView(ScheduleView):
    def post(self, request, pk):
        data = self.validated(ResponseSerializer, request.data)
        return Response(respond_to_time(request.user, pk, **data))


class CancelTimeView(ScheduleView):
    def post(self, request, pk):
        data = self.validated(RevisionSerializer, request.data)
        return Response(cancel_time(request.user, pk, **data))


class OwnAvailabilityView(ScheduleView):
    def get(self, request):
        if request.user.role != "tutor":
            raise PermissionDenied("Only scholars can view their own availability.")
        return self.page(availability_rows(request.user.pk), request, availability_data)

    def post(self, request):
        if request.user.role != "tutor":
            raise PermissionDenied("Only scholars can manage their availability.")
        data = self.validated(TimeRangeSerializer, request.data)
        row, created = add_availability(request.user, **data)
        return Response(availability_data(row), status=201 if created else 200)


class AvailabilityDetailView(ScheduleView):
    def delete(self, request, pk):
        remove_availability(request.user, pk)
        return Response(status=204)


class RequestAvailabilityView(ScheduleView):
    def get(self, request, pk):
        # Only the participants of the particular award may see its slots.
        job = get_request(request.user, pk)
        if job.status != "Awarded":
            return self.page(availability_rows(job.awarded_teacher_id).none(), request, availability_data)
        return self.page(availability_rows(job.awarded_teacher_id), request, availability_data)
