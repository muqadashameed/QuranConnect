from PIL import Image, UnidentifiedImageError
from rest_framework import serializers

MAX_DOCUMENT_BYTES = 5 * 1024 * 1024
MAX_IMAGE_PIXELS = 12_000_000


def validate_document(upload, *, allow_pdf):
    """Return a content-checked upload and a server-selected file extension."""
    if upload.size > MAX_DOCUMENT_BYTES:
        raise serializers.ValidationError("Each document must be 5 MB or smaller.")
    try:
        header = upload.read(8)
        upload.seek(0)
        if header.startswith(b"%PDF-"):
            if not allow_pdf:
                raise serializers.ValidationError("Choose a JPEG or PNG identity image.")
            upload.seek(max(0, upload.size - 2048))
            if b"%%EOF" not in upload.read():
                raise serializers.ValidationError("Choose a complete PDF document.")
            return upload, ".pdf"
        with Image.open(upload) as image:
            if image.format not in ("JPEG", "PNG"):
                raise serializers.ValidationError("Choose a JPEG or PNG image.")
            if image.width * image.height > MAX_IMAGE_PIXELS:
                raise serializers.ValidationError("Choose an image smaller than 12 megapixels.")
            extension = ".jpg" if image.format == "JPEG" else ".png"
            image.verify()
        # Re-open and decode after verify() so truncated images are rejected.
        upload.seek(0)
        with Image.open(upload) as decoded:
            decoded.load()
        return upload, extension
    except (UnidentifiedImageError, OSError, ValueError, Image.DecompressionBombError):
        message = "Choose a valid PDF, JPEG or PNG file." if allow_pdf else "Choose a valid JPEG or PNG image."
        raise serializers.ValidationError(message)
    finally:
        upload.seek(0)


class VerificationSubmissionSerializer(serializers.Serializer):
    higher_qualification = serializers.CharField(max_length=255)
    institute_name = serializers.CharField(max_length=255)
    teaching_experience = serializers.IntegerField(min_value=0, max_value=80)
    subjects = serializers.CharField(max_length=255, required=False, allow_blank=True, default="")
    certification = serializers.FileField(max_length=255)
    cnic_image = serializers.FileField(max_length=255)

    def validate_certification(self, upload):
        return validate_document(upload, allow_pdf=True)

    def validate_cnic_image(self, upload):
        return validate_document(upload, allow_pdf=False)
