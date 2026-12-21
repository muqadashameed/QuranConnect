import '../api/json_api_client.dart';

class TutorReference {
  const TutorReference({
    required this.id,
    required this.source,
    required this.label,
    required this.excerpt,
    required this.arabic,
    this.grade,
  });

  factory TutorReference.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final source = json['source'] as String;
    final label = json['label'] as String;
    final excerpt = json['excerpt'] as String;
    final arabic = json['arabic'] as String;
    String? grade;
    if (source == 'Quran') {
      final surah = json['surah_number'] as int;
      final ayah = json['ayah_number'] as int;
      if (surah < 1 || surah > 114 || ayah < 1 || ayah > 286 ||
          id != 'quran:$surah:$ayah' || label != 'Quran $surah:$ayah') {
        throw const FormatException('Invalid Quran reference');
      }
    } else if (source == 'Hadith') {
      final collection = json['collection'] as String;
      final number = json['hadith_number'] as String;
      grade = json['grade'] as String;
      if (!collection.toLowerCase().contains('bukhari') ||
          !RegExp(r'^[1-9][0-9]*$').hasMatch(number) ||
          id != 'hadith:sahih-bukhari_$number' ||
          label != '$collection, Hadith $number' ||
          !const {'sahih', 'sahih (authentic)', 'authentic'}.contains(grade.toLowerCase())) {
        throw const FormatException('Invalid Hadith reference');
      }
    } else {
      throw const FormatException('Unsupported source');
    }
    if (excerpt.trim().isEmpty) {
      throw const FormatException('Missing source excerpt');
    }
    return TutorReference(id: id, source: source, label: label,
      excerpt: excerpt, arabic: arabic, grade: grade);
  }

  final String id, source, label, excerpt, arabic;
  final String? grade;
}

class TutorAnswer {
  const TutorAnswer({
    required this.answered,
    required this.answer,
    required this.references,
    required this.disclaimer,
  });

  factory TutorAnswer.fromJson(Map<String, dynamic> json) {
    final status = json['status'] as String;
    final answer = json['answer'] as String;
    final disclaimer = json['disclaimer'] as String;
    final references = (json['references'] as List<dynamic>)
        .map((item) => TutorReference.fromJson(item as Map<String, dynamic>))
        .toList();
    if (!const {'answered', 'no_sources'}.contains(status) ||
        answer.trim().isEmpty || disclaimer.trim().isEmpty ||
        references.length > 6 ||
        references.map((item) => item.id).toSet().length != references.length ||
        (status == 'answered' && references.isEmpty) ||
        (status == 'no_sources' && references.isNotEmpty)) {
      throw const FormatException('Invalid tutor answer');
    }
    return TutorAnswer(answered: status == 'answered', answer: answer,
      references: List.unmodifiable(references), disclaimer: disclaimer);
  }

  final bool answered;
  final String answer, disclaimer;
  final List<TutorReference> references;
}

abstract interface class AiTutorApi {
  Future<TutorAnswer> ask(String token, String question);
}

class DjangoAiTutorApi implements AiTutorApi {
  const DjangoAiTutorApi({this.baseUrl, this.transport = _tutorTransport});

  final String? baseUrl;
  final AuthTransport transport;

  // Retrieval and generation can take longer than normal CRUD requests.
  // Keep the rest of the application's original time limits unchanged.
  static Future<AuthResponse> _tutorTransport(
    String method, Uri uri, Map<String, String> headers, String? body,
  ) => JsonApiClient.ioTransport(method, uri, headers, body,
    timeout: const Duration(seconds: 60));

  @override
  Future<TutorAnswer> ask(String token, String question) async {
    final trimmed = question.trim();
    if (trimmed.length < 3 || trimmed.length > 500) {
      throw const AuthException('Enter a question between 3 and 500 characters.');
    }
    final json = await JsonApiClient(
      baseUrl: baseUrl, transport: transport,
      requestTimeout: const Duration(seconds: 65),
    ).request('POST', '../ai-tutor/ask/', expectedStatus: 200,
      token: token, data: {'question': trimmed});
    try {
      return TutorAnswer.fromJson(json);
    } on FormatException {
      throw const AuthException('The server returned an invalid tutor response.');
    } on TypeError {
      throw const AuthException('The server returned an invalid tutor response.');
    }
  }
}
