import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/reviews/review_api.dart';
import 'package:quranconnect/scholars/scholar_api.dart';

ScholarProfile scholarFixture({int id = 12, String name = 'Test Scholar', bool rated = true}) =>
    ScholarProfile(
      id: id, displayName: name, subjects: 'Tajweed, Hifz',
      qualification: 'Hifz certificate', institute: 'Test Institute',
      teachingExperience: 3, gender: 'female', verified: true,
      ratingSummary: ScholarRatingSummary(averageRating: rated ? '4.67' : null,
        reviewCount: rated ? 3 : 0),
    );

class FakeScholarApi implements ScholarApi {
  List<ScholarProfile> scholars = [scholarFixture()];
  final pages = <int, ScholarDirectoryPage>{};
  final pageCalls = <int>[];
  String? lastToken, lastSearch;
  ScholarFilters? lastFilters;
  int? lastRequestId, lastScholarId;
  AuthException? listError, detailError;

  @override
  Future<ScholarDirectoryPage> listScholars(String token, {
    String search = '', ScholarFilters filters = const ScholarFilters(),
    int? requestId, int page = 1,
  }) async {
    lastToken = token;
    lastSearch = search;
    lastFilters = filters;
    lastRequestId = requestId;
    pageCalls.add(page);
    if (listError != null) throw listError!;
    return pages[page] ?? ScholarDirectoryPage(scholars: scholars, count: scholars.length,
      hasNext: false, matchedRequest: requestId == null ? null : MatchedLearningRequest(
        id: requestId, title: 'Learn Tajweed', course: 'Tajweed', preferredGender: 'Female',
      ));
  }

  @override
  Future<ScholarProfile> getScholar(String token, int scholarId) async {
    lastToken = token;
    lastScholarId = scholarId;
    if (detailError != null) throw detailError!;
    return scholars.firstWhere((scholar) => scholar.id == scholarId);
  }
}
