from rest_framework import serializers

from apps.bookings.models import Message


MAX_ID = 9223372036854775807


class MessageSerializer(serializers.ModelSerializer):
    is_mine = serializers.SerializerMethodField()

    class Meta:
        model = Message
        fields = ("id", "body", "is_mine", "is_read", "created_at")
        read_only_fields = fields

    def get_is_mine(self, obj):
        return obj.sender_id == self.context["user"].pk


class MessageBodyField(serializers.CharField):
    def to_internal_value(self, data):
        if not isinstance(data, str):
            raise serializers.ValidationError("Enter a text message.")
        return super().to_internal_value(data)


class SendMessageSerializer(serializers.Serializer):
    body = MessageBodyField(max_length=4000, trim_whitespace=True)
    request_id = serializers.UUIDField()


class MessageHistorySerializer(serializers.Serializer):
    before_id = serializers.IntegerField(min_value=1, max_value=MAX_ID, required=False)
    after_id = serializers.IntegerField(min_value=0, max_value=MAX_ID, required=False)

    def validate(self, attrs):
        if "before_id" in attrs and "after_id" in attrs:
            raise serializers.ValidationError("Use either before_id or after_id, not both.")
        return attrs


class MarkMessagesReadSerializer(serializers.Serializer):
    through_id = serializers.IntegerField(min_value=1, max_value=MAX_ID)
