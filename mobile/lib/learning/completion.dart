import '../wallet/wallet_api.dart';

/// Server-confirmed escrow and completion status. Never calculates a payment
/// from a proposal's displayed rate or the client's wallet balance.
class LessonCompletion {
  const LessonCompletion({
    required this.requestId,
    required this.requestTitle,
    required this.requestStatus,
    required this.scholarName,
    required this.escrowId,
    required this.lockedAmount,
    required this.escrowState,
    required this.canComplete,
    required this.blockerCode,
    required this.blockerMessage,
    required this.completedAt,
    required this.wallet,
    required this.replayed,
  });

  factory LessonCompletion.fromJson(Map<String, dynamic> json) {
    final escrow = json['escrow'] as Map<String, dynamic>;
    final id = json['request_id'] as int;
    final escrowId = escrow['id'] as int;
    final amount = escrow['locked_amount'] as String;
    final state = escrow['state'] as String;
    final status = json['request_status'] as String;
    final allowed = json['can_complete'] as bool;
    final blocker = json['blocker_code'] as String?;
    final message = json['blocker_message'] as String?;
    final completed = json['completed_at'] as String?;
    final replayed = json['replayed'] as bool;
    if (id < 1 || escrowId < 1 || escrow['currency'] != 'USD' ||
        !RegExp(r'^(0|[1-9][0-9]{0,7})\.[0-9]{2}$').hasMatch(amount) ||
        amount == '0.00' ||
        !const {'held', 'frozen', 'refunded', 'released'}.contains(state) ||
        !const {'Awarded', 'Closed'}.contains(status) ||
        (allowed && (state != 'held' || status != 'Awarded' || completed != null ||
            blocker != null || message != null)) ||
        (!allowed && (blocker == null || message == null)) ||
        (completed != null && (status != 'Closed' || state != 'released' || allowed)) ||
        (replayed && completed == null)) {
      throw const FormatException('Invalid lesson completion');
    }
    return LessonCompletion(
      requestId: id,
      requestTitle: json['request_title'] as String,
      requestStatus: status,
      scholarName: json['scholar_name'] as String,
      escrowId: escrowId,
      lockedAmount: amount,
      escrowState: state,
      canComplete: allowed,
      blockerCode: blocker,
      blockerMessage: message,
      completedAt: completed == null ? null : DateTime.parse(completed),
      wallet: WalletSummary.fromJson(json['wallet'] as Map<String, dynamic>),
      replayed: replayed,
    );
  }

  final int requestId, escrowId;
  final String requestTitle, requestStatus, scholarName, lockedAmount, escrowState;
  final bool canComplete, replayed;
  final String? blockerCode, blockerMessage;
  final DateTime? completedAt;
  final WalletSummary wallet;

  bool get isCompleted => completedAt != null && requestStatus == 'Closed' && escrowState == 'released';
}

abstract interface class LessonCompletionApi {
  Future<LessonCompletion> getCompletion(String token, int requestId);
  Future<LessonCompletion> completeLesson(String token, int requestId);
}
