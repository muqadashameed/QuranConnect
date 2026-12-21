import '../api/json_api_client.dart';

class ScholarRatingSummary {
  const ScholarRatingSummary({required this.averageRating, required this.reviewCount});

  factory ScholarRatingSummary.fromJson(Map<String, dynamic> json) {
    final average = json['average_rating'] as String?;
    final count = json['review_count'] as int;
    if (count < 0 || (count == 0) != (average == null) ||
        (average != null && (!RegExp(r'^[1-5]\.[0-9]{2}$').hasMatch(average) ||
            double.parse(average) > 5))) {
      throw const FormatException('Invalid rating summary');
    }
    return ScholarRatingSummary(averageRating: average, reviewCount: count);
  }

  final String? averageRating;
  final int reviewCount;
}

class LessonReview {
  const LessonReview({
    required this.id, required this.requestId, required this.requestTitle,
    required this.reviewerName, required this.rating, required this.comment,
    required this.createdAt,
  });

  factory LessonReview.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as int;
    final requestId = json['request_id'] as int;
    final rating = json['rating'] as int;
    final comment = json['comment'] as String;
    if (id < 1 || requestId < 1 || rating < 1 || rating > 5 ||
        comment.runes.length > 1000) {
      throw const FormatException('Invalid lesson review');
    }
    return LessonReview(
      id: id, requestId: requestId, requestTitle: json['request_title'] as String,
      reviewerName: json['reviewer_name'] as String, rating: rating, comment: comment,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  final int id, requestId, rating;
  final String requestTitle, reviewerName, comment;
  final DateTime createdAt;
}

class LessonReviewStatus {
  const LessonReviewStatus({
    required this.requestId, required this.requestTitle, required this.scholarName,
    required this.canReview, required this.blockerCode, required this.blockerMessage,
    required this.review, required this.ratingSummary, required this.replayed,
  });

  factory LessonReviewStatus.fromJson(Map<String, dynamic> json) {
    final requestId = json['request_id'] as int;
    final canReview = json['can_review'] as bool;
    final blockerCode = json['blocker_code'] as String?;
    final blockerMessage = json['blocker_message'] as String?;
    final review = json['review'] == null ? null
        : LessonReview.fromJson(json['review'] as Map<String, dynamic>);
    final replayed = json['replayed'] as bool;
    if (requestId < 1 ||
        (canReview && (review != null || blockerCode != null || blockerMessage != null)) ||
        (!canReview && (blockerCode == null || blockerMessage == null)) ||
        (review != null && (review.requestId != requestId || blockerCode != 'already_reviewed')) ||
        (replayed && review == null)) {
      throw const FormatException('Invalid review status');
    }
    return LessonReviewStatus(
      requestId: requestId, requestTitle: json['request_title'] as String,
      scholarName: json['scholar_name'] as String, canReview: canReview,
      blockerCode: blockerCode, blockerMessage: blockerMessage, review: review,
      ratingSummary: ScholarRatingSummary.fromJson(json['rating_summary'] as Map<String, dynamic>),
      replayed: replayed,
    );
  }

  final int requestId;
  final String requestTitle, scholarName;
  final bool canReview, replayed;
  final String? blockerCode, blockerMessage;
  final LessonReview? review;
  final ScholarRatingSummary ratingSummary;
}

class ReceivedReviewPage {
  const ReceivedReviewPage({required this.reviews, required this.ratingSummary,
    required this.count, required this.hasNext});

  factory ReceivedReviewPage.fromJson(Map<String, dynamic> json) {
    final count = json['count'] as int;
    final next = json['next'] as String?;
    final reviews = (json['results'] as List<dynamic>)
        .map((item) => LessonReview.fromJson(item as Map<String, dynamic>)).toList();
    if (count < 0 || reviews.length > count) {
      throw const FormatException('Invalid reviews page');
    }
    return ReceivedReviewPage(reviews: reviews,
      ratingSummary: ScholarRatingSummary.fromJson(json['rating_summary'] as Map<String, dynamic>),
      count: count, hasNext: next != null);
  }

  final List<LessonReview> reviews;
  final ScholarRatingSummary ratingSummary;
  final int count;
  final bool hasNext;
}

abstract interface class ReviewApi {
  Future<LessonReviewStatus> getReview(String token, int requestId);
  Future<LessonReviewStatus> submitReview(String token, int requestId, int rating, String comment);
  Future<ReceivedReviewPage> listReceived(String token, {int page = 1});
}

class DjangoReviewApi implements ReviewApi {
  const DjangoReviewApi({this.baseUrl, this.transport = JsonApiClient.ioTransport});

  final String? baseUrl;
  final AuthTransport transport;
  JsonApiClient get _client => JsonApiClient(baseUrl: baseUrl, transport: transport);

  LessonReviewStatus _status(Map<String, dynamic> json, int requestId, {int? submittedRating}) {
    try {
      final result = LessonReviewStatus.fromJson(json);
      if (result.requestId != requestId ||
          (submittedRating != null && result.review?.rating != submittedRating)) {
        throw const FormatException('Invalid review receipt');
      }
      return result;
    } on FormatException {
      throw const AuthException('The server returned an invalid review response.');
    } on TypeError {
      throw const AuthException('The server returned an invalid review response.');
    }
  }

  @override
  Future<LessonReviewStatus> getReview(String token, int requestId) async =>
      _status(await _client.request('GET', '../learning/requests/$requestId/review/',
        expectedStatus: 200, token: token), requestId);

  @override
  Future<LessonReviewStatus> submitReview(String token, int requestId, int rating, String comment) async {
    final normalized = comment.trim();
    if (rating < 1 || rating > 5 || normalized.runes.length > 1000) {
      throw const AuthException('Choose a rating from 1 to 5 and keep the review to 1,000 characters or fewer.');
    }
    final json = await _client.request('POST', '../learning/requests/$requestId/review/',
      expectedStatus: 201, additionalExpectedStatuses: const {200}, token: token,
      data: {'rating': rating, 'comment': normalized});
    final result = _status(json, requestId, submittedRating: rating);
    if (result.review?.comment != normalized) {
      throw const AuthException('The server returned an invalid review receipt.');
    }
    return result;
  }

  @override
  Future<ReceivedReviewPage> listReceived(String token, {int page = 1}) async {
    final json = await _client.request('GET', '../reviews/received/?page=$page',
      expectedStatus: 200, token: token);
    try {
      return ReceivedReviewPage.fromJson(json);
    } on FormatException {
      throw const AuthException('The server returned an invalid reviews page.');
    } on TypeError {
      throw const AuthException('The server returned an invalid reviews page.');
    }
  }
}
