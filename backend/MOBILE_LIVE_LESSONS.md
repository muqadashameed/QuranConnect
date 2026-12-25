# Mobile live lessons — backend signaling (phase 1)

This is the Django half of a one-to-one native WebRTC call. The Flutter live
lesson screen uses these endpoints to exchange native WebRTC descriptions.
Django does not carry audio/video media. No paid meeting service or API key is
introduced. See mobile/README.md for client setup and live media test steps.

## Run locally

From `backend` with the existing virtual environment:

```sh
python manage.py check --settings=config.mobile_dev_settings
python manage.py migrate --settings=config.mobile_dev_settings
python manage.py makemigrations --check --dry-run --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api.test_live_lessons --settings=config.mobile_dev_settings
python manage.py test apps.mobile_api --settings=config.mobile_dev_settings
python manage.py purge_live_signals --settings=config.mobile_dev_settings
```

No additional Python dependencies are needed. Use the existing mobile API token
authentication. All routes below require a current token; a room identifier alone
grants no access. Django's development HTTP settings are for local testing only;
use HTTPS, safe request logging and scheduled cleanup before deploying.

## API contract

Base: `/api/v1/live-lessons/requests/<request_id>/`. POST requests are JSON.

- GET base: time window status (`not_scheduled`, `upcoming`, `open`, `ended`,
  or `unavailable`), server time, interval, and participant presence. No SDP,
  device IDs, or room credentials returned. Open is advisory; join revalidates
  the authoritative award, escrow, account verification and interval under locks.
- POST `join/`: `{"client_id":"<UUID>"}` (random UUID per calling client).
  Allowed only during a confirmed interval, inclusive start/exclusive end.
  Returns a shared room UUID, generation, own role, offerer flag, peer presence,
  timestamps and the remote signal (if any). Repeating the same client ID is
  safe; a different active device is rejected until leave or lease expiration.
- POST `action/`: `{"room_id":"<UUID>","client_id":"<UUID>","action":"heartbeat"}`.
  Poll every 3 seconds (including while negotiating) and close local media if
  access fails or the confirmed end is reached. A participant is absent after
  20 seconds with no request. Expired clients must join again.
- `action: "signal"` additionally requires `generation`, `signal_type`
  ("offer" for scholar, "answer" for student), and `sdp` (max 64 KiB).
  Use non-trickle ICE: gather candidates into the local SDP before sending.
  Only the other authenticated participant may obtain it, via the response
  to their own join/heartbeat request. Identical signal retries are allowed;
  a changed signal requires resetting the generation. No signaling outside
  the interval or after escrow/authorization becomes invalid.
- `action: "reset"` with current `generation`: clear the current negotiation
  and start a new generation (e.g. failed ICE connection). Both clients must
  rebuild their peer connection on generation change.
- `action: "leave"`: clears the caller's lease and negotiation without
  ending the other participant's ability to rejoin. The client must locally
  stop tracks and close the peer connection even if the HTTP request fails.

Every join/action response has `role`, `room_id`, `generation`, `offerer`,
`peer_present`, `remote_signal` (null or type/SDP), and participant entries
keyed by "student" and "tutor". The scholar waits for the student before
creating an offer. On generation change, discard previous ICE/SDP and never
reuse the old RTCPeerConnection. A stale room or stale device ID is a 409;
refresh status and rejoin only if the interval is still open.

## Attendance and privacy

`presence_seconds` counts only observed intervals between server requests
within the lease. It is **signaling presence**, not verified audio/video
connection, attendance, teaching quality, or automatic payment eligibility.
First join and last seen are server timestamps. A room corresponds to the
exact confirmed interval; a changed schedule cannot use previous room IDs.
No microphone/camera media is received or recorded by Django. SDP can contain
network addresses: keep it private, do not log payloads, and run
`purge_live_signals` every minute in the deployment environment to clear
ended rooms' SDP/device leases. Completion also clears them. Presence metadata
remains for later student/scholar history UI. Direct WebRTC media cannot be
remotely revoked by the signaling server alone; the mobile client must close
media when access is revoked, its lease fails, or the interval ends.

## Payments and manual completion

Joining, leaving, timing out and signaling do not mark a lesson complete,
release escrow, or change either wallet. The existing explicit student
confirmation and feedback workflow remains authoritative.

## Client integration and remaining work

The Flutter calling view implements permissions, local/remote rendering,
microphone and camera controls, and leave/reconnect handling. Actual media
still requires real-device tests and a TURN relay for networks that cannot
establish a direct connection. Backend and Flutter automated tests exercise
simulated signaling and authorization, not physical media.
