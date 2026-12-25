from rest_framework import serializers


class JoinSerializer(serializers.Serializer):
    client_id = serializers.UUIDField()


class ActionSerializer(JoinSerializer):
    room_id = serializers.UUIDField()
    action = serializers.ChoiceField(choices=["heartbeat", "signal", "reset", "leave"])
    generation = serializers.IntegerField(min_value=1, max_value=2147483646, required=False)
    signal_type = serializers.ChoiceField(choices=["offer", "answer"], required=False)
    sdp = serializers.CharField(max_length=65536, trim_whitespace=False, required=False)

    def validate(self, attrs):
        action = attrs["action"]
        if action in ("signal", "reset") and "generation" not in attrs:
            raise serializers.ValidationError("A connection generation is required.")
        if action == "signal":
            sdp = attrs.get("sdp", "")
            try:
                size = len(sdp.encode("utf-8"))
            except UnicodeEncodeError:
                size = 65537
            if ("signal_type" not in attrs or not sdp.startswith(("v=0\r\n", "v=0\n"))
                    or "\x00" in sdp or size > 65536):
                raise serializers.ValidationError("A valid WebRTC session description is required.")
        elif "sdp" in attrs or "signal_type" in attrs:
            raise serializers.ValidationError("Only signal actions accept a session description.")
        return attrs
