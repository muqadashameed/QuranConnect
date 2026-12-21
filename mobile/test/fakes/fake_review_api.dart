import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/reviews/review_api.dart';

LessonReview reviewFixture({int id = 42, int rating = 5, String comment = 'Helpful lesson'}) =>
    LessonReview(id: id, requestId: 7, requestTitle: 'Learn Tajweed',
      reviewerName: 'Test Learner', rating: rating, comment: comment,
      createdAt: DateTime.utc(2026, 12, 21));

class FakeReviewApi implements ReviewApi {
  FakeReviewApi({this.scholar = false, this.completed = true, this.saved});
  bool scholar, completed;
  LessonReview? saved;
  bool loseResponse = false, failRefreshAfterWrite = false;
  AuthException? getError;
  int getCalls = 0, writeCalls = 0;
  int? lastRequestId, lastRating;
  String? lastComment, lastToken;
  final requestedPages = <int>[];
  final pages = <int, ReceivedReviewPage>{};

  ScholarRatingSummary get summary => ScholarRatingSummary(
    averageRating: saved == null ? null : saved!.rating.toStringAsFixed(2),
    reviewCount: saved == null ? 0 : 1,
  );

  LessonReviewStatus _status() {
    final allowed = completed && !scholar && saved == null;
    return LessonReviewStatus(
      requestId: 7, requestTitle: 'Learn Tajweed', scholarName: 'Test Scholar',
      canReview: allowed,
      blockerCode: allowed ? null : saved != null ? 'already_reviewed'
        : !completed ? 'lesson_not_completed' : 'student_review_required',
      blockerMessage: allowed ? null : saved != null ? 'This project already has a review.'
        : !completed ? 'The lesson must be completed before it can be reviewed.'
        : 'Only the student can review this completed project.',
      review: saved, ratingSummary: summary, replayed: false,
    );
  }

  @override
  Future<LessonReviewStatus> getReview(String token, int requestId) async {
    getCalls++;
    lastRequestId = requestId;
    lastToken = token;
    if (getError != null) throw getError!;
    return _status();
  }

  @override
  Future<LessonReviewStatus> submitReview(String token, int requestId, int rating, String comment) async {
    writeCalls++;
    lastRequestId = requestId;
    lastToken = token;
    lastRating = rating;
    lastComment = comment;
    saved = reviewFixture(rating: rating, comment: comment);
    if (failRefreshAfterWrite) getError = const AuthException('Offline');
    if (loseResponse) throw const AuthException('Response lost');
    return _status();
  }

  @override
  Future<ReceivedReviewPage> listReceived(String token, {int page = 1}) async {
    lastToken = token;
    requestedPages.add(page);
    if (getError != null) throw getError!;
    return pages[page] ?? ReceivedReviewPage(
      reviews: [if (saved != null) saved!], ratingSummary: summary,
      count: summary.reviewCount, hasNext: false,
    );
  }
}
