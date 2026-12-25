import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/json_api_client.dart';
import 'live_lesson_api.dart';
import 'live_media.dart';

enum CallPhase { lobby, joining, waiting, connecting, connected, connectionFailed, leaving }

/// A foreground-only call. The server lease is authoritative and measured
/// conservatively with a monotonic clock, not the phone's wall clock.
class LiveLessonController extends ChangeNotifier {
  LiveLessonController({
    required this.api, required this.token, required this.requestId,
    required this.scholar, required this.onUnauthorized,
    this.mediaFactory = createLiveMedia,
  });

  final LiveLessonApi api;
  final String token;
  final int requestId;
  final bool scholar;
  final VoidCallback onUnauthorized;
  final LiveMediaFactory mediaFactory;
  final _clock = Stopwatch()..start();

  LiveLessonStatus? status;
  LiveRoom? _room;
  LiveMedia? media;
  CallPhase phase = CallPhase.lobby;
  String? message;
  bool loading = false, micEnabled = true, cameraEnabled = true;
  bool switchingCamera = false, resetting = false;
  bool _disposed = false, _polling = false, _negotiating = false;
  bool _peerReady = false, _sentSignal = false, _answerApplied = false;
  int _epoch = 0;
  int? _failedGeneration;
  String? _clientId, _pendingSdp;
  Timer? _poll, _lease, _connectTimer;
  Duration? _lastRequestStarted;
  Future<void> _peerCleanup = Future<void>.value();

  bool get active => _room != null && !_disposed;
  bool get canJoin => phase == CallPhase.lobby && !loading && status?.open == true;
  bool get peerPresent => _room?.peerPresent ?? false;
  int get presenceSeconds => status?.participants[scholar ? 'tutor' : 'student']?.seconds ?? 0;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _valid(int epoch) => !_disposed && epoch == _epoch;
  bool _current(int epoch, int generation) => _valid(epoch) && _room?.generation == generation;

  Future<void> refresh() async {
    if (_disposed || loading || phase != CallPhase.lobby) return;
    final epoch = _epoch;
    loading = true;
    message = null;
    _notify();
    try {
      final result = await api.status(token, requestId);
      if (_valid(epoch)) status = result;
    } on AuthException catch (error) {
      if (!_valid(epoch)) return;
      status = null;
      message = liveLessonError(error);
      if (error.statusCode == 401) onUnauthorized();
    } finally {
      if (_valid(epoch)) {
        loading = false;
        _notify();
      }
    }
  }

  Future<void> join({required bool video}) async {
    if (!canJoin || _disposed) return;
    final epoch = ++_epoch;
    final clientId = newLiveClientId();
    _clientId = clientId;
    phase = CallPhase.joining;
    message = null;
    micEnabled = true;
    cameraEnabled = video;
    _notify();
    var openingMedia = false;
    try {
      // Recheck before opening the OS permission prompt or starting capture.
      final fresh = await api.status(token, requestId);
      if (!_valid(epoch)) return;
      status = fresh;
      if (!fresh.open) {
        await _finish('The lesson is not currently open. Refresh to try again.');
        return;
      }
      openingMedia = true;
      final capture = mediaFactory();
      media = capture;
      await capture.prepare(video: video);
      if (!_valid(epoch)) return;
      openingMedia = false;
      final sent = _clock.elapsed;
      final room = await api.join(token, requestId, clientId);
      if (!_valid(epoch)) {
        unawaited(_release(room, clientId));
        return;
      }
      _apply(room, sent, epoch);
      if (!_valid(epoch)) return;
      _poll = Timer.periodic(Duration(seconds: room.status.pollSeconds), (_) {
        unawaited(pollNow());
      });
    } on AuthException catch (error) {
      if (_valid(epoch)) await _terminate(error);
    } catch (_) {
      if (_valid(epoch)) {
        await _finish(openingMedia
          ? 'Could not access the microphone or camera. Check permissions, or try joining audio only.'
          : 'The live lesson could not be started. Please try again.');
      }
    }
  }

  void _apply(LiveRoom value, Duration sent, int epoch) {
    if (!_valid(epoch)) return;
    final previous = _room;
    if (value.status.requestId != requestId || value.role != (scholar ? 'tutor' : 'student') ||
        (previous != null && previous.roomId != value.roomId)) {
      unawaited(_finish('The server returned an unexpected lesson room.'));
      return;
    }
    if (previous != null && value.generation < previous.generation) return;
    // A delayed signal response must not move the liveness deadline backwards.
    if (_lastRequestStarted != null && sent < _lastRequestStarted! &&
        previous != null && value.generation == previous.generation) {
      return;
    }
    _lastRequestStarted = sent;
    _room = value;
    status = value.status;
    if (!value.status.participants[value.role]!.present) {
      unawaited(_finish('Your live session expired. Join again.'));
      return;
    }
    final end = value.status.endsAt!;
    final left = end.difference(value.status.serverTime);
    final lease = Duration(seconds: value.status.leaseSeconds);
    final remaining = (left < lease ? left : lease) - (_clock.elapsed - sent);
    _lease?.cancel();
    if (remaining <= Duration.zero) {
      unawaited(_finish('The lesson time or connection lease expired. Join again if it is still open.'));
      return;
    }
    _lease = Timer(remaining, () {
      if (_valid(epoch)) {
        unawaited(_finish('The lesson time or connection lease expired. Join again if it is still open.'));
      }
    });
    if (previous == null || previous.generation != value.generation) {
      _resetLocalPeer();
    }
    if (!value.peerPresent) {
      phase = CallPhase.waiting;
      message = null;
    } else if (_failedGeneration == value.generation) {
      phase = CallPhase.connectionFailed;
    } else if (phase != CallPhase.connected) {
      phase = CallPhase.connecting;
    }
    _notify();
    unawaited(_negotiate(epoch));
  }

  void _resetLocalPeer() {
    _connectTimer?.cancel();
    _failedGeneration = null;
    _peerReady = false;
    _sentSignal = false;
    _answerApplied = false;
    _pendingSdp = null;
    final capture = media;
    if (capture != null) {
      // Invalidate/close the old peer immediately, independently of a
      // potentially long ICE gathering operation.
      _peerCleanup = _safeClose(capture);
    }
    phase = CallPhase.waiting;
    message = null;
  }

  Future<void> _safeClose(LiveMedia capture) async {
    try {
      await capture.closePeer();
    } catch (_) {
      // Native connection may have already been disposed.
    }
  }

  Future<void> pollNow() async {
    if (!active || _polling || resetting) return;
    final epoch = _epoch;
    final room = _room!;
    final client = _clientId!;
    _polling = true;
    try {
      final sent = _clock.elapsed;
      final next = await api.action(token, requestId, client, room, 'heartbeat');
      if (_valid(epoch)) _apply(next, sent, epoch);
    } on AuthException catch (error) {
      if (_valid(epoch)) await _terminate(error);
    } catch (_) {
      if (_valid(epoch)) await _finish('Connection to QuranConnect was lost. Join again.');
    } finally {
      if (_valid(epoch)) _polling = false;
    }
  }

  Future<void> _negotiate(int epoch) async {
    final room = _room;
    final capture = media;
    if (!_valid(epoch) || room == null || capture == null || !room.peerPresent ||
        _negotiating || resetting || _failedGeneration == room.generation) {
      return;
    }
    if (!room.offerer && room.remoteSignal == null && !_peerReady) return;
    final generation = room.generation;
    _negotiating = true;
    try {
      await _peerCleanup;
      if (!_current(epoch, generation)) return;
      if (!_peerReady) {
        await capture.openPeer(offerer: room.offerer, onState: (value) {
          if (_current(epoch, generation)) _connectionState(value, epoch, generation);
        }, onVideo: () {
          if (_current(epoch, generation)) _notify();
        });
        if (!_current(epoch, generation)) return;
        _peerReady = true;
        _connectTimer?.cancel();
        _connectTimer = Timer(const Duration(seconds: 35), () {
          if (_current(epoch, generation) && phase != CallPhase.connected) {
            _failPeer(generation);
          }
        });
      }
      if (!_sentSignal) {
        final remote = _room?.remoteSignal;
        if (!room.offerer && remote == null) return;
        final sdp = _pendingSdp ?? (room.offerer
          ? await capture.createOffer()
          : await capture.createAnswer(remote!.sdp));
        if (!_current(epoch, generation) || _failedGeneration == generation) return;
        _pendingSdp = sdp;
        final sent = _clock.elapsed;
        final response = await api.action(token, requestId, _clientId!, _room!, 'signal',
          signal: LiveSignal(room.offerer ? 'offer' : 'answer', sdp));
        if (!_current(epoch, generation)) return;
        if (response.generation == generation) _sentSignal = true;
        _apply(response, sent, epoch);
        if (!_current(epoch, generation)) return;
      }
      final answer = _room?.remoteSignal;
      if (room.offerer && answer != null && !_answerApplied && _failedGeneration != generation) {
        await capture.acceptAnswer(answer.sdp);
        if (_current(epoch, generation)) _answerApplied = true;
      }
    } on AuthException catch (error) {
      if (!_current(epoch, generation)) return;
      if (const {'stale_live_generation', 'live_peer_absent', 'live_offer_missing'}.contains(error.code)) {
        // The peer may have left or rejoined while ICE was gathering.
        // The next heartbeat supplies the new generation.
        return;
      }
      if (error.code == 'live_signal_exists') {
        _failPeer(generation);
      } else {
        await _terminate(error);
      }
    } catch (_) {
      if (_current(epoch, generation)) _failPeer(generation);
    } finally {
      if (_valid(epoch)) _negotiating = false;
    }
  }

  void _connectionState(LivePeerState value, int epoch, int generation) {
    if (_failedGeneration == generation) return;
    switch (value) {
      case LivePeerState.connected:
        _connectTimer?.cancel();
        phase = CallPhase.connected;
        message = null;
      case LivePeerState.connecting:
        phase = CallPhase.connecting;
      case LivePeerState.disconnected:
        phase = CallPhase.connecting;
        message = 'Media connection interrupted. Trying to reconnect…';
        _connectTimer?.cancel();
        _connectTimer = Timer(const Duration(seconds: 8), () {
          if (_current(epoch, generation) && phase != CallPhase.connected) _failPeer(generation);
        });
      case LivePeerState.failed:
        _failPeer(generation);
        return;
    }
    _notify();
  }

  void _failPeer(int generation) {
    _failedGeneration = generation;
    _connectTimer?.cancel();
    phase = CallPhase.connectionFailed;
    message = 'Could not establish the media connection. Retry, or use another network.';
    final capture = media;
    if (capture != null) _peerCleanup = _safeClose(capture);
    _notify();
  }

  Future<void> retryConnection() async {
    if (!active || resetting || phase != CallPhase.connectionFailed || !peerPresent) return;
    final epoch = _epoch;
    final room = _room!;
    resetting = true;
    _notify();
    try {
      final sent = _clock.elapsed;
      final result = await api.action(token, requestId, _clientId!, room, 'reset');
      if (_valid(epoch)) _apply(result, sent, epoch);
    } on AuthException catch (error) {
      if (!_valid(epoch)) return;
      if (error.code == 'stale_live_generation') {
        // Another participant already reset the room; heartbeat will refresh it.
        message = 'Refreshing the connection…';
      } else {
        await _terminate(error);
      }
    } catch (_) {
      if (_valid(epoch)) await _finish('Connection to QuranConnect was lost. Join again.');
    } finally {
      if (_valid(epoch)) {
        resetting = false;
        _notify();
        unawaited(pollNow());
      }
    }
  }

  void toggleMic() {
    if (!active || media == null) return;
    micEnabled = !micEnabled;
    media!.setMicEnabled(micEnabled);
    _notify();
  }

  void toggleCamera() {
    if (!active || media?.hasCamera != true) return;
    cameraEnabled = !cameraEnabled;
    media!.setCameraEnabled(cameraEnabled);
    _notify();
  }

  Future<void> flipCamera() async {
    if (!active || media?.hasCamera != true || !cameraEnabled || switchingCamera) return;
    final epoch = _epoch;
    switchingCamera = true;
    _notify();
    try {
      await media!.switchCamera();
    } catch (_) {
      if (_valid(epoch)) message = 'This camera could not be switched.';
    } finally {
      if (_valid(epoch)) {
        switchingCamera = false;
        _notify();
      }
    }
  }

  Future<void> _terminate(AuthException error) async {
    final unauthorized = error.statusCode == 401;
    await _finish(liveLessonError(error));
    if (!_disposed && unauthorized) onUnauthorized();
  }

  Future<void> _release(LiveRoom room, String client) async {
    try { await api.action(token, requestId, client, room, 'leave'); } catch (_) {
      // The lease expires automatically even if the network is unreachable.
    }
  }

  Future<void> leave({String reason = 'You left the lesson. Escrow is unchanged.'}) async {
    if (phase == CallPhase.lobby || phase == CallPhase.leaving) return;
    await _finish(reason);
  }

  Future<void> _finish(String reason) async {
    final epoch = ++_epoch;
    _poll?.cancel();
    _lease?.cancel();
    _connectTimer?.cancel();
    final capture = media;
    final room = _room;
    final client = _clientId;
    media = null;
    _room = null;
    _clientId = null;
    _lastRequestStarted = null;
    _peerCleanup = Future<void>.value();
    _peerReady = _sentSignal = _answerApplied = _polling = _negotiating = resetting = switchingCamera = false;
    _failedGeneration = null;
    _pendingSdp = null;
    loading = false;
    status = null; // Refresh authoritative status before another join.
    phase = CallPhase.leaving;
    message = reason;
    // Calling dispose synchronously disables tracks before its first await.
    final stopping = capture?.dispose();
    _notify();
    if (room != null && client != null) unawaited(_release(room, client));
    try {
      await stopping;
    } catch (_) {
      // A platform cleanup failure must not keep the UI in the call.
    }
    if (_valid(epoch)) {
      phase = CallPhase.lobby;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_finish(''));
    super.dispose();
  }
}
