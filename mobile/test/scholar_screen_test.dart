import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/scholars/scholar_api.dart';
import 'package:quranconnect/screens/scholars.dart';

import 'fakes/fake_scholar_api.dart';

Future<void> openDirectory(WidgetTester tester, FakeScholarApi api, {
  int? requestId, VoidCallback? onUnauthorized,
}) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: ScholarDirectoryScreen(
    api: api, token: 'session', requestId: requestId,
    onUnauthorized: onUnauthorized ?? () => fail('Unexpected sign-out'),
  )));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Directory shows verified scholar and actual rating, profile fetch is fresh', (tester) async {
    final api = FakeScholarApi();
    await openDirectory(tester, api);
    expect(find.text('Find scholars'), findsOneWidget);
    expect(find.text('Test Scholar'), findsOneWidget);
    expect(find.text('4.67 / 5 · 3 reviews'), findsOneWidget);
    expect(find.text('Verified scholar'), findsOneWidget);
    await tap(tester, 'scholar-open-12');
    expect(api.lastScholarId, 12);
    expect(api.lastToken, 'session');
    expect(find.text('Scholar profile'), findsOneWidget);
    expect(find.text('Test Institute'), findsOneWidget);
    expect(find.text('3 years'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(api.pageCalls, [1, 1]);
  });

  testWidgets('No-review profile does not invent a five-star default', (tester) async {
    final api = FakeScholarApi()..scholars = [scholarFixture(rated: false)];
    await openDirectory(tester, api);
    expect(find.text('No reviews yet'), findsOneWidget);
    expect(find.textContaining('5.00'), findsNothing);
    await tap(tester, 'scholar-open-12');
    expect(find.text('No reviews yet'), findsOneWidget);
  });

  testWidgets('Search submits trimmed text and replaces stale results', (tester) async {
    final api = FakeScholarApi();
    await openDirectory(tester, api);
    api.scholars = [];
    await tester.enterText(find.byKey(const Key('scholar-search')), ' Unknown ');
    await tap(tester, 'scholar-search-submit');
    expect(api.lastSearch, 'Unknown');
    expect(find.text('No scholars found'), findsOneWidget);
    expect(find.text('Test Scholar'), findsNothing);
    api.scholars = [scholarFixture()];
    await tap(tester, 'scholar-clear');
    expect(api.lastSearch, '');
    expect(find.text('Test Scholar'), findsOneWidget);
  });

  testWidgets('Filters apply all entered fields and can be cleared', (tester) async {
    final api = FakeScholarApi();
    await openDirectory(tester, api);
    await tap(tester, 'scholar-filters');
    await tester.enterText(find.byKey(const Key('scholar-filter-subject')), 'Tajweed');
    await tester.enterText(find.byKey(const Key('scholar-filter-qualification')), 'certificate');
    await tap(tester, 'scholar-filter-gender');
    await tester.tap(find.text('Female').last);
    await tester.pumpAndSettle();
    await tap(tester, 'scholar-filter-rating');
    await tester.tap(find.text('4.5 stars and above').last);
    await tester.pumpAndSettle();
    await tap(tester, 'scholar-filter-apply');
    expect(api.lastFilters?.subject, 'Tajweed');
    expect(api.lastFilters?.qualification, 'certificate');
    expect(api.lastFilters?.gender, 'female');
    expect(api.lastFilters?.minRating, '4.50');
    expect(find.text('Filters (4)'), findsOneWidget);
    await tap(tester, 'scholar-clear');
    expect(api.lastFilters?.activeCount, 0);
  });

  testWidgets('Cancel filter dialog does not change active query', (tester) async {
    final api = FakeScholarApi();
    await openDirectory(tester, api);
    await tap(tester, 'scholar-filters');
    await tester.enterText(find.byKey(const Key('scholar-filter-subject')), 'Arabic');
    await tap(tester, 'scholar-filter-cancel');
    expect(api.pageCalls, [1]);
    expect(api.lastFilters?.activeCount, 0);
  });

  testWidgets('Recommendations retain request scope when additional filters are cleared', (tester) async {
    final api = FakeScholarApi();
    await openDirectory(tester, api, requestId: 7);
    expect(find.text('Recommended scholars'), findsOneWidget);
    expect(find.text('Learn Tajweed'), findsOneWidget);
    expect(find.text('Subject: Tajweed · Preference: Female'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('scholar-search')), 'Test');
    await tap(tester, 'scholar-search-submit');
    expect(api.lastRequestId, 7);
    await tap(tester, 'scholar-clear');
    expect(api.lastRequestId, 7);
    expect(find.byKey(const Key('scholar-match-summary')), findsOneWidget);
  });

  testWidgets('Recommendation empty state retains criteria and shows no fabricated matches', (tester) async {
    final api = FakeScholarApi()..scholars = [];
    await openDirectory(tester, api, requestId: 7);
    expect(find.text('No matching scholars'), findsOneWidget);
    expect(find.byKey(const Key('scholar-match-summary')), findsOneWidget);
    expect(find.byKey(const Key('scholar-card-12')), findsNothing);
  });

  testWidgets('Pagination deduplicates results', (tester) async {
    final api = FakeScholarApi();
    api.pages[1] = ScholarDirectoryPage(scholars: [scholarFixture()], count: 2,
      hasNext: true, matchedRequest: null);
    api.pages[2] = ScholarDirectoryPage(scholars: [
      scholarFixture(), scholarFixture(id: 13, name: 'Another Scholar'),
    ], count: 2, hasNext: false, matchedRequest: null);
    await openDirectory(tester, api);
    await tap(tester, 'scholar-next-page');
    expect(api.pageCalls, [1, 2]);
    expect(find.byKey(const Key('scholar-card-12')), findsOneWidget);
    expect(find.byKey(const Key('scholar-card-13')), findsOneWidget);
    expect(find.text('2 scholars'), findsOneWidget);
  });

  testWidgets('Directory load failure can be retried without a stale list', (tester) async {
    final api = FakeScholarApi()..listError = const AuthException('Offline');
    await openDirectory(tester, api);
    expect(find.byKey(const Key('scholar-directory-error')), findsOneWidget);
    expect(find.text('Test Scholar'), findsNothing);
    api.listError = null;
    await tap(tester, 'scholar-retry');
    expect(api.pageCalls, [1, 1]);
    expect(find.text('Test Scholar'), findsOneWidget);
  });

  testWidgets('Revoked scholar profile shows unavailable, not cached personal details', (tester) async {
    final api = FakeScholarApi()..detailError = const AuthException('Missing', statusCode: 404);
    await openDirectory(tester, api);
    await tap(tester, 'scholar-open-12');
    expect(find.text('This scholar is no longer available.'), findsOneWidget);
    expect(find.byKey(const Key('scholar-profile-name')), findsNothing);
    expect(find.text('Test Institute'), findsNothing);
  });

  testWidgets('Expired session triggers existing sign-out callback', (tester) async {
    final api = FakeScholarApi()..listError = const AuthException('Expired', statusCode: 401);
    var expired = 0;
    await openDirectory(tester, api, onUnauthorized: () => expired++);
    expect(expired, 1);
  });
}
