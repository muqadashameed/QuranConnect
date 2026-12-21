from rest_framework import serializers

from .models import MobileLessonReview


class StrictRatingField(serializers.IntegerField):
    def to_internal_value(self, data):
        # JSON booleans, strings and decimals are not star ratings.
        if type(data) is not int:
            self.fail("invalid")
        return super().to_internal_value(data)


class ReviewCommentField(serializers.CharField):
    def to_internal_value(self, data):
        if not isinstance(data, str):
            self.fail("invalid")
        return super().to_internal_value(data)


class CreateLessonReviewSerializer(serializers.Serializer):
    rating = StrictRatingField(min_value=1, max_value=5)
    comment = ReviewCommentField(max_length=1000, allow_blank=True, required=False, default="")


class LessonReviewSerializer(serializers.ModelSerializer):
    request_id = serializers.IntegerField(source="completion.job_id", read_only=True)
    request_title = serializers.CharField(source="completion.job.title", read_only=True)
    reviewer_name = serializers.SerializerMethodField()

    class Meta:
        model = MobileLessonReview
        fields = ("id", "request_id", "request_title", "reviewer_name",
                  "rating", "comment", "created_at")
        read_only_fields = fields

    def get_reviewer_name(self, obj):
        student = obj.completion.job.student
        return student.get_full_name() or student.username
