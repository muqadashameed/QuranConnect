# QuranConnect Mobile

A Flutter client for QuranConnect, built for Android and iOS. The mobile app
uses the existing Django user model through a versioned authentication API.

## Development setup

- Flutter 3.50.3 / Dart 3.14.3 (the current project toolchain)
- Android Studio and an Android emulator, or Xcode and an iOS simulator
- Python 3.12, PostgreSQL and the isolated backend development settings

Follow [the backend setup guide](../backend/MOBILE_AUTH.md), then start the
Django server from the backend directory:

```sh
python manage.py runserver 127.0.0.1:8000 --settings=config.mobile_dev_settings
```

In another terminal, from the mobile directory:

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d emulator-5554
```

The debug client connects to 10.0.2.2:8000 on the Android emulator or
127.0.0.1:8000 on other local platforms. These settings are for development
only; use disposable test credentials. iOS development needs separate
simulator verification. The release client requires an HTTPS endpoint:

```sh
flutter run --dart-define=QURANCONNECT_API_BASE_URL=https://your-api.example/api/v1/auth/
```

## Authentication and dashboard scope

- Welcome and student/scholar selection
- Registration against Django and server-side validation
- Username/password sign-in and 24-hour token sessions
- Role-specific student and scholar dashboards with Home, Requests/Jobs, Messages and Profile navigation
- Live account status, scholar verification status, refresh and sign-out
- Connected learning request lists, two-step student posting, pagination and request details; scholars browse open jobs
- Verified scholar proposal submission, received proposal review for the owning student, and a paginated My proposals screen
- Student proposal notifications and scholar verification decision notifications with unread counts
- Scholar verification form, native document selection, server review status and admin feedback
- Live student wallet and scholar earnings, simulated deposits and paginated transaction history
- Student proposal acceptance, confirmation of one hourly rate in simulated escrow, and updated request/proposal status
- Student and scholar conversation inbox, text chat, unread badges and linked message alerts
- Server-confirmed student lesson completion, simulated escrow release, scholar receipt and completion alerts
- Clearly marked module previews for scholar search, AI tutor and recitation

The token is held only in memory. Restarting the app requires signing in again.
Secure persistent session storage, refunds, and AI services are subsequent milestones. The dashboard navigation follows the approved FYP student request / scholar proposal workflow; no placeholder module displays fabricated backend data. The isolated
backend and local HTTP connection are not production deployments.

## Code organization

- `lib/api/`: shared JSON networking and error handling
- `lib/auth/`: authentication models and calls
- `lib/learning/`: typed learning request, proposal and lesson completion models and calls
- `lib/messaging/`: typed conversation and message API, session-scoped send retries
- `lib/verification/`: typed verification API and native document selection
- `lib/screens/`: onboarding, authentication and signed-in account
- `lib/theme.dart`: shared QuranConnect visual theme
- `test/`: widget and API contract tests

## Testing the proposal flow

Use the isolated mobile development database and disposable student and scholar
accounts. Students post a request and open its **Review proposals** screen.
Scholars browse **Active jobs**, open a request and select **View or submit
proposal**. Only approved, verified scholars can submit; unverified accounts
can browse. The scholar's **My proposals** dashboard tile shows submission
status even after a request is no longer open. The server prevents duplicate
submissions and enforces account ownership.

Document verification and proposal acceptance are connected. No money is
reserved on proposal submission; only the owning student can accept a pending
proposal for an open request.

## Testing proposal notifications

Apply the notifications migrations in the isolated backend settings before
running the new mobile client. The server creates one unread student alert
for every new mobile proposal submission. Existing proposals are not
backfilled. With the student signed in, the notification bell refreshes on
login, tab selection, app resume and return from the inbox. The inbox supports
manual refresh and pagination, and opening a linked alert marks it read and
shows the received proposals. Only the recipient can read or mark an alert.
This is an in-app notification inbox; background/device push notifications
are not configured.

## Testing scholar verification

Follow [the private admin review guide](../backend/MOBILE_VERIFICATION.md).
Use a new disposable scholar; the previously manually approved account cannot
submit again. In Android, run `flutter pub get` and restart the app (native file
picker plugin changes require a rebuild, not hot reload). Open **View verification**
from the scholar home or profile. Supply qualification, institute, years of
experience and optional subjects, then select a certificate (PDF/JPEG/PNG) and
identity image (JPEG/PNG). Each file must be non-empty and at most 5 MiB.

Submit, confirm the pending state and open the local Django admin on the Mac.
Review both attachments, then approve or reject with feedback. The scholar may
refresh verification status or open the decision notification from the bell.
Returning to the dashboard refreshes the authenticated account so approved
scholars can submit proposals. Pending/approved submissions are read-only;
rejected scholars must select both documents again. Never use real identity
information on local HTTP. The picker can create temporary OS-managed copies.

## Testing the mobile wallet

Apply the [wallet backend migrations](../backend/MOBILE_WALLET.md), then run the
mobile server and app. Sign in as a student and open **Wallet** on the dashboard.
Enter a simulated amount between USD 0.01 and 1000.00, submit it and verify the
updated balance and transaction. Refresh, leave and reopen the wallet to check
that the balance persists on the server. A scholar can open **Earnings and wallet**
but cannot add test funds. The held balance represents active escrow, not funds
available for spending; proposal acceptance reserves funds and student lesson
confirmation releases the reservation. Refund actions are not yet connected.

A deposit request ID is retained for an ambiguous retry in the current signed-in
app session, including when returning to the wallet screen. After an uncertain
response and app restart or sign-out, check the existing transaction history before
starting a new deposit. No real money, card payments or withdrawals are supported.

## Testing proposal acceptance and escrow

Start the isolated backend with the [proposal award API](../backend/MOBILE_AWARDS.md)
and run the Flutter client. No new migrations or dependency packages are needed
if the wallet backend was previously set up.

1. Sign in as a student with a pending proposal from an approved scholar.
2. Add enough simulated funds through **Home > Wallet**.
3. Open **Requests > Request details > Review proposals**. Select **Accept proposal**.
4. Check the scholar name and exactly one proposed hourly rate in the dialog.
   Cancel once to verify that nothing changes. Confirm with **Accept and reserve**.
5. Verify the server-confirmed reservation, balance after acceptance, Awarded
   proposal, and Rejected competitors. Returning to Request details refreshes status.
6. Reopen Wallet and check the debit entry and active escrow amount.
7. Sign in as the selected scholar. Check the award notification, My proposals
   status and pending earnings in escrow. Available earnings do not increase.
8. Use a different open request with insufficient funds to verify the error.
   Return to the wallet, fund it, and retry only after confirming the request status.

The same confirmation is available when a student opens received proposals
from a notification. The API alone decides the award amount and wallet balances.
During acceptance the app disables other acceptance actions. If the result
cannot be confirmed, it reloads the proposals before allowing another attempt;
check the wallet history as well. Repeating an already completed award does not
reserve the amount twice. Refunds, withdrawals and real payments are outside the simulated award and
completion workflows.

Run `flutter analyze` and `flutter test` before emulator testing.

## Testing conversations

Use the already migrated [mobile messaging backend](../backend/MOBILE_MESSAGING.md).
No additional migrations or Flutter packages are introduced by the chat screens.

1. Accept a scholar proposal using disposable local test accounts and simulated funds.
2. Sign in as the student, open **Messages**, and select the awarded request.
3. Send a text message, then sign out and sign in as the selected scholar.
4. Check the unread badge and open the chat from Messages or the notification bell.
5. Send a reply, switch back to the student, and confirm delivery and read receipts.
6. With chat open, a new message from the other participant appears during foreground polling.
7. Check that an unrelated account has no access to the conversation.

Inbox pagination and older history use server-side paging. Inbox refresh runs
every ten seconds while its first page is visible; chat refresh polls every
five seconds while visible. Pull to refresh the inbox or use its refresh button.
Reading a conversation near the newest messages acknowledges incoming messages;
fetching the inbox alone does not. A failed/uncertain send keeps its text and
request UUID in memory so a retry cannot create a duplicate server message.
If the app is restarted or the account signs out after an uncertain send,
check the chat history before sending again.

This milestone provides foreground text messaging, not background push,
WebSockets, attachments, typing indicators or voice/video calls. Closed
conversations are read-only. All tests use simulated local accounts.

## Testing lesson completion and escrow release

Use the already migrated mobile lesson completion backend, the isolated local
database and disposable accounts. No extra Flutter dependencies are needed.
Only the owning student can confirm completion of an awarded lesson whose
simulated escrow is held. The app never calculates the release from the
proposal rate or charges the student again; the backend is authoritative.

1. Sign in as a student with an awarded learning request and pending escrow.
   Before completion, note the available balance and the reserved amount.
2. Open **Requests > Request details > Lesson completion**, or open **View
   lesson status** on the awarded proposal. The linked chat also has a
   **Lesson status** action in its app bar.
3. Select **Confirm lesson completion**, inspect the scholar and exact
   reserved amount, then cancel once. Verify nothing has been released.
4. Confirm with **Complete and release**. Check the completed receipt,
   released amount and updated wallet totals. Returning to requests should
   show the request as Closed. The linked conversation becomes read-only.
5. Reopen the student wallet: the available balance is unchanged from
   after acceptance, and the held balance decreases by the released amount.
6. Sign in as the awarded scholar. Open either of the **Project completed** and **Payment received** notifications, or
   **Home > My proposals > View lesson status**. Check the released receipt,
   available earnings, pending escrow and single wallet credit. Wallet history identifies the learning project by title rather than a request number. Scholars
   cannot confirm completion themselves.
7. Refresh/reopen the receipt and verify no duplicate credit. A failed or
   uncertain confirmation triggers a fresh status request. If that refresh
   fails, confirmation stays disabled until a successful status fetch.
   Frozen, refunded or inconsistent escrow cannot be released by this screen.

These are simulated balances, not real payment processing. Refunds, disputes,
withdrawals and production payment integration remain separate work.

### Completion notification and wallet labels

Apply mobile_api migrations 0004 and 0005 before restarting the backend.
For valid older completions, the existing scholar payment alert is renamed
and the separate project-completed alert is added without releasing funds
again. After signing in as the scholar, refresh Wallet and Notifications to
check both alerts and the project-named transaction. Both alerts link to the
same lesson receipt but have independent unread status. All amounts remain
simulated; these are in-app notifications, not device push notifications.


## Testing scholar ratings and reviews

Use the migrated mobile review backend and disposable student and scholar accounts.
No extra Flutter dependencies are required.

1. As the student, open a completed learning request and choose **View lesson
   completion > Rate or view review**. The same review action appears on the
   completed lesson receipt opened from proposals or the linked conversation.
2. Choose one to five stars and optionally enter a review of up to 1,000 characters.
   Cancel the confirmation once and verify the review was not submitted.
3. Submit the review and check the saved rating, text, project title and scholar
   rating summary. Refresh the screen: the saved review is read-only.
4. Sign in as the selected scholar and use the notification bell to open
   **New scholar review**. Verify the project title, student name, rating and
   comment. The notification is marked read independently of other alerts.
5. Open **Home > Ratings and reviews** to view received feedback, the
   server-calculated average and total count. The list is paginated; the
   summary covers all eligible reviews rather than just the loaded page.
6. A scholar without reviews sees **No reviews yet**, not a fabricated default
   rating. Incomplete lessons and other roles cannot submit reviews.
   A failed write is reconciled against the server before another attempt.

This milestone supports one permanent student review per eligible completed
lesson and in-app review alerts. Public scholar discovery, review moderation
and push notifications are separate milestones. Ratings do not alter wallets.

Run `flutter analyze` and `flutter test` before the emulator walkthrough.


## Testing scholar discovery and recommendations

Use the [mobile scholar discovery backend](../backend/MOBILE_SCHOLAR_DISCOVERY.md).
No new Flutter packages or database migrations are required.

1. Sign in as a student and open **Home > Find scholars**. The directory shows
   only approved, active scholars with professional profile details and
   genuine completed-lesson rating summaries.
2. Search for a scholar's name and use **Filters** to narrow by subject,
   qualification, gender or minimum rating. Select **Clear** to reset
   the current search and additional filters. Use **Load more scholars**
   when another page is available.
3. Open a scholar card. The profile is fetched again from the server and
   displays the real subject text, education, experience and average rating.
   Unrated scholars display **No reviews yet**.
4. Select **Match a learning request** from the general directory (or open
   **Requests** directly), then open one of your own Open requests and
   select **Find matching scholars**. The recommendation list displays
   the request title, matching subject and gender preference returned
   by the server. Clearing additional filters never removes the request scope.
5. Try a request with no matching approved scholars and confirm the
   appropriate empty state. A scholar whose approval has been revoked
   can no longer be opened. Only open, owned requests can be used
   for recommendations.

The directory exposes aggregate ratings, not private review comments,
student identities, document uploads or staff notes. Recommendations use
listed subjects and request preferences, not a suitability prediction or
availability guarantee. Students continue to post learning requests and
accept incoming proposals through the existing marketplace workflow.


## Testing AI Quran Tutor

Use the [mobile AI Quran Tutor backend](../backend/MOBILE_AI_TUTOR.md).
No additional Flutter packages or migrations are needed.

1. Run `flutter analyze` and `flutter test`. Tests use synthetic answer
   fixtures, not actual scripture or a live language model.
2. For real answers, follow the backend guide to install its optional
   AI packages, configure a populated knowledge index and set the Groq
   key in the backend environment. The index is gitignored and is not
   downloaded by Git. Start Django with mobile development settings.
3. Open **Home > AI Quran tutor** as a student. Try the patience question
   or type your own (3–500 characters). Check the loading and answer states.
4. Expand each reference and check the original indexed excerpt and Arabic
   where available. Test an off-topic question: insufficient evidence
   should display the no-references state, not invented sources.
5. Verify that the tutor shows an error and allows retry if the provider
   or backend is unavailable. Sign-out and leaving the screen discard
   the local conversation. The clear action resets the current chat.

The initial tutor is an independent-question interface: only the current
question is sent, earlier messages are displayed locally and are not sent
as context. There is no persistent chat history. Questions go to the AI
service; do not include private information. Source IDs are checked against
retrieved backend records, but the accuracy of explanations and source
metadata still requires review. This is educational guidance, not a fatwa.
The app waits up to 60 seconds for tutor transport (65 seconds for the
outer request), while other module timeouts stay unchanged.


## Testing Quran recitation practice

Use the [recitation backend guide](../backend/MOBILE_RECITATION.md).
No backend migrations are required. Run `flutter pub get` to resolve the
record, audioplayers and path_provider plugins, then commit the generated
pubspec.lock. Run `flutter analyze` and `flutter test` before the walkthrough.
Fully stop and relaunch the app after adding native plugins.

1. Start Django with the populated Quran index and server-side Groq API key.
   Sign in as a student and open **Home > Tajweed recitation analysis**.
2. Automatic detection is the default. Start with a recording or upload a file;
   choose **Choose verse manually** if you want to select the verse first.
   For manual practice, enter a surah and ayah number and load the verse.
3. Start recording and allow the microphone. Recite one ayah or, in automatic
   mode, up to ten complete consecutive ayahs from the same Surah;
   stop after at least a second. The app stops at 55 seconds, leaving
   headroom under the backend 60-second limit. Enable emulator host mic
   input and grant macOS microphone access if needed.
4. Listen to the recording, check consent and select **Detect verse**. Check
   the named Surah, ayah or ayah range, and Arabic text; then confirm the intended
   verse or passage. A multi-ayah candidate requires an exact normalized match.
   Multiple identical or similar verses can be suggested. If there is no match,
   choose the intended verse manually without uploading again, or detect again
   with fresh consent. Manual practice uses **Analyze recitation** directly.
   Verify the recognized transcript, percentage and word statuses only after
   confirmation. No transcript must display a retry message without a score.
5. Discard clears old audio, detection, consent and feedback. For automatic
   detection, **Change verse** returns to the existing suggestions without
   another audio upload. Confirmation tokens expire after ten minutes.
   Deny microphone access and verify recovery. Test silence, very quiet audio,
   a recording with an isolated click, unclear speech and a normal recording. An upload failure requires
   renewed consent before retrying; no automatic retries.

The app requests mono 16-bit PCM WAV at 16 kHz. Android minimum SDK is 24,
and iOS includes the microphone usage description. Test native recording
and playback on both platforms before distribution. Audio lives in private
temporary storage for playback and is removed on normal exit, discard or
replacement; abrupt process termination may leave cache files until the OS
clears them. Neither backend nor app creates persistent practice history.
The audio is sent to Groq only on explicit upload consent; provider-side
retention depends on its policy. The score measures recognized wording,
not pronunciation, makharij or Tajweed rules. Speech recognition can make
mistakes. Consult a qualified scholar. Tests use fake recording sessions
and synthetic text rather than live audio.


### Importing an existing recitation

Choose **Upload recording** directly in automatic mode, or after loading a
verse in manual mode, to select a
WAV, MP3 or M4A file (1–60 seconds, at most 6 MiB). Standard WAV must be
mono 16-bit PCM at 8–48 kHz. MP3 and M4A may be stereo: Django decodes
them to mono PCM WAV before transcription. Install FFmpeg on the backend
as described in [the recitation backend guide](../backend/MOBILE_RECITATION.md).
No new Flutter dependencies or database migrations are required.

The system picker shows files without a MIME-type filter, so recordings
with inconsistent Android media labels can still be selected. QuranConnect
checks the WAV, MP3 or M4A extension and the size limit itself; other
files are rejected with an explanatory message. The file picker reads a
bounded local copy. WAV headers and duration are
checked locally; MP3/M4A audio is decoded and validated by Django at
analysis time, before the transcription provider receives audio. Local
playback uses the device's supported audio decoders. Choosing a file does
not contact Groq; listen locally and explicitly consent before analyzing.
Discard the current clip before choosing another. Cancelling the picker
changes nothing, and a rejected file can be replaced. The app removes its
private copy on discard or normal exit; it never deletes the original
source file. The platform file picker may maintain its own temporary cache.

Test WAV, MP3 and M4A selection, playback, invalid and overlong files,
cancellation, consent and analysis on both platforms. The backend requires
FFmpeg for compressed imports; missing FFmpeg returns a recoverable
service-unavailable error, without sending the audio to Groq.


### Reference recitation

Load an ayah manually or confirm an automatic detection result. Tap **Listen
to reference** (or **Listen to ayah N** for a multi-ayah passage) to hear
Mishary Rashid Alafasy's per-ayah MP3 from [EveryAyah](https://everyayah.com/recitations_ayat.html).
Playback requires internet; it uses a fixed HTTPS source determined by the
canonical Surah and ayah numbers, with no recording, transcript or session token
sent to that service. Reference playback and microphone recording are mutually
exclusive. Stop playback, then compare with your own saved recording. Audio is
not bundled or redistributed by this app; confirm third-party playback terms
and availability before production release. Chapter names and ayah counts
follow [Quran.com](https://quran.com/surahs).

Automatic detection works against the configured Quran index, not a
generative prediction of the verse. It may be ambiguous or miss poor
transcriptions. Confirming an ayah sends only the selected numbers and the
signed detection token, not another audio file. Test a known verse, repeated
wording, no match, manual fallback, expired confirmation and changing or
discarding the recording. The app retains no persistent detection history.

## Recitation history and My Quran Progress

After a scored manual or automatically confirmed recitation, select
**Save to practice history** if you want to keep the practice summary.
The backend verifies the signed result and saves one logical attempt;
retrying the same save after a network error does not create duplicates.
A save token expires after 15 minutes. Recording, detection, silence,
unscored results and opening feedback do not create history.

On the student dashboard, open **My Quran Progress** to view saved attempts,
distinct ayahs practiced, the average and best recognized-word match, the
current and longest practice streaks, a seven-day score chart and canonical
expected words needing review over the last 30 days. Scores measure recognized
wording, not Tajweed, memorization, or mastery. History is paginated, newest
first. Use **Practice again** to preselect a single verse or return to automatic
detection for a multi-ayah passage. Use **Delete** to confirm permanent removal
of an attempt and recalculate the statistics.

The time zone defaults to UTC; select **Time zone → Use Pakistan time** or
enter another IANA time-zone name for weekly progress and streaks. The
selection is retained during the current signed-in session; individual history
timestamps are displayed in the device's local time. Recordings and transcripts
are not retained in practice history. Only saved summaries are stored by the
backend. Earlier results are not backfilled.

Requires the backend migration `mobile_api.0007_mobilerecitationattempt`.
See [the history API guide](../backend/MOBILE_RECITATION_PROGRESS.md).
No new mobile packages are required. Verify authenticated flows, optional
save, empty history, manual and automatic results, deleting an attempt,
time-zone changes, pagination and unauthorized-session handling with
`flutter analyze` and `flutter test`, then repeat the save/reload/delete
workflow on an emulator or physical device.

## Lesson scheduling and calendar

The lesson calendar is available to both authenticated roles. Students open
**Lesson calendar** from Manage learning; scholars open **Teaching sessions**
and can select **Manage availability**. The dashboard tile previews the next
confirmed lesson when available. The calendar is a week-by-week agenda using
the device's local time zone, with an **Awarded requests** view that includes
awards which do not yet have a lesson time. Awarded request/proposal details
also link to the lesson schedule.

1. A verified scholar adds a future dated availability window.
2. Either participant opens the awarded request and proposes a time entirely
   within a shared window (15–120 minutes).
3. The other participant confirms or declines; the proposer can withdraw.
4. For a reschedule, the original confirmed time stays booked until the
   change is accepted. A missed lesson can be rescheduled. Participants can
   cancel an upcoming time without cancelling the request or releasing escrow.
5. Both roles can view their calendar by week, see pending and confirmed times,
   and refresh after another participant changes the schedule.

The server controls revision numbers, booking permissions, availability and
overlap checks. Conflicts and ambiguous network failures refresh the request
before another mutation is attempted. Times are sent with explicit UTC offsets
and displayed in the device's local time zone. Availability windows may cross
midnight; neither the booking UI nor the availability editor changes prices
or payment status.

Scheduling notifications use the existing in-app inbox and open the private
Awarded requests list (the backend does not supply a scheduling notification
deep-link ID). Reminders must be generated by the backend
`send_lesson_reminders` command; there is no push notification or background
reminder scheduler in this version. Recurring availability and multiple lessons
per award are not supported.

Requires `mobile_api.0008_mobilelessonschedule_mobilescholaravailability` and
`notifications.0006_alter_notification_type`. No new Flutter packages.
See [the backend API guide](../backend/MOBILE_SCHEDULING.md).

Run `flutter analyze` and `flutter test` (or the focused
`flutter test test/scheduling_api_test.dart test/scheduling_screen_test.dart`).
On an emulator, use an awarded request and two accounts to check availability,
initial proposals, confirmation, rejected and accepted reschedules, cancellation,
calendar updates, notifications, and unchanged escrow/wallet balances.


## Live lessons (Android / iOS)

Confirmed awarded lessons now have an **Open live lesson / Join live lesson**
button in the lesson schedule detail. The private lobby checks the authoritative
backend status and offers **Join with audio & video** or **Join audio only**.
Camera/microphone access is requested only when a user chooses to join.

From `mobile/` (after applying backend migration 0009):

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d emulator-5554
```

This adds `flutter_webrtc: 1.8.0`. A full stop/rebuild is necessary to register
the new native plugin; hot reload alone does not install it. Run
`flutter pub get` locally to resolve and update `pubspec.lock`. Commit that
resolved lockfile after validation. Android has camera/network/audio permissions,
and iOS uses the camera and microphone usage strings; no foreground call is
opened on denied permission. Flutter 3.44+ defaults to Swift Package Manager for plugin integration; test
on a supported iOS simulator/device too.
Package documentation: https://pub.dev/packages/flutter_webrtc/versions/1.8.0

### Try a real call

1. Run the Django mobile dev server as usual. Use two separate signed-in
   instances (student and verified scholar, same awarded request and held
   escrow). One emulator cannot host both sides at once.
2. Confirm a short upcoming 15–30 minute slot, then wait until it begins.
3. Both participants open the schedule detail and the live lobby, refresh if
   needed, and choose audio only initially. Accept the microphone permission.
4. The scholar creates an offer, the student answers, and native WebRTC
   connection-state feedback changes the label to Connected. Verify **both**
   participants can hear the other. Then leave/rejoin with video and verify
   both previews/remotes, mute/unmute, camera off/on, and camera switch.
5. Leave on one side, rejoin, check the other side reconnects, and verify
   that leaving/backgrounding/disconnection/end of the time window stops
   capture. A network failure or a rejected/expired heartbeat ends local media.
6. Confirm that neither user has released escrow simply by leaving a call.
   The existing student completion and feedback workflow applies separately.

The call uses the current backend's 3-second polling lease, 20-second timeout,
non-trickle ICE SDP exchange, and generation-based negotiation. Only the
scholar creates an offer. The user can retry failed media negotiation without
creating a second room. If audio-only was chosen, leave and rejoin with video
to enable the camera; disabling camera during a video call disables the
outgoing track, but the camera may remain initialized until leaving.

### Network and production limitations

Direct WebRTC is implemented; it is not a guarantee of reachability on every
network. The development default STUN URL is
`stun:stun.l.google.com:19302` (a third-party network discovery service that
sees the device's network address). Override with your own STUN service using
`--dart-define=QURANCONNECT_STUN_URL=stun:your-host:3478`, or set the value empty
for host candidates only. There is no TURN relay or TURN credential service
configured yet. Emulator NAT, restrictive networks and mobile data may prevent
direct media from connecting even if both room participants are online.
A production deployment needs HTTPS and a TURN relay with short-lived,
server-issued credentials; never embed long-lived relay passwords in a build.
Actual Android/iOS media requires two running clients and physical-device
validation. Automated tests use injected fake signaling/media; they do not
prove hardware capture or network connectivity.

The timer shows server-observed signaling presence, not verified media
attendance. The call is foreground-only; backgrounding closes it. No media
recording is sent to Django. Run the backend `purge_live_signals` management
command periodically to remove expired SDP and device leases.
