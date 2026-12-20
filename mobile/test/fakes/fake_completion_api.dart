import 'dart:async';

import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/learning/completion.dart';
import 'package:quranconnect/wallet/wallet_api.dart';

LessonCompletion completionFixture({
  int requestId = 7,
  bool scholar = false,
  bool completed = false,
  bool replayed = false,
  String state = 'held',
}) {
  final allowed = !scholar && !completed && state == 'held';
  return LessonCompletion(
    requestId: requestId,
    requestTitle: 'Learn Tajweed',
    requestStatus: completed ? 'Closed' : 'Awarded',
    scholarName: 'Test Scholar',
    escrowId: 51,
    lockedAmount: '12.50',
    escrowState: completed ? 'released' : state,
    canComplete: allowed,
    blockerCode: allowed ? null : completed ? 'already_completed'
        : state == 'held' ? 'student_confirmation_required' : 'escrow_$state',
    blockerMessage: allowed ? null : completed ? 'This lesson is already completed.'
        : state == 'held' ? 'The student must confirm lesson completion.' : 'This escrow is $state.',
    completedAt: completed ? DateTime.utc(2026, 12, 20) : null,
    wallet: WalletSummary(
      availableBalance: scholar ? (completed ? '12.50' : '0.00') : '87.50',
      heldBalance: completed || state == 'released' || state == 'refunded' ? '0.00' : '12.50',
      canAddTestFunds: !scholar,
    ),
    replayed: replayed,
  );
}

class FakeCompletionApi implements LessonCompletionApi {
  FakeCompletionApi({this.scholar = false, this.completed = false});
  bool scholar, completed;
  String state = 'held';
  int getCalls = 0, writeCalls = 0;
  String? lastToken;
  int? lastRequestId;
  bool loseResponse = false;
  bool failRefreshAfterWrite = false;
  AuthException? getError, writeError;
  Completer<void>? writeGate;

  @override
  Future<LessonCompletion> getCompletion(String token, int requestId) async {
    getCalls++;
    lastToken = token;
    lastRequestId = requestId;
    final error = getError;
    if (error != null) throw error;
    return completionFixture(requestId: requestId, scholar: scholar, completed: completed, state: state);
  }

  @override
  Future<LessonCompletion> completeLesson(String token, int requestId) async {
    writeCalls++;
    lastToken = token;
    lastRequestId = requestId;
    final gate = writeGate;
    if (gate != null) await gate.future;
    if (failRefreshAfterWrite) getError = const AuthException('Network unavailable');
    final error = writeError;
    if (error != null) throw error;
    final wasCompleted = completed;
    completed = true;
    if (loseResponse) throw const AuthException('Connection lost after release');
    return completionFixture(requestId: requestId, scholar: scholar,
      completed: true, replayed: wasCompleted);
  }
}
