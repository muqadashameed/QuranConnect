import '../api/json_api_client.dart';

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

abstract interface class LearningApi {
  Future<LearningRequestPage> listRequests(String token, {int page = 1});
  Future<LearningRequest> getRequest(String token, int id);
  Future<LearningRequest> createRequest(String token, LearningRequestDraft draft);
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
}
