from rest_framework import serializers


class TextQuestionField(serializers.CharField):
    def to_internal_value(self, data):
        if not isinstance(data, str):
            self.fail("invalid")
        return super().to_internal_value(data)


class TutorQuestionSerializer(serializers.Serializer):
    question = TextQuestionField(
        min_length=3, max_length=500, trim_whitespace=True, allow_blank=False
    )
