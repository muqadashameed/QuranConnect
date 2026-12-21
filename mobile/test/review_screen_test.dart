import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/reviews/review_api.dart';
import 'package:quranconnect/screens/reviews.dart';

import 'fakes/fake_review_api.dart';

Future<void> openReview(WidgetTester tester, FakeReviewApi api, {
  bool scholar = false, VoidCallback? onUnauthorized,
}) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: LessonReviewScreen(
    api: api, token: 'session', requestId: 7, scholar: scholar,
    onUnauthorized: onUnauthorized ?? () => fail('Unexpected sign-out'),
  )));
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> openReceived(WidgetTester tester, FakeReviewApi api) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: ReceivedReviewsScreen(
    api: api, token: 'session', onUnauthorized: () => fail('Unexpected sign-out'),
  )));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Student submits stars and optional review and sees saved receipt', (tester) async {
    final api = FakeReviewApi();
    await openReview(tester, api);
    expect(tester.widget<FilledButton>(find.byKey(const Key('review-submit'))).onPressed, isNull);
    await tap(tester, 'review-star-5');
    await tester.enterText(find.byKey(const Key('review-comment')), ' Helpful lesson ');
    await tap(tester, 'review-submit');
    await tap(tester, 'review-confirm');
    expect(api.writeCalls, 1);
    expect(api.lastToken, 'session');
    expect(api.lastRating, 5);
    expect(api.lastComment, 'Helpful lesson');
    expect(find.text('Review submitted'), findsOneWidget);
    expect(find.text('Helpful lesson'), findsOneWidget);
    expect(find.byKey(const Key('review-submit')), findsNothing);
    expect(find.text('5.00 / 5'), findsOneWidget);
  });

  testWidgets('Cancelled confirmation writes nothing', (tester) async {
    final api = FakeReviewApi();
    await openReview(tester, api);
    await tap(tester, 'review-star-4');
    await tap(tester, 'review-submit');
    await tap(tester, 'review-cancel');
    expect(api.writeCalls, 0);
    expect(find.text('4 out of 5 stars'), findsOneWidget);
  });

  testWidgets('Student can submit a rating without a written comment', (tester) async {
    final api = FakeReviewApi();
    await openReview(tester, api);
    await tap(tester, 'review-star-3');
    await tap(tester, 'review-submit');
    await tap(tester, 'review-confirm');
    expect(api.lastComment, '');
    expect(api.lastRating, 3);
    expect(find.text('3.00 / 5'), findsOneWidget);
  });

  testWidgets('Incomplete lessons cannot be reviewed', (tester) async {
    final api = FakeReviewApi(completed: false);
    await openReview(tester, api);
    expect(find.byKey(const Key('review-blocker')), findsOneWidget);
    expect(find.byKey(const Key('review-submit')), findsNothing);
    expect(api.writeCalls, 0);
  });

  testWidgets('Scholar sees stored feedback, never student controls', (tester) async {
    final api = FakeReviewApi(scholar: true, saved: reviewFixture());
    await openReview(tester, api, scholar: true);
    expect(find.text('Student review'), findsOneWidget);
    expect(find.text('Helpful lesson'), findsOneWidget);
    expect(find.byKey(const Key('review-star-5')), findsNothing);
    expect(api.writeCalls, 0);
  });

  testWidgets('Lost write response reconciles saved review without duplicate write', (tester) async {
    final api = FakeReviewApi()..loseResponse = true;
    await openReview(tester, api);
    await tap(tester, 'review-star-5');
    await tap(tester, 'review-submit');
    await tap(tester, 'review-confirm');
    expect(api.getCalls, 2);
    expect(api.writeCalls, 1);
    expect(find.text('Review submitted'), findsOneWidget);
    expect(find.byKey(const Key('review-error')), findsNothing);
  });

  testWidgets('Unconfirmed write disables further submission until refreshed', (tester) async {
    final api = FakeReviewApi()
      ..loseResponse = true
      ..failRefreshAfterWrite = true;
    await openReview(tester, api);
    await tap(tester, 'review-star-5');
    await tap(tester, 'review-submit');
    await tap(tester, 'review-confirm');
    expect(find.byKey(const Key('review-error')), findsOneWidget);
    expect(api.writeCalls, 1);
    final submit = find.byKey(const Key('review-submit'));
    await tester.ensureVisible(submit);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    api.getError = null;
    await tap(tester, 'review-refresh');
    expect(find.text('Review submitted'), findsOneWidget);
    expect(api.writeCalls, 1);
  });

  testWidgets('Expired review session invokes sign-out', (tester) async {
    final api = FakeReviewApi()..getError = const AuthException('Expired', statusCode: 401);
    var expired = 0;
    await openReview(tester, api, onUnauthorized: () => expired++);
    expect(expired, 1);
    expect(find.byKey(const Key('review-submit')), findsNothing);
  });

  testWidgets('Scholar with no reviews has no invented rating', (tester) async {
    await openReceived(tester, FakeReviewApi(scholar: true));
    expect(find.text('No reviews yet'), findsOneWidget);
    expect(find.text('0 reviews'), findsOneWidget);
  });

  testWidgets('Received feedback pages show all-review average and de-duplicate entries', (tester) async {
    final api = FakeReviewApi(scholar: true);
    const summary = ScholarRatingSummary(averageRating: '4.50', reviewCount: 2);
    api.pages[1] = ReceivedReviewPage(reviews: [reviewFixture()],
      ratingSummary: summary, count: 2, hasNext: true);
    api.pages[2] = ReceivedReviewPage(reviews: [reviewFixture(), reviewFixture(id: 43, rating: 4)],
      ratingSummary: summary, count: 2, hasNext: false);
    await openReceived(tester, api);
    await tap(tester, 'received-reviews-next');
    expect(api.requestedPages, [1, 2]);
    expect(find.text('4.50 / 5'), findsOneWidget);
    expect(find.text('2 reviews'), findsOneWidget);
    expect(find.byKey(const Key('received-review-42')), findsOneWidget);
    expect(find.byKey(const Key('received-review-43')), findsOneWidget);
  });
}
