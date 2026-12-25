import 'package:flutter/widgets.dart';
import 'package:quranconnect/api/json_api_client.dart';
import 'package:quranconnect/live_lessons/live_lesson_api.dart';
import 'package:quranconnect/live_lessons/live_media.dart';

const offer = 'v=0\r\ns=offer\r\n', answer = 'v=0\r\ns=answer\r\n';

class FakeLiveApi implements LiveLessonApi {
  FakeLiveApi({this.scholar = false});
  final bool scholar;
  String phase = 'open';
  bool peer = false;
  int generation = 3, joins = 0, statuses = 0;
  AuthException? heartbeatError;
  LiveSignal? remote;
  final actions = <String>[];
  final signals = <LiveSignal>[];
  final ids = <String>[];

  LiveLessonStatus current({bool joined = false}) {
    final now = DateTime.now().toUtc();
    return LiveLessonStatus(requestId: 7, phase: phase, serverTime: now,
      startsAt: now.subtract(const Duration(minutes: 1)),
      endsAt: now.add(const Duration(minutes: 20)), pollSeconds: 3, leaseSeconds: 20,
      participants: {
        for (final role in ['student', 'tutor'])
          role: LivePresence(present: role == (scholar ? 'tutor' : 'student') ? joined : peer,
            seconds: joined ? 5 : 0, firstJoinedAt: now, lastSeenAt: now),
      });
  }

  LiveRoom room({bool joined = true}) => LiveRoom(status: current(joined: joined),
    roomId: '00000000-0000-4000-8000-000000000001', role: scholar ? 'tutor' : 'student',
    generation: generation, peerPresent: peer, remoteSignal: remote);

  @override
  Future<LiveLessonStatus> status(String token, int requestId) async {
    statuses++;
    return current();
  }

  @override
  Future<LiveRoom> join(String token, int requestId, String clientId) async {
    joins++;
    ids.add(clientId);
    return room();
  }

  @override
  Future<LiveRoom> action(String token, int requestId, String clientId, LiveRoom room,
      String action, {LiveSignal? signal}) async {
    actions.add(action);
    ids.add(clientId);
    if (action == 'heartbeat' && heartbeatError != null) throw heartbeatError!;
    if (signal != null) signals.add(signal);
    if (action == 'reset') { generation++; remote = null; }
    return this.room(joined: action != 'leave');
  }
}

class FakeLiveMedia implements LiveMedia {
  bool prepared = false, disposed = false, video = false, mic = true, camera = true;
  bool deny = false;
  int peers = 0, closed = 0, offers = 0, answers = 0, accepted = 0, flips = 0;
  ValueChanged<LivePeerState>? state;
  @override
  bool get hasCamera => video;
  @override
  bool get hasRemoteVideo => false;
  @override
  Widget localView() => const SizedBox.shrink();
  @override
  Widget remoteView() => const SizedBox.shrink();
  @override
  Future<void> prepare({required bool video}) async {
    if (deny) throw StateError('denied');
    prepared = true;
    this.video = video;
  }
  @override
  Future<void> openPeer({required bool offerer, required ValueChanged<LivePeerState> onState,
      required VoidCallback onVideo}) async {
    peers++;
    state = onState;
  }
  @override
  Future<String> createOffer() async { offers++; return offer; }
  @override
  Future<String> createAnswer(String offer) async { answers++; return answer; }
  @override
  Future<void> acceptAnswer(String answer) async { accepted++; }
  @override
  Future<void> closePeer() async { closed++; }
  @override
  void setMicEnabled(bool enabled) { mic = enabled; }
  @override
  void setCameraEnabled(bool enabled) { camera = enabled; }
  @override
  Future<void> switchCamera() async { flips++; }
  @override
  Future<void> dispose() async { disposed = true; mic = false; camera = false; }
}
