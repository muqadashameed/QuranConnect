import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/main.dart';
import 'package:quranconnect/messaging/messaging_api.dart';
import 'package:quranconnect/screens/account.dart';
import 'package:quranconnect/screens/proposals.dart';
import 'package:quranconnect/wallet/wallet_api.dart';
import 'package:quranconnect/learning/learning_api.dart';
import 'fakes/fake_messaging_api.dart';
import 'fakes/fake_ai_tutor_api.dart';
import 'fakes/fake_recitation.dart';
import 'fakes/fake_completion_api.dart';
import 'fakes/fake_review_api.dart';
import 'fakes/fake_scholar_api.dart';
import 'fakes/fake_scheduling_api.dart';

class _FakeLearningApi implements LearningApi {
  final List<LearningRequest> requests = [];
  LearningRequestDraft? lastDraft;
  final List<Proposal> proposals = [];
  ProposalDraft? lastProposalDraft;
  AuthException? proposalError;
  AuthException? awardError;
  Completer<void>? awardGate;
  bool loseAwardResponse = false;
  int awardCalls = 0;
  int? awardedRequestId;
  int? awardedProposalId;
  String? awardToken;
  final List<LearningNotification> notifications = [];
  int notificationsFetchCount = 0;
  int? lastReadNotification;
  AuthException? notificationError;
  final completion = FakeCompletionApi();

  @override
  Future<LessonCompletion> getCompletion(String token, int requestId) =>
      completion.getCompletion(token, requestId);

  @override
  Future<LessonCompletion> completeLesson(String token, int requestId) async {
    final result = await completion.completeLesson(token, requestId);
    final index = requests.indexWhere((item) => item.id == requestId);
    if (index >= 0) {
      final job = requests[index];
      requests[index] = LearningRequest(
        id: job.id, title: job.title, course: job.course, description: job.description,
        preferredGender: job.preferredGender, budget: job.budget, schedule: job.schedule,
        duration: job.duration, status: result.requestStatus, createdAt: job.createdAt,
        proposalCount: job.proposalCount,
      );
    }
    for (var i = 0; i < proposals.length; i++) {
      final item = proposals[i];
      if (item.jobId == requestId) {
        proposals[i] = item.withStatuses(
          status: item.status, jobStatus: result.requestStatus,
        );
      }
    }
    return result;
  }

  @override
  Future<LearningRequestPage> listRequests(String token, {int page = 1}) async =>
      LearningRequestPage(requests: List.of(requests), count: requests.length, hasNext: false);

  @override
  Future<LearningRequest> getRequest(String token, int id) async =>
      requests.firstWhere((item) => item.id == id);

  @override
  Future<LearningRequest> createRequest(String token, LearningRequestDraft draft) async {
    lastDraft = draft;
    final request = LearningRequest(
      id: 42,
      title: draft.title, course: draft.course, description: draft.description,
      preferredGender: draft.preferredGender,
      budget: '${draft.budgetMin} - ${draft.budgetMax}',
      schedule: '${draft.startTime} - ${draft.endTime} (PKT)',
      duration: 'To be discussed',
      status: 'Open',
      createdAt: DateTime(2026, 12, 19),
      proposalCount: 0,
    );
    requests.add(request);
    return request;
  }
  @override
  Future<ProposalPage> listProposals(
    String token, {
    int? requestId,
    int page = 1,
  }) async {
    final items = proposals.where((p) => requestId == null || p.jobId == requestId).toList();
    return ProposalPage(proposals: items, count: items.length, hasNext: false);
  }

  @override
  Future<Proposal> createProposal(
    String token,
    int requestId,
    ProposalDraft draft,
  ) async {
    final error = proposalError;
    if (error != null) throw error;
    lastProposalDraft = draft;
    final job = await getRequest(token, requestId);
    final proposal = Proposal(
      id: 101,
      jobId: requestId,
      jobTitle: job.title,
      jobStatus: job.status,
      scholarName: 'Test Scholar',
      hourlyRate: draft.hourlyRate,
      proposalText: draft.proposalText,
      availability: draft.availability.isEmpty ? 'To be discussed' : draft.availability,
      status: 'Pending',
      createdAt: DateTime(2026, 12, 19),
    );
    proposals.add(proposal);
    return proposal;
  }
  @override
  Future<ProposalAwardResult> awardProposal(String token, int requestId, int proposalId) async {
    awardCalls++;
    awardedRequestId = requestId;
    awardedProposalId = proposalId;
    awardToken = token;
    final gate = awardGate;
    if (gate != null) await gate.future;
    final error = awardError;
    if (error != null) throw error;
    final index = requests.indexWhere((item) => item.id == requestId);
    final job = requests[index];
    requests[index] = LearningRequest(
      id: job.id, title: job.title, course: job.course, description: job.description,
      preferredGender: job.preferredGender, budget: job.budget, schedule: job.schedule,
      duration: job.duration, status: 'Awarded', createdAt: job.createdAt,
      proposalCount: job.proposalCount,
    );
    for (var i = 0; i < proposals.length; i++) {
      final item = proposals[i];
      if (item.jobId == requestId) {
        proposals[i] = item.withStatuses(
          status: item.id == proposalId ? 'Awarded' : 'Rejected',
          jobStatus: 'Awarded',
        );
      }
    }
    if (loseAwardResponse) {
      throw const AuthException('Connection lost after the award was saved.');
    }
    return ProposalAwardResult(
      proposal: proposals.firstWhere((item) => item.id == proposalId),
      escrowId: 51, lockedAmount: '12.50', escrowState: 'held', conversationId: 91,
      wallet: const WalletSummary(
        availableBalance: '87.50', heldBalance: '12.50', canAddTestFunds: true,
      ),
      replayed: false,
    );
  }

  @override
  Future<NotificationPageData> listNotifications(String token, {int page = 1}) async {
    notificationsFetchCount++;
    final error = notificationError;
    if (error != null) throw error;
    return NotificationPageData(
      notifications: List.of(notifications),
      count: notifications.length,
      unreadCount: notifications.where((item) => !item.isRead).length,
      hasNext: false,
    );
  }

  @override
  Future<void> markNotificationRead(String token, int id) async {
    lastReadNotification = id;
    final index = notifications.indexWhere((item) => item.id == id);
    if (index == -1) throw const AuthException('Not available.', statusCode: 404);
    notifications[index] = notifications[index].asRead();
  }
}

class _FakeDashboardWalletApi implements WalletApi {
  _FakeDashboardWalletApi(this.student);
  final bool student;
  String? requestedToken;

  @override
  Future<WalletSummary> getWallet(String token) async {
    requestedToken = token;
    return WalletSummary(
      availableBalance: '10.00', heldBalance: '0.00', canAddTestFunds: student,
    );
  }

  @override
  Future<WalletHistory> listTransactions(String token, {int page = 1}) async =>
      const WalletHistory(entries: [], hasNext: false);

  @override
  Future<DepositResult> addTestFunds(
    String token, {
    required String amount,
    required String requestId,
  }) async => throw StateError('No deposit expected in navigation test');
}

class _FakeAuthApi implements AuthApi {
  _FakeAuthApi({this.rejectLogin = false, this.currentAccount = studentAccount});
  Account currentAccount;
  int refreshCount = 0;
  final bool rejectLogin;
  String? signedInUsername;
  bool signedOut = false;
  Registration? registered;

  static const studentAccount = Account(
    id: 1,
    username: 'learner',
    firstName: 'Test',
    lastName: 'Learner',
    email: 'learner@example.com',
    role: 'student',
    requiresVerification: false,
  );

  @override
  Future<Account> register(Registration registration) async {
    registered = registration;
    return currentAccount;
  }

  @override
  Future<AuthSession> login(String username, String password) async {
    signedInUsername = username;
    if (rejectLogin) throw const AuthException('Invalid credentials.', statusCode: 401);
    return AuthSession(
      account: currentAccount,
      token: 'fake-test-token',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
  }

  @override
  Future<Account> me(String token) async {
    refreshCount++;
    return currentAccount;
  }

  @override
  Future<void> logout(String token) async {
    signedOut = true;
  }
}

Future<void> _enterSignIn(WidgetTester tester) async {
  final signIn = find.byKey(const Key('welcome-signin'));
  await tester.ensureVisible(signIn);
  await tester.tap(signIn);
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('username')), 'learner');
  await tester.enterText(find.byKey(const Key('password')), 'example-password');
  final submit = find.byKey(const Key('auth-submit'));
  await tester.ensureVisible(submit);
  await tester.tap(submit);
  await tester.pumpAndSettle();
}

const _approvedScholar = Account(
  id: 2,
  username: 'scholar',
  firstName: 'Test',
  lastName: 'Scholar',
  email: 'scholar@example.com',
  role: 'tutor',
  requiresVerification: false,
  verificationStatus: 'approved',
);

LearningRequest _proposalJob() => LearningRequest(
  id: 7,
  title: 'Learn Tajweed',
  course: 'Tajweed',
  description: 'Practice recitation',
  preferredGender: 'Any',
  budget: r'$10.00 - $20.00',
  schedule: '17:00 - 18:00 (PKT)',
  duration: 'To be discussed',
  status: 'Open',
  createdAt: DateTime(2026, 12, 19),
  proposalCount: 0,
);

Future<void> _tapVisible(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _openRequestProposals(WidgetTester tester) async {
  await _enterSignIn(tester);
  await _tapVisible(tester, 'nav-requests');
  await _tapVisible(tester, 'learning-request-7');
  await tester.drag(find.byType(ListView).last, const Offset(0, -300));
  await tester.pumpAndSettle();
  await _tapVisible(tester, 'request-proposals');
}

LearningNotification _proposalAlert({int id = 21, bool isRead = false}) =>
    LearningNotification(
      id: id, type: 'proposal', title: 'New proposal received',
      body: 'Test Scholar submitted a proposal for Learn Tajweed.',
      isRead: isRead, createdAt: DateTime(2026, 12, 19),
      requestId: 7,
    );

Proposal _pendingProposal({int id = 101, String name = 'Test Scholar'}) => Proposal(
  id: id, jobId: 7, jobTitle: 'Learn Tajweed', jobStatus: 'Open',
  scholarName: name, hourlyRate: '12.50', proposalText: 'I teach beginner Tajweed.',
  availability: 'Evenings', status: 'Pending', createdAt: DateTime(2026, 12, 19),
);

_FakeLearningApi _awardFixture() => _FakeLearningApi()
  ..requests.add(_proposalJob())
  ..proposals.addAll([_pendingProposal(), _pendingProposal(id: 102, name: 'Other Scholar')]);

Future<void> _showAwardScreen(
  WidgetTester tester,
  _FakeLearningApi learning, {
  bool scholar = false,
  VoidCallback? onUnauthorized,
}) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: ProposalsScreen(
    api: learning,
    token: 'test-token',
    scholar: scholar,
    request: learning.requests.first,
    onUnauthorized: onUnauthorized ?? () {},
  )));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Student dashboard opens the authenticated lesson calendar', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final scheduling = FakeSchedulingApi(request: schedulingFixture());
    await tester.pumpWidget(QuranConnectApp(
      api: _FakeAuthApi(), learningApi: _FakeLearningApi(),
      messagingApi: FakeMessagingApi(), schedulingApi: scheduling,
    ));
    await _enterSignIn(tester);
    await tester.scrollUntilVisible(find.byKey(const Key('student-calendar')), 200,
      scrollable: find.byType(Scrollable).first);
    await _tapVisible(tester, 'student-calendar');
    await _tapVisible(tester, 'calendar-requests-tab');
    expect(find.text('Learn Tajweed'), findsOneWidget);
    expect(scheduling.lastToken, 'fake-test-token');
  });

  testWidgets('Scholar dashboard opens teaching sessions and availability', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final scheduling = FakeSchedulingApi();
    await tester.pumpWidget(QuranConnectApp(
      api: _FakeAuthApi(currentAccount: _approvedScholar),
      learningApi: _FakeLearningApi(), messagingApi: FakeMessagingApi(), schedulingApi: scheduling,
    ));
    await _enterSignIn(tester);
    await tester.scrollUntilVisible(find.byKey(const Key('scholar-sessions')), 200,
      scrollable: find.byType(Scrollable).first);
    await _tapVisible(tester, 'scholar-sessions');
    await _tapVisible(tester, 'calendar-availability');
    expect(find.text('My availability'), findsOneWidget);
    expect(scheduling.lastToken, 'fake-test-token');
  });

  testWidgets('Scheduling notification opens awarded requests without guessing a request ID', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _FakeLearningApi()..notifications.add(LearningNotification(
      id: 92, type: 'schedule', title: 'Lesson time proposed',
      body: 'Please review the proposed time.', isRead: false, createdAt: DateTime.now(),
    ));
    final scheduling = FakeSchedulingApi(request: schedulingFixture());
    await tester.pumpWidget(QuranConnectApp(
      api: _FakeAuthApi(), learningApi: learning,
      messagingApi: FakeMessagingApi(), schedulingApi: scheduling,
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'notifications-button');
    expect(find.text('Open lesson calendar'), findsOneWidget);
    await _tapVisible(tester, 'notification-92');
    expect(find.text('Lesson calendar'), findsOneWidget);
    expect(find.text('Learn Tajweed'), findsOneWidget);
    expect(learning.lastReadNotification, 92);
    expect(scheduling.requestCalls, 1);
  });

  testWidgets('Student dashboard opens authenticated Quran progress', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final recitation = FakeRecitationApi();
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: _FakeLearningApi(),
      messagingApi: FakeMessagingApi(), recitationApi: recitation,
    ));
    await _enterSignIn(tester);
    await tester.scrollUntilVisible(find.byKey(const Key('student-progress')), 200,
      scrollable: find.byType(Scrollable).first);
    await _tapVisible(tester, 'student-progress');
    expect(find.text('My Quran Progress'), findsOneWidget);
    expect(recitation.progressToken, 'fake-test-token');
  });

  testWidgets('Student dashboard opens authenticated recitation practice', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final recitation = FakeRecitationApi();
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: _FakeLearningApi(),
      messagingApi: FakeMessagingApi(), recitationApi: recitation,
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'student-recitation');
    expect(find.text('Practice your recitation'), findsOneWidget);
    expect(find.byKey(const Key('recitation-import')), findsOneWidget);
    expect(find.byKey(const Key('recitation-load')), findsNothing);
    await _tapVisible(tester, 'recitation-manual');
    await _tapVisible(tester, 'recitation-load');
    expect(recitation.lastToken, 'fake-test-token');
    expect(recitation.lastSurah, 1);
    expect(find.text('Al-Fatihah (1) · Ayah 1'), findsOneWidget);
  });

  testWidgets('Student dashboard opens the authenticated AI Quran Tutor', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tutor = FakeAiTutorApi();
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: _FakeLearningApi(),
      messagingApi: FakeMessagingApi(), aiTutorApi: tutor,
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'student-ai-tutor');
    expect(find.text('AI Quran Tutor'), findsOneWidget);
    await _tapVisible(tester, 'tutor-suggestion-0');
    expect(tutor.questions, ['What does the Quran teach about patience?']);
    expect(tutor.lastToken, 'fake-test-token');
    expect(find.text('Quran 2:153'), findsOneWidget);
  });

  testWidgets('Student dashboard opens live scholar directory and can jump to requests', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _FakeLearningApi()..requests.add(_proposalJob());
    final scholars = FakeScholarApi();
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: learning, messagingApi: FakeMessagingApi(),
      scholarApi: scholars,
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'student-scholars');
    expect(find.text('Find scholars'), findsOneWidget);
    expect(find.text('Test Scholar'), findsOneWidget);
    expect(scholars.pageCalls, [1]);
    expect(scholars.lastRequestId, isNull);
    await _tapVisible(tester, 'scholar-match-request');
    expect(find.text('Learning requests'), findsOneWidget);
    expect(find.byKey(const Key('learning-request-7')), findsOneWidget);
  });

  testWidgets('Student open request opens matching scholars using the real request ID', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _FakeLearningApi()..requests.add(_proposalJob());
    final scholars = FakeScholarApi();
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: learning, messagingApi: FakeMessagingApi(),
      scholarApi: scholars,
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'nav-requests');
    await _tapVisible(tester, 'learning-request-7');
    await _tapVisible(tester, 'request-recommended-scholars');
    expect(find.text('Recommended scholars'), findsOneWidget);
    expect(find.text('Learn Tajweed'), findsOneWidget);
    expect(scholars.lastRequestId, 7);
    expect(scholars.pageCalls, [1]);
    await _tapVisible(tester, 'scholar-open-12');
    expect(find.text('Scholar profile'), findsOneWidget);
    expect(scholars.lastScholarId, 12);
  });

  testWidgets('Closed requests cannot launch recommendations', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _awardFixture();
    await learning.awardProposal('seed', 7, 101);
    await learning.completeLesson('seed', 7);
    final scholars = FakeScholarApi();
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: learning, messagingApi: FakeMessagingApi(),
      scholarApi: scholars,
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'nav-requests');
    await _tapVisible(tester, 'learning-request-7');
    expect(find.text('View lesson completion'), findsOneWidget);
    expect(find.byKey(const Key('request-recommended-scholars')), findsNothing);
    expect(scholars.pageCalls, isEmpty);
  });

  testWidgets('Completed student lesson opens the authenticated review form', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _awardFixture();
    await learning.awardProposal('seed', 7, 101);
    await learning.completeLesson('seed', 7);
    final reviews = FakeReviewApi();
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: learning, messagingApi: FakeMessagingApi(),
      reviewApi: reviews,
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'nav-requests');
    await _tapVisible(tester, 'learning-request-7');
    await _tapVisible(tester, 'request-completion');
    await _tapVisible(tester, 'completion-review');
    expect(find.text('Rate your scholar'), findsOneWidget);
    expect(find.byKey(const Key('review-star-5')), findsOneWidget);
    expect(reviews.lastRequestId, 7);
    expect(reviews.getCalls, 1);
  });

  testWidgets('Scholar dashboard opens received reviews with real student feedback', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final reviews = FakeReviewApi(scholar: true, saved: reviewFixture());
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(currentAccount: _approvedScholar),
      learningApi: _FakeLearningApi(), messagingApi: FakeMessagingApi(), reviewApi: reviews,
    ));
    await _enterSignIn(tester);
    await tester.scrollUntilVisible(find.byKey(const Key('scholar-reviews')), 250,
      scrollable: find.byType(Scrollable).first);
    await _tapVisible(tester, 'scholar-reviews');
    expect(find.text('Ratings and reviews'), findsOneWidget);
    expect(find.text('Test Learner'), findsOneWidget);
    expect(find.text('Learn Tajweed'), findsOneWidget);
    expect(reviews.requestedPages, [1]);
  });

  testWidgets('Scholar review notification opens receipt and clears unread marker', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _FakeLearningApi()..notifications.add(LearningNotification(
      id: 91, type: 'review', title: 'New scholar review',
      body: 'You received a 5-star review for Learn Tajweed.', isRead: false,
      createdAt: DateTime.utc(2026, 12, 21), requestId: 7,
    ));
    final reviews = FakeReviewApi(scholar: true, saved: reviewFixture());
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(currentAccount: _approvedScholar),
      learningApi: learning, messagingApi: FakeMessagingApi(), reviewApi: reviews,
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'notifications-button');
    await _tapVisible(tester, 'notification-91');
    expect(find.text('Student review'), findsOneWidget);
    expect(find.text('Helpful lesson'), findsOneWidget);
    expect(reviews.lastRequestId, 7);
    expect(learning.lastReadNotification, 91);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notification-unread-91')), findsNothing);
    expect(find.text('0 unread'), findsOneWidget);
  });

  testWidgets('Student can complete an awarded request and see closed status on return', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _awardFixture();
    await learning.awardProposal('seed', 7, 101);
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: learning, messagingApi: FakeMessagingApi(),
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'nav-requests');
    await _tapVisible(tester, 'learning-request-7');
    await _tapVisible(tester, 'request-completion');
    await _tapVisible(tester, 'completion-start');
    await _tapVisible(tester, 'completion-confirm');
    expect(find.text('Lesson completed'), findsOneWidget);
    expect(learning.completion.writeCalls, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('View lesson completion'), findsOneWidget);
    expect(learning.requests.single.status, 'Closed');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Closed'), findsOneWidget);
  });

  testWidgets('Scholar opens read-only lesson status from an awarded proposal', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _awardFixture();
    await learning.awardProposal('seed', 7, 101);
    learning.completion.scholar = true;
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(currentAccount: _approvedScholar),
      learningApi: learning, messagingApi: FakeMessagingApi(),
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'scholar-proposals');
    await _tapVisible(tester, 'proposal-completion-101');
    expect(find.text('Awaiting confirmation'), findsOneWidget);
    expect(find.byKey(const Key('completion-start')), findsNothing);
    expect(learning.completion.lastRequestId, 7);
    expect(learning.completion.writeCalls, 0);
  });

  testWidgets('Project completed and payment received alerts open the receipt independently', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _FakeLearningApi();
    learning.completion.scholar = true;
    learning.completion.completed = true;
    learning.notifications.add(LearningNotification(
      id: 82, type: 'completion', title: 'Payment received',
      body: 'Your lesson payment has been released.', isRead: false,
      createdAt: DateTime.utc(2026, 12, 20), requestId: 7,
    ));
    learning.notifications.add(LearningNotification(
      id: 83, type: 'completion', title: 'Project completed',
      body: 'Learn Tajweed is complete.', isRead: false,
      createdAt: DateTime.utc(2026, 12, 20), requestId: 7,
    ));
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(currentAccount: _approvedScholar),
      learningApi: learning, messagingApi: FakeMessagingApi(),
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'notifications-button');
    expect(find.text('Payment received'), findsOneWidget);
    expect(find.text('Project completed'), findsOneWidget);
    await _tapVisible(tester, 'notification-82');
    expect(find.text('Lesson completed'), findsOneWidget);
    expect(find.text('Available earnings: USD 12.50'), findsOneWidget);
    expect(learning.lastReadNotification, 82);
    expect(learning.notifications.last.isRead, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tapVisible(tester, 'notification-83');
    expect(find.text('Lesson completed'), findsOneWidget);
    expect(learning.lastReadNotification, 83);
    expect(learning.notifications.every((item) => item.isRead), isTrue);
    expect(learning.completion.writeCalls, 0);
  });

  testWidgets('Chat opens lesson status for its linked request and refreshes read-only state', (tester) async {
    final learning = _FakeLearningApi();
    final messaging = FakeMessagingApi(hasChat: true);
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: learning, messagingApi: messaging,
    ));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'nav-messages');
    await _tapVisible(tester, 'conversation-7');
    await _tapVisible(tester, 'chat-lesson-status');
    expect(find.text('Awaiting confirmation'), findsOneWidget);
    expect(learning.completion.getCalls, 1);
    expect(learning.completion.lastRequestId, 11);
    expect(learning.completion.writeCalls, 0);
    // Model the server's closed conversation after the completion response.
    await _tapVisible(tester, 'completion-start');
    await _tapVisible(tester, 'completion-confirm');
    expect(learning.completion.writeCalls, 1);
    messaging.canSend = false;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('This conversation is read-only.'), findsOneWidget);
    expect(find.byKey(const Key('chat-input')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });


  testWidgets('Message notification opens the linked conversation and clears its unread badge', (tester) async {
    final messaging = FakeMessagingApi(hasChat: true)..messages.add(ChatMessage(
      id: 1, body: 'Salaam', isMine: false, isRead: false,
      createdAt: DateTime.utc(2026, 12, 20),
    ));
    final learning = _FakeLearningApi()..notifications.add(LearningNotification(
      id: 81, type: 'message', title: 'New message', body: 'You have a message',
      isRead: false, createdAt: DateTime.utc(2026, 12, 20), conversationId: 7,
    ));
    await tester.pumpWidget(QuranConnectApp(
      schedulingApi: FakeSchedulingApi(),
      api: _FakeAuthApi(), learningApi: learning, messagingApi: messaging,
    ));
    await _enterSignIn(tester);
    expect(find.byKey(const Key('messages-unread-count')), findsOneWidget);
    await tester.tap(find.byKey(const Key('notifications-button')));
    await tester.pumpAndSettle();
    final alert = find.byKey(const Key('notification-81'));
    await tester.ensureVisible(alert);
    await tester.tap(alert);
    await tester.pumpAndSettle();
    expect(find.text('Test scholar'), findsOneWidget);
    expect(find.byKey(const Key('chat-message-1')), findsOneWidget);
    expect(messaging.readThrough, [1]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('messages-unread-count')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });


  testWidgets('Student registration submits details and opens sign-in', (tester) async {
    final api = _FakeAuthApi();
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: api, learningApi: _FakeLearningApi()));
    Future<void> tapKey(String key) async {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    Future<void> enter(String key, String text) async {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.enterText(finder, text);
      await tester.pump();
    }
    await tapKey('welcome-create');
    await tapKey('role-student');
    await tapKey('role-continue');
    await enter('first-name', 'Test');
    await enter('last-name', 'Learner');
    await enter('username', 'learner');
    await enter('email', 'learner@example.com');
    await tapKey('gender');
    await tester.tap(find.text('Other').last);
    await tester.pumpAndSettle();
    await enter('password', 'Example-only!123');
    await enter('confirm-password', 'Example-only!123');
    await tapKey('auth-submit');
    expect(api.registered?.role, 'student');
    expect(api.registered?.gender, 'other');
    expect(api.registered?.username, 'learner');
    expect(find.text('Your account has been created. Sign in to continue.'),
        findsOneWidget);
    expect(find.byKey(const Key('confirm-password')), findsNothing);
  });

  testWidgets('Successful login opens the account and signs out', (tester) async {
    final api = _FakeAuthApi();
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: api, learningApi: _FakeLearningApi()));
    await _enterSignIn(tester);
    expect(api.signedInUsername, 'learner');
    expect(find.text('Student account'), findsOneWidget);
    await tester.tap(find.byKey(const Key('nav-profile')));
    await tester.pumpAndSettle();
    final logout = find.byKey(const Key('account-logout'));
    await tester.ensureVisible(logout);
    await tester.tap(logout);
    await tester.pumpAndSettle();
    expect(api.signedOut, isTrue);
    expect(find.byKey(const Key('welcome-signin')), findsOneWidget);
  });

  testWidgets('Student home opens learning requests and messages', (tester) async {
    final api = _FakeAuthApi();
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: api, learningApi: _FakeLearningApi()));
    await _enterSignIn(tester);
    expect(find.byKey(const Key('student-dashboard')), findsOneWidget);
    expect(find.byKey(const Key('scholar-dashboard')), findsNothing);

    final requests = find.byKey(const Key('student-requests'));
    await tester.ensureVisible(requests);
    await tester.tap(requests);
    await tester.pumpAndSettle();
    expect(find.text('Learning requests'), findsOneWidget);
    expect(find.text('No learning requests yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('nav-messages')));
    await tester.pumpAndSettle();
    expect(find.text('No conversations yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('nav-home')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('student-dashboard')), findsOneWidget);
  });

  testWidgets('Scholar home opens active jobs and shows real verification status', (tester) async {
    final api = _FakeAuthApi(currentAccount: const Account(
      id: 2,
      username: 'scholar',
      firstName: 'Test',
      lastName: 'Scholar',
      email: 'scholar@example.com',
      role: 'tutor',
      requiresVerification: true,
      verificationStatus: 'unverified',
    ));
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: api, learningApi: _FakeLearningApi()));
    await _enterSignIn(tester);
    expect(find.byKey(const Key('scholar-dashboard')), findsOneWidget);
    expect(find.byKey(const Key('student-dashboard')), findsNothing);
    expect(find.text('Verification required'), findsOneWidget);
    await tester.tap(find.byKey(const Key('nav-requests')));
    await tester.pumpAndSettle();
    expect(find.text('Active jobs'), findsOneWidget);
    expect(find.text('No open jobs'), findsOneWidget);
    expect(find.byKey(const Key('learning-create')), findsNothing);

    await tester.tap(find.byKey(const Key('nav-profile')));
    await tester.pumpAndSettle();
    expect(find.text('Verification required'), findsOneWidget);
    api.currentAccount = const Account(
      id: 2,
      username: 'scholar',
      firstName: 'Test',
      lastName: 'Scholar',
      email: 'scholar@example.com',
      role: 'tutor',
      requiresVerification: false,
      verificationStatus: 'approved',
    );
    final profile = find.byKey(const Key('account-profile'));
    final refresh = find.byKey(const Key('account-refresh'));
    // Scroll the profile, not the enclosing scaffold: the bottom navigation
    // occupies part of the test viewport.
    await tester.drag(profile, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(refresh.hitTestable(), findsOneWidget);
    await tester.tap(refresh.hitTestable());
    await tester.pumpAndSettle();
    expect(api.refreshCount, 1);
    await tester.drag(profile, const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('Verified scholar'), findsOneWidget);
  });

  testWidgets('Student posts a learning request through both form steps', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _FakeAuthApi();
    final learning = _FakeLearningApi();
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: api, learningApi: learning));
    await _enterSignIn(tester);
    Future<void> tap(String key) async {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    Future<void> enter(String key, String text) async {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.enterText(finder, text);
      await tester.pump();
    }
    await tap('nav-requests');
    await tap('learning-create');
    await enter('request-title', 'Learn Tajweed');
    await tap('request-course');
    await tester.tap(find.text('Tajweed').last);
    await tester.pumpAndSettle();
    await enter('request-description', 'Help with Quran pronunciation.');
    await tap('request-gender');
    await tester.tap(find.text('Any').last);
    await tester.pumpAndSettle();
    await tap('request-next');
    await enter('request-start', '17:00');
    await enter('request-end', '18:00');
    await enter('request-budget-min', '10.00');
    await enter('request-budget-max', '20.00');
    await tap('request-submit');
    expect(learning.lastDraft?.title, 'Learn Tajweed');
    expect(learning.lastDraft?.course, 'Tajweed');
    expect(learning.lastDraft?.budgetMax, '20.00');
    expect(find.text('Learn Tajweed'), findsOneWidget);
    await tap('learning-request-42');
    expect(find.text('Request details'), findsOneWidget);
    expect(find.text('Learn Tajweed'), findsOneWidget);
  });

  testWidgets('Invalid login stays on the sign-in form', (tester) async {
    final api = _FakeAuthApi(rejectLogin: true);
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: api, learningApi: _FakeLearningApi()));
    await _enterSignIn(tester);
    expect(find.byKey(const Key('auth-error')), findsOneWidget);
    expect(find.text('Invalid credentials.'), findsOneWidget);
    expect(find.byKey(const Key('auth-submit')), findsOneWidget);
    expect(find.text('Student account'), findsNothing);
  });

  testWidgets('Verified scholar submits a proposal and tracks it from home', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = _FakeAuthApi(currentAccount: _approvedScholar);
    final learning = _FakeLearningApi()..requests.add(_proposalJob());
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: auth, learningApi: learning));
    await _openRequestProposals(tester);
    await _tapVisible(tester, 'proposal-create');

    await tester.enterText(find.byKey(const Key('proposal-rate')), '12.50');
    await tester.enterText(find.byKey(const Key('proposal-message')), 'I teach beginner Tajweed.');
    await tester.enterText(find.byKey(const Key('proposal-availability')), 'Weekday evenings');
    await _tapVisible(tester, 'proposal-submit');
    expect(learning.lastProposalDraft?.hourlyRate, '12.50');
    expect(learning.lastProposalDraft?.proposalText, 'I teach beginner Tajweed.');
    expect(find.text('Pending'), findsOneWidget);
    expect(find.byKey(const Key('proposal-create')), findsNothing);
    expect(find.text('Accept proposal'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tapVisible(tester, 'nav-home');
    await _tapVisible(tester, 'scholar-proposals');
    expect(find.text('My proposals'), findsOneWidget);
    expect(find.text('Learn Tajweed'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
  });

  testWidgets('Unverified scholar cannot open the proposal form', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = _FakeAuthApi(currentAccount: const Account(
      id: 2, username: 'scholar', firstName: 'Test', lastName: 'Scholar',
      email: 'scholar@example.com', role: 'tutor',
      requiresVerification: true, verificationStatus: 'unverified',
    ));
    final learning = _FakeLearningApi()..requests.add(_proposalJob());
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: auth, learningApi: learning));
    await _openRequestProposals(tester);
    expect(find.byKey(const Key('proposal-verification-required')), findsOneWidget);
    expect(find.byKey(const Key('proposal-create')), findsNothing);
  });

  testWidgets('Student reviews received proposals with accept but not submit controls', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _FakeLearningApi()..requests.add(_proposalJob());
    learning.proposals.add(Proposal(
      id: 101, jobId: 7, jobTitle: 'Learn Tajweed', jobStatus: 'Open',
      scholarName: 'Test Scholar', hourlyRate: '12.50',
      proposalText: 'I teach beginner Tajweed.', availability: 'Weekday evenings',
      status: 'Pending', createdAt: DateTime(2026, 12, 19),
    ));
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: _FakeAuthApi(), learningApi: learning));
    await _openRequestProposals(tester);
    expect(find.text('Received proposals'), findsOneWidget);
    expect(find.text('Test Scholar'), findsOneWidget);
    expect(find.text('12.50 USD / hour'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.byKey(const Key('proposal-create')), findsNothing);
    expect(find.byKey(const Key('proposal-accept-101')), findsOneWidget);
  });


  testWidgets('Cancel acceptance leaves all proposals and wallet unchanged', (tester) async {
    final learning = _awardFixture();
    await _showAwardScreen(tester, learning);
    await _tapVisible(tester, 'proposal-accept-101');
    expect(find.text('USD 12.50'), findsOneWidget);
    expect(find.text('Simulated funds only.'), findsOneWidget);
    expect(learning.awardCalls, 0);
    await _tapVisible(tester, 'proposal-award-cancel');
    expect(learning.awardCalls, 0);
    expect(find.byKey(const Key('proposal-award-success')), findsNothing);
    expect(find.byKey(const Key('proposal-accept-101')), findsOneWidget);
  });

  testWidgets('Student accepts, sees confirmed escrow, and request status refreshes on return', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _awardFixture();
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: _FakeAuthApi(), learningApi: learning));
    await _openRequestProposals(tester);
    await _tapVisible(tester, 'proposal-accept-101');
    await _tapVisible(tester, 'proposal-award-confirm');
    expect(learning.awardCalls, 1);
    expect(learning.awardedRequestId, 7);
    expect(learning.awardedProposalId, 101);
    expect(learning.awardToken, 'fake-test-token');
    expect(find.byKey(const Key('proposal-award-success')), findsOneWidget);
    expect(find.text('USD 12.50 reserved in escrow'), findsOneWidget);
    expect(find.text('Available balance after acceptance: USD 87.50'), findsOneWidget);
    expect(find.text('Awarded'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Rejected'), 180,
      scrollable: find.byType(Scrollable).last);
    expect(find.text('Rejected'), findsOneWidget);
    expect(find.text('Accept proposal'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Request details'), findsOneWidget);
    expect(find.text('Awarded'), findsOneWidget);
  });

  testWidgets('Insufficient funds gives recovery instructions without claiming success', (tester) async {
    final learning = _awardFixture()
      ..awardError = const AuthException('Conflict', statusCode: 409, code: 'insufficient_funds');
    await _showAwardScreen(tester, learning);
    await _tapVisible(tester, 'proposal-accept-101');
    await _tapVisible(tester, 'proposal-award-confirm');
    expect(learning.awardCalls, 1);
    expect(find.byKey(const Key('proposal-award-error')), findsOneWidget);
    expect(find.textContaining('Open Wallet from Home'), findsOneWidget);
    expect(find.byKey(const Key('proposal-award-success')), findsNothing);
    expect(find.byKey(const Key('proposal-accept-101')), findsOneWidget);
    expect(learning.proposals.first.status, 'Pending');
  });

  testWidgets('Pending network request disables other acceptance controls', (tester) async {
    final gate = Completer<void>();
    final learning = _awardFixture()..awardGate = gate;
    await _showAwardScreen(tester, learning);
    await _tapVisible(tester, 'proposal-accept-101');
    await tester.tap(find.byKey(const Key('proposal-award-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(learning.awardCalls, 1);
    final first = find.byKey(const Key('proposal-accept-101'));
    expect(tester.widget<FilledButton>(first).onPressed, isNull);
    final second = find.byKey(const Key('proposal-accept-102'));
    expect(tester.widget<FilledButton>(second).onPressed, isNull);
    gate.complete();
    await tester.pumpAndSettle();
    expect(learning.awardCalls, 1);
    expect(find.byKey(const Key('proposal-award-success')), findsOneWidget);
  });

  testWidgets('Lost award response reloads server status without a second acceptance', (tester) async {
    final learning = _awardFixture()..loseAwardResponse = true;
    await _showAwardScreen(tester, learning);
    await _tapVisible(tester, 'proposal-accept-101');
    await _tapVisible(tester, 'proposal-award-confirm');
    expect(learning.awardCalls, 1);
    expect(find.byKey(const Key('proposal-award-error')), findsOneWidget);
    expect(find.byKey(const Key('proposal-award-success')), findsNothing);
    expect(find.text('Awarded'), findsOneWidget);
    expect(find.text('Accept proposal'), findsNothing);
  });

  testWidgets('Scholars never receive acceptance controls', (tester) async {
    final learning = _awardFixture();
    await _showAwardScreen(tester, learning, scholar: true);
    expect(find.text('Pending'), findsWidgets);
    expect(find.text('Accept proposal'), findsNothing);
    expect(learning.awardCalls, 0);
  });

  testWidgets('Closed requests and rejected proposals cannot be accepted', (tester) async {
    final learning = _awardFixture();
    learning.proposals[0] = learning.proposals[0].withStatuses(
      status: 'Pending', jobStatus: 'Closed',
    );
    learning.proposals[1] = learning.proposals[1].withStatuses(
      status: 'Rejected', jobStatus: 'Closed',
    );
    await _showAwardScreen(tester, learning);
    expect(find.text('Accept proposal'), findsNothing);
    expect(learning.awardCalls, 0);
  });

  testWidgets('Expired session during acceptance triggers the sign-out callback', (tester) async {
    final learning = _awardFixture()
      ..awardError = const AuthException('Expired', statusCode: 401);
    var unauthorized = 0;
    await _showAwardScreen(tester, learning, onUnauthorized: () => unauthorized++);
    await _tapVisible(tester, 'proposal-accept-101');
    await _tapVisible(tester, 'proposal-award-confirm');
    expect(unauthorized, 1);
    expect(find.byKey(const Key('proposal-award-success')), findsNothing);
  });

  testWidgets('Proposal form validates the hourly rate before submission', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = _FakeAuthApi(currentAccount: _approvedScholar);
    final learning = _FakeLearningApi()..requests.add(_proposalJob());
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: auth, learningApi: learning));
    await _openRequestProposals(tester);
    await _tapVisible(tester, 'proposal-create');
    await tester.enterText(find.byKey(const Key('proposal-rate')), '0');
    await tester.enterText(find.byKey(const Key('proposal-message')), 'I can help.');
    await _tapVisible(tester, 'proposal-submit');
    expect(find.text('Enter a positive USD amount with up to two decimal places'), findsOneWidget);
    expect(learning.lastProposalDraft, isNull);
  });

  testWidgets('A duplicate proposal conflict is shown and disables resubmission', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = _FakeAuthApi(currentAccount: _approvedScholar);
    final learning = _FakeLearningApi()
      ..requests.add(_proposalJob())
      ..proposalError = const AuthException('Conflict', statusCode: 409);
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: auth, learningApi: learning));
    await _openRequestProposals(tester);
    await _tapVisible(tester, 'proposal-create');
    await tester.enterText(find.byKey(const Key('proposal-rate')), '12.50');
    await tester.enterText(find.byKey(const Key('proposal-message')), 'I can help.');
    await _tapVisible(tester, 'proposal-submit');
    expect(find.byKey(const Key('proposal-form-error')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('proposal-submit'))).onPressed, isNull);
  });

  testWidgets('Student notification opens the received proposals and clears the badge', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _FakeLearningApi()
      ..requests.add(_proposalJob())
      ..notifications.add(_proposalAlert());
    learning.proposals.add(Proposal(
      id: 101, jobId: 7, jobTitle: 'Learn Tajweed', jobStatus: 'Open',
      scholarName: 'Test Scholar', hourlyRate: '15.00',
      proposalText: 'I can help.', availability: 'Evenings',
      status: 'Pending', createdAt: DateTime(2026, 12, 19),
    ));
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: _FakeAuthApi(), learningApi: learning));
    await _enterSignIn(tester);
    expect(find.byKey(const Key('notifications-unread-count')), findsOneWidget);
    await _tapVisible(tester, 'notifications-button');
    expect(find.text('New proposal received'), findsOneWidget);
    expect(find.text('1 unread'), findsOneWidget);
    await _tapVisible(tester, 'notification-21');
    expect(learning.lastReadNotification, 21);
    expect(find.text('Received proposals'), findsOneWidget);
    expect(find.text('Test Scholar'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('0 unread'), findsOneWidget);
    expect(find.byKey(const Key('notification-unread-21')), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notifications-unread-count')), findsNothing);
  });

  testWidgets('Student tab navigation refreshes the unread count', (tester) async {
    final learning = _FakeLearningApi();
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: _FakeAuthApi(), learningApi: learning));
    await _enterSignIn(tester);
    expect(find.byKey(const Key('notifications-unread-count')), findsNothing);
    learning.notifications.add(_proposalAlert());
    await _tapVisible(tester, 'nav-requests');
    expect(find.byKey(const Key('notifications-unread-count')), findsOneWidget);
  });

  testWidgets('Empty student inbox can be refreshed', (tester) async {
    final learning = _FakeLearningApi();
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: _FakeAuthApi(), learningApi: learning));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'notifications-button');
    expect(find.text('No notifications yet'), findsOneWidget);
    learning.notifications.add(_proposalAlert());
    await _tapVisible(tester, 'notifications-refresh');
    expect(find.text('New proposal received'), findsOneWidget);
    expect(find.text('1 unread'), findsOneWidget);
  });

  testWidgets('Inbox reports network errors and supports refresh', (tester) async {
    final learning = _FakeLearningApi()
      ..notificationError = const AuthException('Connection unavailable.');
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), api: _FakeAuthApi(), learningApi: learning));
    await _enterSignIn(tester);
    await _tapVisible(tester, 'notifications-button');
    expect(find.byKey(const Key('notifications-error')), findsOneWidget);
    learning.notificationError = null;
    await _tapVisible(tester, 'notifications-refresh');
    expect(find.text('No notifications yet'), findsOneWidget);
    expect(find.byKey(const Key('notifications-error')), findsNothing);
  });

  testWidgets('Scholar dashboard shows verification notifications', (tester) async {
    final learning = _FakeLearningApi();
    await tester.pumpWidget(QuranConnectApp(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(), 
      api: _FakeAuthApi(currentAccount: _approvedScholar), learningApi: learning,
    ));
    await _enterSignIn(tester);
    expect(find.byKey(const Key('notifications-button')), findsOneWidget);
    expect(learning.notificationsFetchCount, greaterThan(0));
  });
  
  for (final account in [_FakeAuthApi.studentAccount, _approvedScholar]) {
    testWidgets('Wallet navigation works for ${account.role}', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final student = account.role == 'student';
      final api = _FakeDashboardWalletApi(student);
      final auth = _FakeAuthApi(currentAccount: account);
      await tester.pumpWidget(MaterialApp(home: AccountScreen(schedulingApi: FakeSchedulingApi(), messagingApi: FakeMessagingApi(),
        api: auth,
        learningApi: _FakeLearningApi(),
        walletApi: api,
        session: AuthSession(
          account: account, token: 'fake-test-token',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
        signedOutBuilder: (_) => const Scaffold(body: Text('Signed out')),
      )));
      await tester.pumpAndSettle();
      final tile = student ? 'student-wallet' : 'scholar-wallet';
      await tester.scrollUntilVisible(find.byKey(Key(tile)), 250,
        scrollable: find.byType(Scrollable).first);
      await _tapVisible(tester, tile);
      expect(api.requestedToken, 'fake-test-token');
      expect(find.text('USD 10.00'), findsOneWidget);
      expect(find.byKey(const Key('wallet-deposit-submit')),
        student ? findsOneWidget : findsNothing);
    });
  }
}

