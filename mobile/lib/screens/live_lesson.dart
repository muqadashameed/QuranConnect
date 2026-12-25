import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../live_lessons/live_lesson_api.dart';
import '../live_lessons/live_lesson_controller.dart';
import '../live_lessons/live_media.dart';
import '../theme.dart';

class LiveLessonScreen extends StatefulWidget {
  const LiveLessonScreen({
    super.key, required this.token, required this.requestId, required this.title,
    required this.otherName, required this.scholar, required this.onUnauthorized,
    this.api = const DjangoLiveLessonApi(), this.mediaFactory = createLiveMedia,
  });

  final String token, title, otherName;
  final int requestId;
  final bool scholar;
  final VoidCallback onUnauthorized;
  final LiveLessonApi api;
  final LiveMediaFactory mediaFactory;

  @override
  State<LiveLessonScreen> createState() => _LiveLessonScreenState();
}

class _LiveLessonScreenState extends State<LiveLessonScreen> with WidgetsBindingObserver {
  late final LiveLessonController _call;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _call = LiveLessonController(api: widget.api, token: widget.token,
      requestId: widget.requestId, scholar: widget.scholar,
      onUnauthorized: widget.onUnauthorized, mediaFactory: widget.mediaFactory);
    _call.addListener(_changed);
    unawaited(_call.refresh());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // System permission dialogs may briefly cause inactive without backgrounding.
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_call.leave(reason: 'The lesson was closed when you left the app. Refresh to rejoin.'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _call.removeListener(_changed);
    _call.dispose();
    super.dispose();
  }

  String _time(DateTime value) {
    final local = value.toLocal();
    final labels = MaterialLocalizations.of(context);
    return '${labels.formatShortDate(local)} · '
        '${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  String get _statusLabel => switch (_call.status?.phase) {
    'open' => 'Ready to join',
    'upcoming' => 'Lesson has not started',
    'ended' => 'Lesson time has ended',
    'unavailable' => 'Lesson is currently unavailable',
    'not_scheduled' => 'No confirmed lesson time',
    _ => 'Check lesson availability',
  };

  String get _callLabel => switch (_call.phase) {
    CallPhase.waiting => 'Waiting for ${widget.scholar ? 'student' : 'scholar'}',
    CallPhase.connecting => 'Connecting…',
    CallPhase.connected => 'Connected',
    CallPhase.connectionFailed => 'Connection unsuccessful',
    _ => 'Preparing lesson…',
  };

  Widget _message() {
    final message = _call.message;
    return message == null ? const SizedBox.shrink() : Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(message, key: const Key('live-message'),
        style: TextStyle(color: Theme.of(context).colorScheme.error, height: 1.4)),
    );
  }

  Widget _lobby() {
    final status = _call.status;
    return ListView(
      key: const Key('live-lobby'), padding: const EdgeInsets.all(20),
      children: [
        Text(widget.title, style: const TextStyle(color: quranInk, fontSize: 25, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text('${widget.scholar ? 'Student' : 'Scholar'}: ${widget.otherName}',
          style: const TextStyle(color: quranMuted, fontSize: 16)),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: quranTint, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(status?.open == true ? Icons.videocam_outlined : Icons.schedule, color: quranBlue),
              const SizedBox(width: 10),
              Expanded(child: Text(_statusLabel, style: const TextStyle(color: quranInk,
                fontSize: 18, fontWeight: FontWeight.w700))),
            ]),
            if (status?.startsAt case final DateTime start) ...[
              const SizedBox(height: 12),
              Text('Starts: ${_time(start)}', style: const TextStyle(color: quranInk)),
            ],
            if (status?.endsAt case final DateTime end) ...[
              const SizedBox(height: 6),
              Text('Ends: ${_time(end)}', style: const TextStyle(color: quranInk)),
            ],
            if (status?.open == true) ...[
              const SizedBox(height: 10),
              Text(status!.participants[widget.scholar ? 'student' : 'tutor']?.present == true
                ? 'The other participant is in the room.'
                : 'The other participant has not joined yet.',
                style: const TextStyle(color: quranMuted)),
            ],
          ]),
        ),
        _message(),
        const SizedBox(height: 22),
        if (_call.loading) const LinearProgressIndicator(),
        FilledButton.icon(
          key: const Key('live-join-video'), onPressed: _call.canJoin ? () => _call.join(video: true) : null,
          icon: const Icon(Icons.videocam_outlined), label: const Text('Join with audio & video')),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const Key('live-join-audio'), onPressed: _call.canJoin ? () => _call.join(video: false) : null,
          icon: const Icon(Icons.mic_none), label: const Text('Join audio only')),
        const SizedBox(height: 10),
        TextButton.icon(key: const Key('live-refresh'), onPressed: _call.loading ? null : _call.refresh,
          icon: const Icon(Icons.refresh), label: const Text('Refresh availability')),
        const SizedBox(height: 16),
        const Text('Your microphone and, if selected, camera will be used for this private call. '
          'Media is not recorded by QuranConnect. Connection setup may use a STUN server. '
          'Leaving the call does not release escrow.',
          style: TextStyle(color: quranMuted, height: 1.5)),
      ],
    );
  }

  Widget _preview({required bool local}) {
    final media = _call.media;
    final video = local ? media?.hasCamera == true && _call.cameraEnabled : media?.hasRemoteVideo == true;
    return Container(
      color: local ? const Color(0xFF32515A) : const Color(0xFF17343B),
      child: video && media != null
        ? (local ? media.localView() : media.remoteView())
        : Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(local ? Icons.person_outline : Icons.person, size: local ? 30 : 68, color: Colors.white70),
            const SizedBox(height: 5),
            Text(local ? 'You' : widget.otherName, textAlign: TextAlign.center,
              maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
            if (!local) const Text('Video off or connecting', style: TextStyle(color: Colors.white70, fontSize: 12)),
          ])),
    );
  }

  Widget _inCall() {
    final connected = _call.phase == CallPhase.connected;
    final seconds = _call.presenceSeconds;
    final elapsed = '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    return ListView(
      key: const Key('live-call'), padding: const EdgeInsets.all(16),
      children: [
        Text(widget.title, style: const TextStyle(color: quranInk, fontWeight: FontWeight.w700, fontSize: 20)),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: ColoredBox(color: const Color(0xFF17343B), child: Column(children: [
            Padding(padding: const EdgeInsets.all(12), child: Row(children: [
              Icon(connected ? Icons.check_circle : Icons.circle_outlined,
                size: 18, color: connected ? const Color(0xFF83E3B2) : Colors.white70),
              const SizedBox(width: 8),
              Expanded(child: Text(_callLabel, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
              Text(elapsed, style: const TextStyle(color: Colors.white)),
            ])),
            AspectRatio(aspectRatio: 4 / 3, child: Stack(fit: StackFit.expand, children: [
              _preview(local: false),
              Positioned(right: 12, bottom: 12, width: 92, height: 122,
                child: ClipRRect(borderRadius: BorderRadius.circular(12), child: _preview(local: true))),
            ])),
          ])),
        ),
        const SizedBox(height: 10),
        const Text('Timer shows server-observed room presence, not verified teaching time.',
          style: TextStyle(color: quranMuted, fontSize: 12)),
        _message(),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
          OutlinedButton.icon(key: const Key('live-mic'), onPressed: _call.toggleMic,
            icon: Icon(_call.micEnabled ? Icons.mic : Icons.mic_off),
            label: Text(_call.micEnabled ? 'Mute' : 'Unmute')),
          OutlinedButton.icon(key: const Key('live-camera'),
            onPressed: _call.media?.hasCamera == true ? _call.toggleCamera : null,
            icon: Icon(_call.cameraEnabled ? Icons.videocam : Icons.videocam_off),
            label: Text(_call.cameraEnabled ? 'Camera off' : 'Camera on')),
          OutlinedButton.icon(key: const Key('live-flip'),
            onPressed: _call.media?.hasCamera == true && _call.cameraEnabled && !_call.switchingCamera
              ? _call.flipCamera : null,
            icon: const Icon(Icons.cameraswitch_outlined), label: const Text('Switch camera')),
        ]),
        if (_call.media?.hasCamera != true) ...[
          const SizedBox(height: 8),
          const Text('Audio-only mode. Leave and rejoin with video to use your camera.',
            textAlign: TextAlign.center, style: TextStyle(color: quranMuted, fontSize: 12)),
        ],
        if (_call.phase == CallPhase.connectionFailed) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(key: const Key('live-reconnect'),
            onPressed: _call.resetting || !_call.peerPresent ? null : _call.retryConnection,
            icon: const Icon(Icons.refresh), label: const Text('Retry connection')),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(key: const Key('live-leave'), onPressed: () => _call.leave(),
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB52D37), foregroundColor: Colors.white),
          icon: const Icon(Icons.call_end), label: const Text('Leave lesson')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final lobby = _call.phase == CallPhase.lobby;
    final transitional = _call.phase == CallPhase.joining || _call.phase == CallPhase.leaving;
    return Scaffold(
      appBar: AppBar(title: const Text('Live lesson')),
      body: SafeArea(child: lobby ? _lobby() : transitional
        ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
            mainAxisSize: MainAxisSize.min, children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(_call.phase == CallPhase.joining ? 'Preparing your lesson…' : 'Leaving the lesson…'),
              if (_call.phase == CallPhase.joining)
                TextButton(onPressed: () => _call.leave(), child: const Text('Cancel')),
            ])))
        : _inCall()),
    );
  }
}
