import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quranconnect/auth/auth_api.dart';
import 'package:quranconnect/main.dart';
import 'package:quranconnect/screens/account.dart';
import 'package:quranconnect/wallet/wallet_api.dart';
import 'package:quranconnect/learning/learning_api.dart';

class _FakeLearningApi implements LearningApi {
  final List<LearningRequest> requests = [];
  LearningRequestDraft? lastDraft;
  final List<Proposal> proposals = [];
  ProposalDraft? lastProposalDraft;
  AuthException? proposalError;
  final List<LearningNotification> notifications = [];
  int notificationsFetchCount = 0;
  int? lastReadNotification;
  AuthException? notificationError;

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

void main() {
  testWidgets('Student registration submits details and opens sign-in', (tester) async {
    final api = _FakeAuthApi();
    await tester.pumpWidget(QuranConnectApp(api: api, learningApi: _FakeLearningApi()));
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
    await tester.pumpWidget(QuranConnectApp(api: api, learningApi: _FakeLearningApi()));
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
    await tester.pumpWidget(QuranConnectApp(api: api, learningApi: _FakeLearningApi()));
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
    expect(find.text('Not connected yet'), findsOneWidget);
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
    await tester.pumpWidget(QuranConnectApp(api: api, learningApi: _FakeLearningApi()));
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
    await tester.pumpWidget(QuranConnectApp(api: api, learningApi: learning));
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
    await tester.pumpWidget(QuranConnectApp(api: api, learningApi: _FakeLearningApi()));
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
    await tester.pumpWidget(QuranConnectApp(api: auth, learningApi: learning));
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
    await tester.pumpWidget(QuranConnectApp(api: auth, learningApi: learning));
    await _openRequestProposals(tester);
    expect(find.byKey(const Key('proposal-verification-required')), findsOneWidget);
    expect(find.byKey(const Key('proposal-create')), findsNothing);
  });

  testWidgets('Student reviews received proposals without award or submit controls', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final learning = _FakeLearningApi()..requests.add(_proposalJob());
    learning.proposals.add(Proposal(
      id: 101, jobId: 7, jobTitle: 'Learn Tajweed', jobStatus: 'Open',
      scholarName: 'Test Scholar', hourlyRate: '12.50',
      proposalText: 'I teach beginner Tajweed.', availability: 'Weekday evenings',
      status: 'Pending', createdAt: DateTime(2026, 12, 19),
    ));
    await tester.pumpWidget(QuranConnectApp(api: _FakeAuthApi(), learningApi: learning));
    await _openRequestProposals(tester);
    expect(find.text('Received proposals'), findsOneWidget);
    expect(find.text('Test Scholar'), findsOneWidget);
    expect(find.text('12.50 USD / hour'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.byKey(const Key('proposal-create')), findsNothing);
    expect(find.text('Award proposal'), findsNothing);
  });

  testWidgets('Proposal form validates the hourly rate before submission', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = _FakeAuthApi(currentAccount: _approvedScholar);
    final learning = _FakeLearningApi()..requests.add(_proposalJob());
    await tester.pumpWidget(QuranConnectApp(api: auth, learningApi: learning));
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
    await tester.pumpWidget(QuranConnectApp(api: auth, learningApi: learning));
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
    await tester.pumpWidget(QuranConnectApp(api: _FakeAuthApi(), learningApi: learning));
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
    await tester.pumpWidget(QuranConnectApp(api: _FakeAuthApi(), learningApi: learning));
    await _enterSignIn(tester);
    expect(find.byKey(const Key('notifications-unread-count')), findsNothing);
    learning.notifications.add(_proposalAlert());
    await _tapVisible(tester, 'nav-requests');
    expect(find.byKey(const Key('notifications-unread-count')), findsOneWidget);
  });

  testWidgets('Empty student inbox can be refreshed', (tester) async {
    final learning = _FakeLearningApi();
    await tester.pumpWidget(QuranConnectApp(api: _FakeAuthApi(), learningApi: learning));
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
    await tester.pumpWidget(QuranConnectApp(api: _FakeAuthApi(), learningApi: learning));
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
    await tester.pumpWidget(QuranConnectApp(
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
      await tester.pumpWidget(MaterialApp(home: AccountScreen(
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
