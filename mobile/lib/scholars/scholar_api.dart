import '../api/json_api_client.dart';
import '../reviews/review_api.dart';

class ScholarFilters {
  const ScholarFilters({
    this.subject = '', this.qualification = '', this.gender = '', this.minRating = '',
  });

  final String subject, qualification, gender, minRating;

  int get activeCount => [
    subject.trim(), qualification.trim(), gender, minRating,
  ].where((value) => value.isNotEmpty).length;

  Map<String, String> get parameters => {
    if (subject.trim().isNotEmpty) 'subject': subject.trim(),
    if (qualification.trim().isNotEmpty) 'qualification': qualification.trim(),
    if (gender.isNotEmpty) 'gender': gender,
    if (minRating.isNotEmpty) 'min_rating': minRating,
  };
}

class ScholarProfile {
  const ScholarProfile({
    required this.id, required this.displayName, required this.subjects,
    required this.qualification, required this.institute,
    required this.teachingExperience, required this.gender,
    required this.verified, required this.ratingSummary,
  });

  factory ScholarProfile.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as int;
    final name = json['display_name'] as String;
    final verified = json['verified'] as bool;
    final experience = json['teaching_experience'] as int?;
    final gender = json['gender'] as String?;
    if (id < 1 || name.trim().isEmpty || !verified ||
        (experience != null && experience < 0) ||
        (gender != null && !const {'male', 'female', 'other'}.contains(gender))) {
      throw const FormatException('Invalid scholar profile');
    }
    return ScholarProfile(
      id: id, displayName: name, subjects: json['subjects'] as String,
      qualification: json['higher_qualification'] as String,
      institute: json['institute_name'] as String,
      teachingExperience: experience, gender: gender, verified: verified,
      ratingSummary: ScholarRatingSummary.fromJson(json['rating_summary'] as Map<String, dynamic>),
    );
  }

  final int id;
  final String displayName, subjects, qualification, institute;
  final int? teachingExperience;
  final String? gender;
  final bool verified;
  final ScholarRatingSummary ratingSummary;
}

class MatchedLearningRequest {
  const MatchedLearningRequest({
    required this.id, required this.title, required this.course, required this.preferredGender,
  });

  factory MatchedLearningRequest.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as int;
    final title = json['title'] as String;
    final course = json['course'] as String;
    final gender = json['preferred_gender'] as String;
    if (id < 1 || title.trim().isEmpty || course.trim().isEmpty ||
        !const {'Male', 'Female', 'Any'}.contains(gender)) {
      throw const FormatException('Invalid matched learning request');
    }
    return MatchedLearningRequest(id: id, title: title, course: course, preferredGender: gender);
  }

  final int id;
  final String title, course, preferredGender;
}

class ScholarDirectoryPage {
  const ScholarDirectoryPage({
    required this.scholars, required this.count, required this.hasNext, required this.matchedRequest,
  });

  factory ScholarDirectoryPage.fromJson(Map<String, dynamic> json) {
    final count = json['count'] as int;
    final next = json['next'] as String?;
    final scholars = (json['results'] as List<dynamic>)
        .map((item) => ScholarProfile.fromJson(item as Map<String, dynamic>)).toList();
    if (count < 0 || scholars.length > count || !json.containsKey('matched_request')) {
      throw const FormatException('Invalid scholar directory page');
    }
    final match = json['matched_request'] as Map<String, dynamic>?;
    return ScholarDirectoryPage(
      scholars: scholars, count: count, hasNext: next != null,
      matchedRequest: match == null ? null : MatchedLearningRequest.fromJson(match),
    );
  }

  final List<ScholarProfile> scholars;
  final int count;
  final bool hasNext;
  final MatchedLearningRequest? matchedRequest;
}

abstract interface class ScholarApi {
  Future<ScholarDirectoryPage> listScholars(String token, {
    String search = '', ScholarFilters filters = const ScholarFilters(), int? requestId, int page = 1,
  });
  Future<ScholarProfile> getScholar(String token, int scholarId);
}

class DjangoScholarApi implements ScholarApi {
  const DjangoScholarApi({this.baseUrl, this.transport = JsonApiClient.ioTransport});

  final String? baseUrl;
  final AuthTransport transport;
  JsonApiClient get _client => JsonApiClient(baseUrl: baseUrl, transport: transport);

  @override
  Future<ScholarDirectoryPage> listScholars(String token, {
    String search = '', ScholarFilters filters = const ScholarFilters(), int? requestId, int page = 1,
  }) async {
    final query = Uri(queryParameters: {
      'page': '$page',
      if (search.trim().isNotEmpty) 'search': search.trim(),
      ...filters.parameters,
      if (requestId != null) 'request_id': '$requestId',
    }).query;
    // Never follow an absolute next-page URL returned by the server.
    final json = await _client.request('GET', '../scholars/?$query',
      expectedStatus: 200, token: token);
    try {
      final result = ScholarDirectoryPage.fromJson(json);
      if (result.matchedRequest?.id != requestId) {
        throw const FormatException('Unexpected recommendation scope');
      }
      return result;
    } on FormatException {
      throw const AuthException('The server returned an invalid scholar directory response.');
    } on TypeError {
      throw const AuthException('The server returned an invalid scholar directory response.');
    }
  }

  @override
  Future<ScholarProfile> getScholar(String token, int scholarId) async {
    final json = await _client.request('GET', '../scholars/$scholarId/',
      expectedStatus: 200, token: token);
    try {
      final profile = ScholarProfile.fromJson(json);
      if (profile.id != scholarId) throw const FormatException('Unexpected scholar ID');
      return profile;
    } on FormatException {
      throw const AuthException('The server returned an invalid scholar profile.');
    } on TypeError {
      throw const AuthException('The server returned an invalid scholar profile.');
    }
  }
}
