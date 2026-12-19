from django import forms
from django.contrib import admin, messages
from django.core.exceptions import PermissionDenied, ValidationError
from django.http import FileResponse
from django.shortcuts import get_object_or_404, redirect
from django.template.response import TemplateResponse
from django.urls import path, reverse
from django.utils.html import format_html

from apps.users.models import TutorProfile

from .verification_service import (
    VerificationConflict, can_review, has_stored_document, review_verification,
)


class VerificationReviewForm(forms.Form):
    submission_version = forms.CharField(widget=forms.HiddenInput, max_length=64)
    decision = forms.ChoiceField(
        choices=[("approved", "Approve"), ("rejected", "Reject")],
        widget=forms.RadioSelect,
    )
    note = forms.CharField(
        label="Feedback to scholar", max_length=500, required=False,
        widget=forms.Textarea(attrs={"rows": 4}),
        help_text="Required when rejecting. Do not include private identity information.",
    )

    def clean(self):
        data = super().clean()
        if data.get("decision") == "rejected" and not data.get("note"):
            self.add_error("note", "Explain what the scholar needs to correct.")
        return data


class MobileReviewSite(admin.AdminSite):
    site_header = "QuranConnect | Scholar verification"
    site_title = "QuranConnect administration"
    index_title = "Verification review"
    site_url = None


mobile_review_site = MobileReviewSite(name="mobile_review")


@admin.register(TutorProfile, site=mobile_review_site)
class ScholarReviewAdmin(admin.ModelAdmin):
    list_display = (
        "user", "higher_qualification", "verification_status",
        "verification_submitted_at", "review_link",
    )
    list_filter = ("verification_status",)
    search_fields = ("user__username", "higher_qualification", "institute_name")
    ordering = ("-verification_submitted_at",)
    fields = (
        "user", "higher_qualification", "institute_name", "teaching_experience",
        "subjects", "verification_status", "is_verified",
        "verification_submitted_at", "certificate_link", "identity_link",
        "review_link", "verification_reviewed_at", "verification_reviewed_by",
        "verification_review_note",
    )
    readonly_fields = fields

    def get_queryset(self, request):
        return super().get_queryset(request).filter(
            user__role="tutor", verification_submitted_at__isnull=False,
        ).select_related("user", "verification_reviewed_by")

    def has_add_permission(self, request):
        return False

    def has_delete_permission(self, request, obj=None):
        return False

    def has_change_permission(self, request, obj=None):
        # Changes go through the guarded review endpoint, never direct edits.
        return False

    def has_view_permission(self, request, obj=None):
        return can_review(request.user)

    def has_module_permission(self, request):
        return can_review(request.user)

    def get_urls(self):
        custom = [
            path(
                "<int:pk>/review/",
                self.admin_site.admin_view(self.review_view),
                name="users_tutorprofile_review",
            ),
            path(
                "<int:pk>/document/<str:kind>/",
                self.admin_site.admin_view(self.document_view),
                name="users_tutorprofile_document",
            ),
        ]
        return custom + super().get_urls()

    def _document_link(self, obj, kind, field):
        if not has_stored_document(field):
            return "Not available"
        url = reverse("mobile_review:users_tutorprofile_document", args=(obj.pk, kind))
        return format_html('<a href="{}">Download document</a>', url)

    @admin.display(description="Qualification certificate")
    def certificate_link(self, obj):
        return self._document_link(obj, "certificate", obj.certification)

    @admin.display(description="Identity image")
    def identity_link(self, obj):
        return self._document_link(obj, "identity", obj.cnic_image)

    @admin.display(description="Review")
    def review_link(self, obj):
        if obj.verification_status != "pending":
            return "Reviewed"
        url = reverse("mobile_review:users_tutorprofile_review", args=(obj.pk,))
        return format_html('<a href="{}">Review submission</a>', url)

    def document_view(self, request, pk, kind):
        if not can_review(request.user):
            raise PermissionDenied
        profile = get_object_or_404(self.get_queryset(request), pk=pk)
        fields = {
            "certificate": profile.certification,
            "identity": profile.cnic_image,
        }
        field = fields.get(kind)
        if field is None or not has_stored_document(field):
            from django.http import Http404
            raise Http404("Document unavailable.")
        # Never return a public file URL or render untrusted content inline.
        extension = field.name.rsplit(".", 1)[-1].lower()
        if extension not in ("pdf", "jpg", "jpeg", "png"):
            extension = "bin"
        response = FileResponse(
            field.storage.open(field.name, "rb"), as_attachment=True,
            filename=f"{kind}.{extension}", content_type="application/octet-stream",
        )
        response["Cache-Control"] = "private, no-store"
        response["X-Content-Type-Options"] = "nosniff"
        return response

    def review_view(self, request, pk):
        if not can_review(request.user):
            raise PermissionDenied
        profile = get_object_or_404(self.get_queryset(request), pk=pk)
        back_url = reverse("mobile_review:users_tutorprofile_change", args=(pk,))
        if profile.verification_status != "pending":
            self.message_user(request, "This submission has already been reviewed.", messages.WARNING)
            return redirect(back_url)

        form = VerificationReviewForm(
            request.POST if request.method == "POST" else None,
            initial={"submission_version": profile.verification_submitted_at.isoformat()},
        )
        if request.method == "POST" and form.is_valid():
            try:
                review_verification(
                    profile.pk, request.user, form.cleaned_data["decision"],
                    form.cleaned_data.get("note", ""),
                    expected_submission=form.cleaned_data["submission_version"],
                )
            except VerificationConflict as error:
                form.add_error(None, str(error))
            except ValidationError as error:
                form.add_error(None, error)
            except TutorProfile.DoesNotExist:
                from django.http import Http404
                raise Http404("Submission unavailable.")
            else:
                self.message_user(request, "Verification decision saved.")
                return redirect(back_url)
        return TemplateResponse(
            request, "mobile_api/verification_review.html",
            {
                **self.admin_site.each_context(request),
                "title": "Review scholar documents",
                "profile": profile,
                "form": form,
                "back_url": back_url,
                "certificate_url": reverse(
                    "mobile_review:users_tutorprofile_document", args=(pk, "certificate"),
                ) if has_stored_document(profile.certification) else None,
                "identity_url": reverse(
                    "mobile_review:users_tutorprofile_document", args=(pk, "identity"),
                ) if has_stored_document(profile.cnic_image) else None,
            },
        )
