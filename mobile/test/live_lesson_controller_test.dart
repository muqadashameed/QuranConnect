import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/api/json_api_client.dart';
import 'package:quranconnect/live_lessons/live_lesson_api.dart';
import 'package:quranconnect/live_lessons/live_lesson_controller.dart';
import 'package:quranconnect/live_lessons/live_media.dart';

import 'fakes/fake_live_lesson.dart';

Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
  LiveLessonController make(FakeLiveApi api, FakeLiveMedia media, {void Function()? unauthorized}) {
    final controller = LiveLessonController(api: api, token: 'token', requestId: 7,
      scholar: api.scholar, onUnauthorized: unauthorized ?? () {}, mediaFactory: () => media);
    addTearDown(controller.dispose);
    return controller;
  }

  test('upcoming lesson blocks media and join', () async {
    final api = FakeLiveApi()..phase = 'upcoming';
    final media = FakeLiveMedia();
    final call = make(api, media);
    await call.refresh();
    await call.join(video: true);
    expect(call.canJoin, isFalse);
    expect(api.joins, 0);
    expect(media.prepared, isFalse);
  });

  test('permission failure creates no room and releases resources', () async {
    final api = FakeLiveApi();
    final media = FakeLiveMedia()..deny = true;
    final call = make(api, media);
    await call.refresh();
    await call.join(video: true);
    expect(api.joins, 0);
    expect(media.disposed, isTrue);
    expect(call.phase, CallPhase.lobby);
    expect(call.message, contains('permissions'));
  });

  test('scholar waits for peer, sends one offer and applies answer once', () async {
    final api = FakeLiveApi(scholar: true);
    final media = FakeLiveMedia();
    final call = make(api, media);
    await call.refresh();
    await call.join(video: true);
    expect(call.phase, CallPhase.waiting);
    expect(media.offers, 0);
    api.peer = true;
    api.generation++;
    await call.pollNow();
    await flush();
    expect(media.offers, 1);
    expect(api.signals.single.type, 'offer');
    api.remote = const LiveSignal('answer', answer);
    await call.pollNow();
    await flush();
    expect(media.accepted, 1);
    await call.pollNow();
    await flush();
    expect(media.offers, 1);
    expect(media.accepted, 1);
    media.state!(LivePeerState.connected);
    expect(call.phase, CallPhase.connected);
    call.toggleMic();
    call.toggleCamera();
    expect(media.mic, isFalse);
    expect(media.camera, isFalse);
    await call.leave();
    expect(media.disposed, isTrue);
    expect(api.actions.last, 'leave');
    expect(api.ids.toSet(), hasLength(1));
  });

  test('student answers only a scholar offer and supports audio-only mode', () async {
    final api = FakeLiveApi()
      ..peer = true
      ..remote = const LiveSignal('offer', offer);
    final media = FakeLiveMedia();
    final call = make(api, media);
    await call.refresh();
    await call.join(video: false);
    await flush();
    expect(media.video, isFalse);
    expect(media.answers, 1);
    expect(api.signals.single.type, 'answer');
    expect(media.offers, 0);
    await call.leave();
  });

  test('generation changes rebuild the peer and ignore previous answer', () async {
    final api = FakeLiveApi(scholar: true)..peer = true;
    final media = FakeLiveMedia();
    final call = make(api, media);
    await call.refresh();
    await call.join(video: true);
    await flush();
    final initial = media.peers;
    api.generation++;
    api.peer = false;
    await call.pollNow();
    await flush();
    expect(call.phase, CallPhase.waiting);
    api.generation++;
    api.peer = true;
    await call.pollNow();
    await flush();
    expect(media.peers, initial + 1);
    expect(media.offers, 2);
    await call.leave();
  });

  test('failed peer can reset negotiation while the room stays joined', () async {
    final api = FakeLiveApi(scholar: true)..peer = true;
    final media = FakeLiveMedia();
    final call = make(api, media);
    await call.refresh();
    await call.join(video: true);
    await flush();
    media.state!(LivePeerState.failed);
    expect(call.phase, CallPhase.connectionFailed);
    await call.retryConnection();
    await flush();
    expect(api.actions, contains('reset'));
    expect(api.joins, 1);
    expect(media.offers, 2);
    expect(media.disposed, isFalse);
    await call.leave();
  });

  test('authorization failure stops media and invokes sign-out', () async {
    final api = FakeLiveApi();
    final media = FakeLiveMedia();
    var unauthorized = 0;
    final call = make(api, media, unauthorized: () { unauthorized++; });
    await call.refresh();
    await call.join(video: true);
    api.heartbeatError = const AuthException('Expired', statusCode: 401);
    await call.pollNow();
    expect(media.disposed, isTrue);
    expect(unauthorized, 1);
    expect(call.active, isFalse);
  });

  test('network failure stops media and leaves room', () async {
    final api = FakeLiveApi();
    final media = FakeLiveMedia();
    final call = make(api, media);
    await call.refresh();
    await call.join(video: true);
    api.heartbeatError = const AuthException('Network unavailable');
    await call.pollNow();
    expect(media.disposed, isTrue);
    expect(call.phase, CallPhase.lobby);
    expect(call.message, 'Network unavailable');
    expect(api.actions.last, 'leave');
  });
}
