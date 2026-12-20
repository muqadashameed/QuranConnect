import '../api/json_api_client.dart';
import '../wallet/wallet_api.dart';
import 'completion.dart';

export 'completion.dart';

const learningCourses = {
  'Hifz': 'Hifz (Memorization)',
  'Nazra': 'Nazra (Reading)',
  'Tajweed': 'Tajweed',
  'Qirat': 'Qirat',
  'Tafsir': 'Tafsir',
  'Arabic': 'Quranic Arabic',
  'Islamic Studies': 'Islamic Studies',
  'Duas': 'Duas & Daily Supplications',
  'Basic Quran': 'Basic Quran for Beginners',
};

class LearningRequest {
  const LearningRequest({
    required this.id,
    required this.title,
    required this.course,
    required this.description,
    required this.preferredGender,
    required this.budget,
    required this.schedule,
    required this.duration,
    required this.status,
    required this.createdAt,
    required this.proposalCount,
  });

  factory LearningRequest.fromJson(Map<String, dynamic> json) => LearningRequest(
    id: json['id'] as int,
    title: json['title'] as String,
    course: json['course'] as String,
    description: json['description'] as String,
    preferredGender: json['preferred_gender'] as String,
    budget: json['budget'] as String,
    schedule: json['schedule'] as String,
    duration: json['duration'] as String,
    status: json['status'] as String,
    createdAt: DateTime.parse(json['created_at'] as String),
    proposalCount: json['proposal_count'] as int,
  );

  final int id;
  final String title;
  final String course;
  final String description;
  final String preferredGender;
  final String budget;
  final String schedule;
  final String duration;
  final String status;
  final DateTime createdAt;
  final int proposalCount;
}

class LearningRequestPage {
  const LearningRequestPage({
    required this.requests,
    required this.count,
    required this.hasNext,
  });

  final List<LearningRequest> requests;
  final int count;
  final bool hasNext;
}

class LearningRequestDraft {
  const LearningRequestDraft({
    required this.title,
    required this.course,
    required this.description,
    required this.preferredGender,
    required this.startTime,
    required this.endTime,
    required this.budgetMin,
    required this.budgetMax,
  });

  final String title;
  final String course;
  final String description;
  final String preferredGender;
  final String startTime;
  final String endTime;
  final String budgetMin;
  final String budgetMax;

  Map<String, String> toJson() => {
    'title': title,
    'course': course,
    'description': description,
    'preferred_gender': preferredGender,
    'start_time': startTime,
    'end_time': endTime,
    'budget_min': budgetMin,
    'budget_max': budgetMax,
  };
}


class Proposal {
  const Proposal({
    required this.id,
    required this.jobId,
    required this.jobTitle,
    required this.jobStatus,
    required this.scholarName,
    required this.hourlyRate,
    required this.proposalText,
    required this.availability,
    required this.status,
    required this.createdAt,
  });

  factory Proposal.fromJson(Map<String, dynamic> json) => Proposal(
    id: json['id'] as int,
    jobId: json['job_id'] as int,
    jobTitle: json['job_title'] as String,
    jobStatus: json['job_status'] as String,
    scholarName: json['scholar_name'] as String,
    hourlyRate: json['hourly_rate'] as String,
    proposalText: json['proposal_text'] as String,
    availability: json['availability'] as String,
    status: json['status'] as String,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  final int id;
  final int jobId;
  final String jobTitle;
  final String jobStatus;
  final String scholarName;
  final String hourlyRate;
  final String proposalText;
  final String availability;
  final String status;
  final DateTime createdAt;

  Proposal withStatuses({required String status, required String jobStatus}) => Proposal(
    id: id,
    jobId: jobId,
    jobTitle: jobTitle,
    jobStatus: jobStatus,
    scholarName: scholarName,
    hourlyRate: hourlyRate,
    proposalText: proposalText,
    availability: availability,
    status: status,
    createdAt: createdAt,
  );
}

/// Server-confirmed reservation. Amounts remain decimal strings.
class ProposalAwardResult {
  const ProposalAwardResult({
    required this.proposal,
    required this.escrowId,
    required this.lockedAmount,
    required this.escrowState,
    required this.conversationId,
    required this.wallet,
    required this.replayed,
  });

  factory ProposalAwardResult.fromJson(Map<String, dynamic> json) {
    final proposal = Proposal.fromJson(json['proposal'] as Map<String, dynamic>);
    final escrow = json['escrow'] as Map<String, dynamic>;
    final amount = escrow['locked_amount'] as String;
    final state = escrow['state'] as String;
    final escrowId = escrow['id'] as int;
    final conversationId = json['conversation_id'] as int;
    if (escrow['currency'] != 'USD' || escrowId < 1 || conversationId < 1 ||
        !RegExp(r'^(0|[1-9][0-9]{0,6})\.[0-9]{2}$').hasMatch(amount) ||
        amount == '0.00' || (state != 'held' && state != 'frozen') ||
        proposal.status != 'Awarded' || proposal.jobStatus != 'Awarded') {
      throw const FormatException('Invalid award result');
    }
    return ProposalAwardResult(
      proposal: proposal,
      escrowId: escrowId,
      lockedAmount: amount,
      escrowState: state,
      conversationId: conversationId,
      wallet: WalletSummary.fromJson(json['wallet'] as Map<String, dynamic>),
      replayed: json['replayed'] as bool,
    );
  }

  final Proposal proposal;
  final int escrowId;
  final String lockedAmount;
  final String escrowState;
  final int conversationId;
  final WalletSummary wallet;
  final bool replayed;
}

class ProposalPage {
  const ProposalPage({
    required this.proposals,
    required this.count,
    required this.hasNext,
  });

  final List<Proposal> proposals;
  final int count;
  final bool hasNext;
}

class ProposalDraft {
  const ProposalDraft({
    required this.hourlyRate,
    required this.proposalText,
    required this.availability,
  });

  final String hourlyRate;
  final String proposalText;
  final String availability;

  Map<String, String> toJson() => {
    'hourly_rate': hourlyRate,
    'proposal_text': proposalText,
    if (availability.trim().isNotEmpty) 'availability': availability.trim(),
  };
}

class LearningNotification {
  const LearningNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.isRead,
    required this.createdAt,
    this.requestId,
    this.conversationId,
  });

  factory LearningNotification.fromJson(Map<String, dynamic> json) =>
      LearningNotification(
        id: json['id'] as int,
        type: json['type'] as String,
        title: json['title'] as String,
        body: json['body'] as String,
        isRead: json['is_read'] as bool,
        createdAt: DateTime.parse(json['created_at'] as String),
        requestId: json['request_id'] as int?,
        conversationId: json['conversation_id'] as int?,
      );

  final int id;
  final String type;
  final String title;
  final String body;
  final bool isRead;
  final DateTime createdAt;
  final int? requestId;
  final int? conversationId;

  LearningNotification asRead() => LearningNotification(
    id: id,
    type: type,
    title: title,
    body: body,
    isRead: true,
    createdAt: createdAt,
    requestId: requestId,
    conversationId: conversationId,
  );
}

class NotificationPageData {
  const NotificationPageData({
    required this.notifications,
    required this.count,
    required this.unreadCount,
    required this.hasNext,
  });

  final List<LearningNotification> notifications;
  final int count;
  final int unreadCount;
  final bool hasNext;
}

abstract interface class LearningApi implements LessonCompletionApi {
  Future<LearningRequestPage> listRequests(String token, {int page = 1});
  Future<LearningRequest> getRequest(String token, int id);
  Future<LearningRequest> createRequest(String token, LearningRequestDraft draft);
  Future<ProposalPage> listProposals(String token, {int? requestId, int page = 1});
  Future<Proposal> createProposal(String token, int requestId, ProposalDraft draft);
  Future<ProposalAwardResult> awardProposal(String token, int requestId, int proposalId);
  Future<NotificationPageData> listNotifications(String token, {int page = 1});
  Future<void> markNotificationRead(String token, int id);
}

class DjangoLearningApi implements LearningApi {
  const DjangoLearningApi({
    this.baseUrl,
    this.transport = JsonApiClient.ioTransport,
  });

  // The configured URL is the existing auth API base. Learning endpoints
  // are siblings on the same server; no pagination URL is followed directly.
  final String? baseUrl;
  final AuthTransport transport;

  JsonApiClient get _client => JsonApiClient(baseUrl: baseUrl, transport: transport);

  LearningRequest _parse(Map<String, dynamic> json) {
    try {
      return LearningRequest.fromJson(json);
    } on FormatException {
      throw const AuthException('The server returned an invalid learning request.');
    } on TypeError {
      throw const AuthException('The server returned an invalid learning request.');
    }
  }

  @override
  Future<LearningRequestPage> listRequests(String token, {int page = 1}) async {
    final json = await _client.request(
      'GET',
      '../learning/requests/?page=$page',
      expectedStatus: 200,
      token: token,
    );
    try {
      final results = json['results'] as List<dynamic>;
      return LearningRequestPage(
        requests: results.map((item) => _parse(item as Map<String, dynamic>)).toList(),
        count: json['count'] as int,
        hasNext: json['next'] != null,
      );
    } on TypeError {
      throw const AuthException('The server returned an invalid request list.');
    }
  }

  @override
  Future<LearningRequest> getRequest(String token, int id) async =>
      _parse(await _client.request(
        'GET', '../learning/requests/$id/', expectedStatus: 200, token: token,
      ));

  @override
  Future<LearningRequest> createRequest(String token, LearningRequestDraft draft) async =>
      _parse(await _client.request(
        'POST', '../learning/requests/', expectedStatus: 201,
        token: token, data: draft.toJson(),
      ));

  Proposal _parseProposal(Map<String, dynamic> json) {
    try {
      return Proposal.fromJson(json);
    } on FormatException {
      throw const AuthException('The server returned an invalid proposal.');
    } on TypeError {
      throw const AuthException('The server returned an invalid proposal.');
    }
  }

  @override
  Future<ProposalPage> listProposals(
    String token, {
    int? requestId,
    int page = 1,
  }) async {
    final endpoint = requestId == null
        ? '../learning/proposals/'
        : '../learning/requests/$requestId/proposals/';
    final json = await _client.request(
      'GET', '$endpoint?page=$page', expectedStatus: 200, token: token,
    );
    try {
      final results = json['results'] as List<dynamic>;
      return ProposalPage(
        proposals: results.map((item) => _parseProposal(item as Map<String, dynamic>)).toList(),
        count: json['count'] as int,
        hasNext: json['next'] != null,
      );
    } on TypeError {
      throw const AuthException('The server returned an invalid proposal list.');
    }
  }

  @override
  Future<Proposal> createProposal(
    String token,
    int requestId,
    ProposalDraft draft,
  ) async => _parseProposal(await _client.request(
    'POST', '../learning/requests/$requestId/proposals/',
    expectedStatus: 201, token: token, data: draft.toJson(),
  ));

  @override
  Future<ProposalAwardResult> awardProposal(
    String token, int requestId, int proposalId,
  ) async {
    final json = await _client.request(
      'POST', '../learning/requests/$requestId/proposals/$proposalId/award/',
      expectedStatus: 200, token: token, data: const {},
    );
    try {
      final result = ProposalAwardResult.fromJson(json);
      if (result.proposal.id != proposalId || result.proposal.jobId != requestId) {
        throw const FormatException('Unexpected awarded proposal');
      }
      return result;
    } on FormatException {
      throw const AuthException('The server returned an invalid award result. Refresh and check your wallet.');
    } on TypeError {
      throw const AuthException('The server returned an invalid award result. Refresh and check your wallet.');
    }
  }

  LessonCompletion _parseCompletion(Map<String, dynamic> json, int requestId, {required bool write}) {
    try {
      final result = LessonCompletion.fromJson(json);
      if (result.requestId != requestId || (write && !result.isCompleted)) {
        throw const FormatException('Unexpected completion result');
      }
      return result;
    } on FormatException {
      throw const AuthException('The server returned an invalid completion status. Refresh and check your wallet.');
    } on TypeError {
      throw const AuthException('The server returned an invalid completion status. Refresh and check your wallet.');
    }
  }

  @override
  Future<LessonCompletion> getCompletion(String token, int requestId) async =>
      _parseCompletion(await _client.request(
        'GET', '../learning/requests/$requestId/completion/', expectedStatus: 200, token: token,
      ), requestId, write: false);

  @override
  Future<LessonCompletion> completeLesson(String token, int requestId) async =>
      _parseCompletion(await _client.request(
        'POST', '../learning/requests/$requestId/completion/', expectedStatus: 200,
        token: token, data: const {},
      ), requestId, write: true);

  @override
  Future<NotificationPageData> listNotifications(String token, {int page = 1}) async {
    final json = await _client.request(
      'GET', '../notifications/?page=$page', expectedStatus: 200, token: token,
    );
    try {
      final results = json['results'] as List<dynamic>;
      return NotificationPageData(
        notifications: results.map(
          (item) => LearningNotification.fromJson(item as Map<String, dynamic>),
        ).toList(),
        count: json['count'] as int,
        unreadCount: json['unread_count'] as int,
        hasNext: json['next'] != null,
      );
    } on FormatException {
      throw const AuthException('The server returned an invalid notification list.');
    } on TypeError {
      throw const AuthException('The server returned an invalid notification list.');
    }
  }

  @override
  Future<void> markNotificationRead(String token, int id) async {
    await _client.request(
      'POST', '../notifications/$id/read/', expectedStatus: 204, token: token,
    );
  }
}
