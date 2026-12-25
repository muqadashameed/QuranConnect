import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform, ValueChanged, VoidCallback;
import 'package:flutter/widgets.dart' show Widget;
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

enum LivePeerState { connecting, connected, disconnected, failed }

/// Injectable boundary: the room/controller can be tested without native
/// camera, microphone, textures or a real peer connection.
abstract interface class LiveMedia {
  bool get hasCamera;
  bool get hasRemoteVideo;
  Widget localView();
  Widget remoteView();
  Future<void> prepare({required bool video});
  Future<void> openPeer({required bool offerer,
    required ValueChanged<LivePeerState> onState, required VoidCallback onVideo});
  Future<String> createOffer();
  Future<String> createAnswer(String offer);
  Future<void> acceptAnswer(String answer);
  Future<void> closePeer();
  void setMicEnabled(bool enabled);
  void setCameraEnabled(bool enabled);
  Future<void> switchCamera();
  Future<void> dispose();
}

typedef LiveMediaFactory = LiveMedia Function();

LiveMedia createLiveMedia() => WebRtcLiveMedia();

class WebRtcLiveMedia implements LiveMedia {
  // Direct ICE by default with a public STUN service for development.
  // The URL is configurable; never embed a long-lived TURN password in an app.
  static const _stunUrl = String.fromEnvironment('QURANCONNECT_STUN_URL',
    defaultValue: 'stun:stun.l.google.com:19302');
  final _local = rtc.RTCVideoRenderer();
  final _remote = rtc.RTCVideoRenderer();
  rtc.MediaStream? _stream;
  rtc.RTCPeerConnection? _peer;
  Future<void>? _preparing;
  bool _localInitialized = false, _remoteInitialized = false;
  bool _disposed = false, _remoteVideo = false;
  int _peerVersion = 0;

  @override
  bool get hasCamera => _stream?.getVideoTracks().isNotEmpty ?? false;
  @override
  bool get hasRemoteVideo => _remoteVideo;

  @override
  Widget localView() => rtc.RTCVideoView(_local, mirror: true,
      objectFit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover);

  @override
  Widget remoteView() => rtc.RTCVideoView(_remote,
      objectFit: rtc.RTCVideoViewObjectFit.RTCVideoViewObjectFitCover);

  @override
  Future<void> prepare({required bool video}) =>
      _preparing ??= _prepare(video);

  Future<void> _prepare(bool video) async {
    if (kIsWeb || !const {TargetPlatform.android, TargetPlatform.iOS}.contains(defaultTargetPlatform)) {
      throw StateError('Live media is supported on Android and iOS.');
    }
    await _local.initialize();
    _localInitialized = true;
    if (_disposed) return;
    await _remote.initialize();
    _remoteInitialized = true;
    if (_disposed) return;
    final stream = await rtc.navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': video ? {
        'facingMode': 'user', 'width': {'ideal': 640}, 'height': {'ideal': 480},
        'frameRate': {'ideal': 24},
      } : false,
    });
    if (_disposed) {
      await _stopStream(stream);
      return;
    }
    _stream = stream;
    if (stream.getAudioTracks().isEmpty || (video && stream.getVideoTracks().isEmpty)) {
      throw StateError('Requested media is unavailable.');
    }
    _local.srcObject = stream;
    // Native local rendering previews video only; setting renderer.muted
    // would mute the actual outgoing microphone track.
    try {
      await rtc.Helper.setSpeakerphoneOn(true);
    } catch (_) {
      // Keep the platform's default audio route if speaker selection fails.
    }
  }

  bool _isCurrent(rtc.RTCPeerConnection peer) => !_disposed && identical(peer, _peer);

  void _checkPeer(rtc.RTCPeerConnection peer) {
    if (!_isCurrent(peer)) throw StateError('Peer connection was closed.');
  }

  @override
  Future<void> openPeer({required bool offerer,
      required ValueChanged<LivePeerState> onState, required VoidCallback onVideo}) async {
    if (_disposed || _stream == null) throw StateError('Media is not ready.');
    await closePeer();
    if (_disposed) throw StateError('Media was closed.');
    final version = ++_peerVersion;
    final peer = await rtc.createPeerConnection({
      'sdpSemantics': 'unified-plan',
      'iceServers': [
        if (_stunUrl.isNotEmpty) {'urls': _stunUrl},
      ],
    });
    if (_disposed || version != _peerVersion) {
      await _disposePeer(peer);
      throw StateError('Peer connection was replaced.');
    }
    _peer = peer;
    peer.onConnectionState = (state) {
      if (!_isCurrent(peer)) return;
      switch (state) {
        case rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          onState(LivePeerState.connected);
        case rtc.RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          onState(LivePeerState.disconnected);
        case rtc.RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        case rtc.RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          onState(LivePeerState.failed);
        default:
          onState(LivePeerState.connecting);
      }
    };
    peer.onTrack = (event) {
      if (!_isCurrent(peer) || event.streams.isEmpty) return;
      // Both QuranConnect peers attach their tracks with a stream ID.
      // The remote renderer also remains attached for audio-only lessons.
      _remote.srcObject = event.streams.first;
      _remoteVideo = event.streams.first.getVideoTracks().isNotEmpty || event.track.kind == 'video';
      onVideo();
    };
    final stream = _stream!;
    for (final track in stream.getTracks()) {
      _checkPeer(peer);
      await peer.addTrack(track, stream);
    }
    _checkPeer(peer);
    // An audio-only scholar must still offer a video receiving m-line so a
    // student who chose video can send their video without a second negotiation.
    if (offerer && !hasCamera) {
      await peer.addTransceiver(kind: rtc.RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: rtc.RTCRtpTransceiverInit(direction: rtc.TransceiverDirection.RecvOnly));
    }
    _checkPeer(peer);
  }

  rtc.RTCPeerConnection get _currentPeer {
    final peer = _peer;
    if (peer == null || _disposed) throw StateError('No current peer.');
    return peer;
  }

  // The backend uses non-trickle ICE. Wait for all candidates to be gathered
  // into the local description rather than trying to send candidates separately.
  Future<String> _gather(rtc.RTCPeerConnection peer, rtc.RTCSessionDescription description) async {
    await peer.setLocalDescription(description);
    final watch = Stopwatch()..start();
    while (true) {
      _checkPeer(peer);
      final state = await peer.getIceGatheringState();
      _checkPeer(peer);
      if (state == rtc.RTCIceGatheringState.RTCIceGatheringStateComplete) break;
      if (watch.elapsed >= const Duration(seconds: 12)) {
        throw StateError('ICE gathering timed out.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final local = await peer.getLocalDescription();
    _checkPeer(peer);
    final sdp = local?.sdp;
    if (sdp == null || sdp.isEmpty) throw StateError('Media negotiation failed.');
    return sdp;
  }

  @override
  Future<String> createOffer() async {
    final peer = _currentPeer;
    final offer = await peer.createOffer();
    _checkPeer(peer);
    return _gather(peer, offer);
  }

  @override
  Future<String> createAnswer(String offer) async {
    final peer = _currentPeer;
    await peer.setRemoteDescription(rtc.RTCSessionDescription(offer, 'offer'));
    _checkPeer(peer);
    final answer = await peer.createAnswer();
    _checkPeer(peer);
    return _gather(peer, answer);
  }

  @override
  Future<void> acceptAnswer(String answer) async {
    final peer = _currentPeer;
    await peer.setRemoteDescription(rtc.RTCSessionDescription(answer, 'answer'));
    _checkPeer(peer);
  }

  @override
  void setMicEnabled(bool enabled) {
    for (final track in _stream?.getAudioTracks() ?? <rtc.MediaStreamTrack>[]) {
      track.enabled = enabled;
    }
  }

  @override
  void setCameraEnabled(bool enabled) {
    for (final track in _stream?.getVideoTracks() ?? <rtc.MediaStreamTrack>[]) {
      track.enabled = enabled;
    }
  }

  @override
  Future<void> switchCamera() async {
    final tracks = _stream?.getVideoTracks();
    if (tracks == null || tracks.isEmpty) return;
    if (!await rtc.Helper.switchCamera(tracks.first)) {
      throw StateError('Camera switching is unavailable.');
    }
  }

  Future<void> _disposePeer(rtc.RTCPeerConnection peer) async {
    try {
      await peer.close();
    } finally {
      await peer.dispose();
    }
  }

  @override
  Future<void> closePeer() async {
    _peerVersion++;
    final peer = _peer;
    _peer = null;
    _remoteVideo = false;
    if (_remoteInitialized) _remote.srcObject = null;
    if (peer != null) await _disposePeer(peer);
  }

  static Future<void> _stopStream(rtc.MediaStream stream) async {
    for (final track in stream.getTracks()) {
      try {
        track.enabled = false;
        await track.stop();
      } catch (_) {
        // Continue releasing the other tracks, even if one is already gone.
      }
    }
    await stream.dispose();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    // Synchronously prevent outbound media before waiting on native cleanup.
    setMicEnabled(false);
    setCameraEnabled(false);
    try {
      await closePeer();
    } catch (_) {
      // Continue to release all capture resources.
    }
    try {
      await _preparing;
    } catch (_) {
      // A permission denial still requires renderer cleanup.
    }
    final stream = _stream;
    _stream = null;
    if (_localInitialized) _local.srcObject = null;
    if (stream != null) {
      try {
        await _stopStream(stream);
      } catch (_) {
        // Remaining renderer cleanup is independent.
      }
    }
    if (_localInitialized) {
      try {
        await _local.dispose();
      } catch (_) {
        // The local texture may already have been destroyed by the OS.
      }
    }
    if (_remoteInitialized) {
      try {
        await _remote.dispose();
      } catch (_) {
        // The remote texture may already have been destroyed by the OS.
      }
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        await rtc.Helper.clearAndroidCommunicationDevice();
      } catch (_) {
        // Best-effort restoration of the default audio route.
      }
    }
  }
}
