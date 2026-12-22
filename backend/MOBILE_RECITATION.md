# Mobile Quran recitation practice

The development API reuses the existing Quran/Chroma index and Groq account.
It does not install or invoke the original local Whisper neural model, and does
not migrate or change the original recitation database.

## Setup

Use the same backend virtual environment, existing Chroma index and server-side
GROQ_API_KEY used by the AI tutor. The optional dependencies are already listed
in requirements-mobile-ai-tutor.txt. The optional MOBILE_RECITATION_MODEL defaults
to whisper-large-v3. MOBILE_AI_TUTOR_CHROMA_PATH selects the existing index.

MP3 and M4A import also require the FFmpeg executable on the Django server.
On macOS with Homebrew, install it once with `brew install ffmpeg`, then check
`ffmpeg -version` in the same terminal used to start Django. WAV recording and
upload work without FFmpeg. Install the CPU neural speech detector and its
model in the same backend virtual environment:

    python -m pip install -r requirements-mobile-dev.txt
    python -m pip install --no-deps silero-vad==6.2.3

The second command installs the official Silero model asset; QuranConnect
loads its ONNX file directly via ONNX Runtime and does not import PyTorch or
Silero's Python helpers. This avoids downloading a large unused PyTorch
dependency. The detector is required for both recognition endpoints and
fails closed if its dependencies or model asset are unavailable. There is
no runtime model download. For optional saved practice history, apply the
mobile_api migrations as described in [MOBILE_RECITATION_PROGRESS.md](MOBILE_RECITATION_PROGRESS.md).

Run:

    python manage.py check --settings=config.mobile_dev_settings
    python manage.py test apps.mobile_api.test_recitation_service apps.mobile_api.test_recitation_detection apps.mobile_api.test_recitation --settings=config.mobile_dev_settings
    python manage.py test apps.mobile_api --settings=config.mobile_dev_settings

## API contract

All routes require the existing mobile token authentication.

- GET /api/v1/recitation/verse/?surah=2&ayah=1: returns the exact selected
  verse as surah, ayah, reference, arabic and excerpt (from the index).
- POST /api/v1/recitation/analyze/: multipart fields surah (integer), ayah
  (integer), consent (true), and audio_file (WAV, MP3 or M4A, 1–60 seconds of
  decoded audio, up to 6 MiB). Standard WAV must be mono 16-bit PCM at 8–48 kHz.
  MP3 and M4A files are decoded to mono 16-bit PCM at 16 kHz server-side. This endpoint is limited to five requests per
  minute per authenticated user. Consent is required for each audio request.
- POST /api/v1/recitation/detect/: the same consent and audio_file multipart
  fields, without surah or ayah. Returns status (matches, no_match or
  no_transcript), transcript, candidates (up to five exact verses or same-surah passages),
  more_candidates, and detection_token. A passage candidate includes
  end_ayah (inclusive), a reference such as Quran 1:1-3, and combined
  indexed Arabic/excerpts. Single-ayah records retain their original shape. Shares the manual audio rate limit.
- POST /api/v1/recitation/confirm/: JSON fields detection_token, surah and ayah, plus optional end_ayah
  for an inclusive range of at most ten consecutive ayahs.
  Reuses the transcript and returns the existing analysis result. The user-bound
  signed token expires after ten minutes (or if the server signing key changes).
  Confirm any exact indexed verse or valid passage, including a manually selected fallback;
  confirmation does not contact Groq. Limited to fifteen confirmations/minute.

Successful analysis returns status (analyzed or no_transcript), verse, transcript,
word_match_percent (integer 0–100 or null), words (alignment rows with expected,
heard and status: correct, wrong, missing, extra), and disclaimer. Missing or
extra words have a null value on the absent side. No Arabic transcript produces
no score, not an invented assessment.

Errors: 400 invalid fields or recording; 401 authentication required; 404 verse
absent from the index; 429 rate limit; 503 index/provider/decoder temporarily unavailable.
Do not retry an upload automatically; let the learner decide.

## Scope and privacy

The manual or confirmed verse is fetched by exact ID. Automatic detection
first transcribes audio, then scans bounded pages of Quran records in the
existing Chroma index. It prefers normalized whole-verse or exact consecutive-ayah matches, otherwise
suggests near-full single-ayah matches with at least three aligned words and a 70% wording
match. Short, partial and unrelated phrases generally yield no match; exact
repeated verses are listed separately. These thresholds are heuristic, not
calibrated confidence. The learner must confirm the intended reference before
a score is displayed. The signed transcript token is not encryption and must
not be logged or treated as persistent history. No audio is uploaded twice for
confirmation. Automatic mode supports up to ten consecutive ayahs within one Surah and
up to 300 recognized words. Multi-ayah detection requires every complete
normalized ayah in order; it does not guess gaps, partial passages, or
cross-surah boundaries. Manual practice remains single-ayah.
When a recording starts with the standard ta'awwudh (أعوذ بالله من الشيطان الرجيم),
automatic matching and confirmed/manual wording analysis exclude that one
exact normalized opening invocation. The complete recognized transcript is
still displayed and signed unchanged, and the feedback explains the exclusion.
The basmala remains part of the verse when recited (for example Quran 1:1).
An opening invocation alone never produces a verse candidate or wording score;
partial invocations, repeated invocations, and phrases elsewhere are not
silently removed. All existing verse-match thresholds remain unchanged.
The original indexed Arabic is displayed; the alignment removes vocalization
marks for comparison and tolerates common Uthmani/standard spelling variants.
The percentage is the number of matching words divided by the number of aligned
rows, rounded to an integer. It measures recognized wording only. It cannot
assess makharij, madd, ghunnah, articulation, fluency or other Tajweed rules.
A speech recognition error can affect the result. A trained teacher should
review pronunciation; never represent a high score as correct Tajweed.

Before recording/uploading, the mobile UI must explain that audio is sent to
Groq for transcription and obtain the learner's consent. The API reconstructs
PCM WAV without file metadata or the original filename; it does not send the
selected verse or account details to the transcription provider. An energy gate rejects near-silent, DC-only or click-only audio before
transcription (at least 200 ms of nontrivial AC activity). A second server-side
voice-activity check uses the locally installed Silero neural model (ONNX
Runtime, CPU) instead of the earlier WebRTC and noise-envelope heuristics.
The earlier heuristics passed some actual low-level, changing microphone
noise, which Whisper transcribed as unrelated Arabic words. Both recorded
and imported audio must now contain at least eight 32 ms frames with
speech probability >= 0.5 within a 640 ms window. Low-level audio receives
at most fourfold gain on the detector-only copy, without clipping; the
original PCM submitted for transcription is not modified. Recurrent model
state resets for each recording; the ONNX session can be shared. The check
rejects background-noise-only clips before sending them to Groq, returns
a clear recording error, and does not create a transcript or verse match.
It runs locally on the Django server, with no additional external service
or storage. Groq is requested in verbose JSON format; the service
abstains when every segment has very high no-speech probability (>= 0.95)
or both moderate no-speech probability (>= 0.6) and low confidence
(avg_logprob <= -1.0). Exact standalone non-Quran caption artifacts (including
the observed Arabic subscribe-to-channel and caption-credit phrases) and
non-Arabic-only results are withheld as no_transcript before matching or
scoring. Ordinary Arabic words within a larger transcript are not removed.
Silero VAD is a general speech activity classifier, not trained specifically
for Quran recitation. The probability threshold is a heuristic, not a
recitation-quality score. Real speech can be missed and
some noises or other speakers can be accepted. Test both quiet and normal
recitation on real devices; preserve correct abstention rather than treating
the detector as an acoustic quality or pronunciation score.
The backend
does not save the recording, raw transcript or full word alignment in a
database or persistent media folder. Student accounts may explicitly save a
minimal wording-practice summary using a server-signed history token returned
with a scored result; nothing is saved by analysis or detection alone.
See [MOBILE_RECITATION_PROGRESS.md](MOBILE_RECITATION_PROGRESS.md) for the
history/progress endpoints, token lifetime and deletion controls.
Django may temporarily spool an uploaded file during the request. Compressed
imports use a private temporary directory and a restricted FFmpeg invocation
with explicit demuxers, local-only protocols, external MOV references disabled,
a 15-second timeout, and a bounded PCM output. Original filename and metadata
are not sent to Groq. A fresh consent is required for a retry. Keep FFmpeg
updated and isolate resource-limited decoding before production deployment. Provider-side
retention is governed by the provider's policy and account configuration; do not
promise zero retention. Production requires HTTPS, ingress body-size limits,
privacy/consent review, and stronger shared rate limiting. These are local
development settings, not deployment settings.



