from django.db import IntegrityError, transaction
from django.shortcuts import get_object_or_404
from rest_framework import status
from rest_framework.exceptions import NotFound, PermissionDenied
from rest_framework.response import Response

from apps.bookings.models import Job, Proposal
from apps.notifications.models import Notification
from apps.users.models import TutorProfile

from .learning_serializers import visible_jobs
from .learning_views import LearningRequestPagination
from .proposal_serializers import CreateProposalSerializer, ProposalSerializer
from .views import PrivateAPIView


def proposal_queryset():
    return Proposal.objects.select_related("teacher", "job").order_by("-created_at", "-pk")


def paginate_proposals(view, request, queryset):
    paginator = LearningRequestPagination()
    page = paginator.paginate_queryset(queryset, request, view=view)
    return paginator.get_paginated_response(ProposalSerializer(page, many=True).data)


class RequestProposalListView(PrivateAPIView):
    def get(self, request, pk):
        user = request.user
        queryset = proposal_queryset().filter(job_id=pk)
        if user.role == "student":
            # Only the student who owns the request may review its applicants.
            get_object_or_404(Job, pk=pk, student=user)
            queryset = queryset.filter(teacher__isnull=False)
        elif user.role == "tutor":
            # Scholars cannot read competitors' proposals, even for open jobs.
            queryset = queryset.filter(teacher=user)
            if not visible_jobs(user).filter(pk=pk).exists() and not queryset.exists():
                raise NotFound("This learning request is not available.")
        else:
            raise PermissionDenied("This account cannot view proposals.")
        return paginate_proposals(self, request, queryset)

    def post(self, request, pk):
        user = request.user
        if user.role != "tutor":
            raise PermissionDenied("Only scholars can submit proposals.")
        if not TutorProfile.objects.filter(
            user=user, is_verified=True, verification_status="approved"
        ).exists():
            raise PermissionDenied("Scholar verification is required to submit a proposal.")

        serializer = CreateProposalSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data

        try:
            with transaction.atomic():
                # Use the Job lock for every future state-changing operation
                # (including award), so duplicate submissions and awards serialize.
                job = get_object_or_404(
                    Job.objects.select_for_update(of=("self",)).filter(
                        status="Open",
                        student__role="student",
                        student__is_active=True,
                        student__is_banned=False,
                    ),
                    pk=pk,
                )
                profile = TutorProfile.objects.select_for_update().filter(user=user).first()
                if not profile or not profile.is_verified or profile.verification_status != "approved":
                    raise PermissionDenied("Scholar verification is required to submit a proposal.")

                if Proposal.objects.filter(job=job, teacher=user).exists():
                    return Response(
                        {"detail": "You have already submitted a proposal for this request."},
                        status=status.HTTP_409_CONFLICT,
                    )

                proposal = Proposal.objects.create(
                    job=job,
                    teacher=user,
                    hourly_rate=f"{data['hourly_rate']:.2f}",
                    proposal_text=data["proposal_text"],
                    availability=data["availability"],
                    status="Pending",
                    # Do not invent review scores for a new proposal.
                    rating=0,
                    reviews=0,
                )
                # The proposal and alert succeed or roll back together.
                scholar_name = user.get_full_name() or user.username
                Notification.objects.create(
                    user=job.student,
                    type="proposal",
                    title="New proposal received",
                    body=f'{scholar_name} submitted a proposal for "{job.title}".',
                    proposal=proposal,
                )
        except IntegrityError:
            # The existing unique (job, teacher) constraint also prevents duplicates
            # submitted concurrently from the web application.
            if Proposal.objects.filter(job_id=pk, teacher=user).exists():
                return Response(
                    {"detail": "You have already submitted a proposal for this request."},
                    status=status.HTTP_409_CONFLICT,
                )
            raise

        return Response(ProposalSerializer(proposal).data, status=status.HTTP_201_CREATED)


class MyProposalListView(PrivateAPIView):
    def get(self, request):
        if request.user.role != "tutor":
            raise PermissionDenied("Only scholars can view their submitted proposals.")
        queryset = proposal_queryset().filter(teacher=request.user)
        return paginate_proposals(self, request, queryset)
