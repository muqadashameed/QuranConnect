# Mobile AI Quran Tutor

The mobile tutor is a separate, authenticated, stateless endpoint using the
existing web tutor's ChromaDB collection and a server-side Groq key. It does
not import the web tutor module, run ingestion, or download models during
Django startup. It does not modify the existing web project or database.

## API

`POST /api/v1/ai-tutor/ask/`

Header: `Authorization: Token <mobile token>`

JSON body: `{"question":"What does the Quran teach about patience?"}`
(3–500 characters, trimmed). The response contains `status` (`answered` or
`no_sources`), `answer`, `references` (an array), and `disclaimer`.
Each reference has `id`, `source`, `label`, `excerpt`, and `arabic`;
Quran records include `surah_number` and `ayah_number`, and Hadith records
include `collection`, `hadith_number`, and `grade`. Only indexed Quran
records with matching verse identifiers and indexed Sahih Bukhari records
with matching identifiers and supported authentic grades may be returned.

Invalid input returns 400; invalid/missing mobile sessions return 401.
There is a per-user limit of 10 requests per minute (429), and failures
from the index or model return a generic 503. Local Django cache throttling
is a development safeguard, not a production distributed rate limiter.

## Local tests (no provider key or AI packages required)

From `backend/`, with the mobile development virtual environment active:

```bash
python manage.py check --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api.test_ai_tutor --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
```

No database migrations are needed. The tests use synthetic source fixtures
and mock the provider; they do not establish accuracy of model output.

## Optional live setup

Install only when ready to test actual tutor answers:

```bash
python -m pip install -r requirements-mobile-ai-tutor.txt
```

The optional requirements pin `tokenizers==0.19.1` to match the original
web tutor. ChromaDB 1.5.5's default ONNX embedding function calls
`Tokenizer.enable_truncation`, which is missing in the installed
tokenizers 1.0.0 API. If that error appears, re-run the installation above
and verify the version with:

```bash
python -m pip show tokenizers
python -m pip check
```

The existing knowledge index does not need rebuilding. Older records may
store Quran Ayah numbers as strings (for example, `"111"` on record
`23:111`). The adapter normalizes canonical decimal strings to integers
and still requires the source metadata and record ID to match. No index
records are rewritten. Before setting
the provider key, test retrieval from the copied index:

```bash
python manage.py shell --settings=config.mobile_dev_settings -c "from apps.mobile_api.ai_tutor_service import retrieve_sources; print([r['label'] for r in retrieve_sources('What does the Quran teach about patience?')])"
```

Use an existing, populated, trusted `islamic_knowledge` ChromaDB index
with the original web tutor's schema and default embedding configuration.
The default path is `backend/apps/ai_tutor/chroma_db`; this directory is
gitignored, so a fresh clone will not contain the index. Set an explicit
absolute path to a local copy when needed:

```bash
export MOBILE_AI_TUTOR_CHROMA_PATH="/absolute/path/to/chroma_db"
```

Stop the original tutor before copying its index. Copy the whole index
directory, not only the SQLite file; keep the original untouched.
If you do not have a populated index, source ingestion must be set up and
reviewed separately. Chroma's embedding runtime may download its default
model on the first query. It is not necessary to install PyTorch or
sentence-transformers for this mobile adapter.

In the same terminal that starts Django, supply your own Groq API key
through a secret environment variable (for zsh on macOS):

```zsh
read -s "GROQ_API_KEY?Groq API key: "
echo
export GROQ_API_KEY
export TOKENIZERS_PARALLELISM=false
python manage.py runserver 127.0.0.1:8000 --settings=config.mobile_dev_settings
```

The mobile tutor now defaults to `openai/gpt-oss-120b` through Groq.
The previous Llama model is no longer available in the local developer
account. Set `MOBILE_AI_TUTOR_MODEL` to an available JSON-output-capable
chat model to override the default; this does not require a Flutter rebuild.
`TOKENIZERS_PARALLELISM=false` disables tokenizer parallelism in the local
server to avoid the fork warning. Never commit API keys or place them in
Flutter. These settings do not automatically load the web project's .env.

## Grounding and limitations

The model receives the question and selected indexed excerpts, not the
user's account details or authentication token. Do not submit private
information in tutor questions. The model chooses source identifiers; the
server matches them to retrieved records and builds reference labels and
excerpts itself. Unknown IDs, empty evidence, and an empty selection do
not return an unsupported answer. Index metadata and translations must
still be reviewed for provenance and correctness. A valid source ID does
not prove the model's explanation is faithful or complete, so users should
check the references and consult qualified scholars. The mobile adapter
currently uses the existing index's nearest-neighbor retrieval without
the web app's cross-encoder. It does not support persistent chat history,
live ingestion, or fatwa issuance. Production rollout requires privacy,
content quality, security and deployment review.
