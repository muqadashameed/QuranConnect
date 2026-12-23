import 'package:material_ui/material_ui.dart';

import '../ai_tutor/ai_tutor_api.dart';
import '../recitation/recitation_api.dart';
import '../scheduling/scheduling_api.dart';
import '../recitation/recitation_progress_api.dart';
import '../auth/auth_api.dart';
import '../learning/learning_api.dart';
import '../messaging/messaging_api.dart';
import '../reviews/review_api.dart';
import '../scholars/scholar_api.dart';
import 'ai_tutor.dart';
import 'recitation.dart';
import 'recitation_progress.dart';
import 'scholars.dart';
import 'reviews.dart';
import 'messaging.dart';
import 'lesson_completion.dart';
import '../theme.dart';
import '../verification/verification_api.dart';
import '../wallet/wallet_api.dart';
import 'wallet.dart';
import 'verification.dart';
import 'dashboard.dart';
import 'learning_requests.dart';
import 'proposals.dart';
import 'notifications.dart';
import 'scheduling.dart';

/// Signed-in navigation for both student and scholar roles.
class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.api,
    required this.learningApi,
    required this.session,
    required this.signedOutBuilder,
    this.verificationApi = const DjangoVerificationApi(),
    this.walletApi = const DjangoWalletApi(),
    this.messagingApi = const DjangoMessagingApi(),
    this.reviewApi = const DjangoReviewApi(),
    this.scholarApi = const DjangoScholarApi(),
    this.aiTutorApi = const DjangoAiTutorApi(),
    this.recitationApi = const DjangoRecitationApi(),
    this.schedulingApi = const DjangoSchedulingApi(),
  });

  final AuthApi api;
  final LearningApi learningApi;
  final AuthSession session;
  final WidgetBuilder signedOutBuilder;
  final VerificationApi verificationApi;
  final WalletApi walletApi;
  final MessagingApi messagingApi;
  final ReviewApi reviewApi;
  final ScholarApi scholarApi;
  final AiTutorApi aiTutorApi;
  final RecitationApi recitationApi;
  final SchedulingApi schedulingApi;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> with WidgetsBindingObserver {
  late Account _account;
  bool _busy = false;
  int _selectedTab = 0;
  String? _error;
  int _unreadNotifications = 0;
  int _notificationRefreshVersion = 0;
  bool _leaving = false;
  final _walletDeposits = WalletDepositSession();
  final _messageSends = MessageSendSession();
  int _unreadMessages = 0;
  int _messageRefreshVersion = 0;
  String _progressTimezone = 'UTC';
  SchedulingRequest? _upcomingLesson;
  bool _upcomingKnown = false;
  int _scheduleRefreshVersion = 0;

  @override
  void initState() {
    super.initState();
    _account = widget.session.account;
    WidgetsBinding.instance.addObserver(this);
    _refreshNotifications();
    _refreshMessageBadge();
    _refreshUpcomingLesson();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshNotifications();
      _refreshMessageBadge();
      _refreshUpcomingLesson();
    }
  }

  void _leave() {
    if (!mounted || _leaving) return;
    _leaving = true;
    _notificationRefreshVersion++;
    _messageRefreshVersion++;
    _scheduleRefreshVersion++;
    Navigator.of(context).pushAndRemoveUntil<void>(
      MaterialPageRoute(builder: widget.signedOutBuilder),
      (_) => false,
    );
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final account = await widget.api.me(widget.session.token);
      if (mounted) setState(() => _account = account);
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        _leave();
      } else {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.logout(widget.session.token);
      if (mounted) _leave();
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        _leave();
      } else {
        setState(() => _error = 'Could not revoke your session. Try signing out again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _selectTab(int index) {
    if (index != _selectedTab) setState(() => _selectedTab = index);
    _refreshNotifications();
    if (index != 2) _refreshMessageBadge();
    if (index == 0) _refreshUpcomingLesson();
  }

  Future<void> _refreshNotifications() async {
    if (_leaving) return;
    final version = ++_notificationRefreshVersion;
    try {
      final inbox = await widget.learningApi.listNotifications(widget.session.token);
      if (mounted && !_leaving && version == _notificationRefreshVersion) {
        setState(() => _unreadNotifications = inbox.unreadCount);
      }
    } on AuthException catch (error) {
      if (mounted && !_leaving && version == _notificationRefreshVersion &&
          error.statusCode == 401) {
        _leave();
      }
      // A missed badge refresh must not block account navigation. The
      // inbox itself displays network errors and supports retry.
    }
  }

  Future<void> _refreshMessageBadge() async {
    if (_leaving) return;
    final version = ++_messageRefreshVersion;
    try {
      final page = await widget.messagingApi.listConversations(widget.session.token);
      if (mounted && !_leaving && version == _messageRefreshVersion) {
        setState(() => _unreadMessages = page.unreadCount);
      }
    } on AuthException catch (error) {
      if (mounted && !_leaving && version == _messageRefreshVersion && error.statusCode == 401) {
        _leave();
      }
    }
  }

  void _updateUnreadMessages(int count) {
    if (!mounted || _leaving) return;
    _messageRefreshVersion++;
    setState(() => _unreadMessages = count);
  }

  Future<void> _openReview(int requestId) async {
    if (_leaving) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => LessonReviewScreen(
      api: widget.reviewApi, token: widget.session.token, requestId: requestId,
      scholar: _account.role == 'tutor', onUnauthorized: _leave,
    )));
    if (mounted && !_leaving) await _refreshNotifications();
  }

  Future<void> _openReceivedReviews() async {
    if (_leaving || _account.role != 'tutor') return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => ReceivedReviewsScreen(
      api: widget.reviewApi, token: widget.session.token, onUnauthorized: _leave,
    )));
  }

  Future<void> _openCompletion(int requestId) async {
    if (_leaving) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => LessonCompletionScreen(
      api: widget.learningApi, token: widget.session.token, requestId: requestId,
      scholar: _account.role == 'tutor', onUnauthorized: _leave,
      onReview: _openReview,
    )));
    if (mounted && !_leaving) {
      await _refreshNotifications();
      await _refreshUpcomingLesson();
    }
  }

  Future<void> _refreshUpcomingLesson() async {
    if (_leaving) return;
    final version = ++_scheduleRefreshVersion;
    final now = DateTime.now();
    try {
      final result = await widget.schedulingApi.listLessons(widget.session.token,
        startsAt: now, endsAt: now.add(const Duration(days: 90)), status: 'scheduled');
      if (!mounted || _leaving || version != _scheduleRefreshVersion) return;
      final upcoming = result.items.where((request) =>
        request.status == 'Awarded' && request.schedule?.status == 'scheduled' &&
        request.schedule!.time.endsAt.isAfter(now)).toList()
        ..sort((a, b) => a.schedule!.time.startsAt.compareTo(b.schedule!.time.startsAt));
      setState(() {
        _upcomingLesson = upcoming.isEmpty ? null : upcoming.first;
        // A filtered page may also contain old lessons with a proposed change.
        // Do not claim there are no lessons when later pages have not loaded.
        _upcomingKnown = upcoming.isNotEmpty || !result.hasNext;
      });
    } on AuthException catch (error) {
      if (!mounted || _leaving || version != _scheduleRefreshVersion) return;
      if (error.statusCode == 401) {
        _leave();
      } else {
        setState(() { _upcomingKnown = false; _upcomingLesson = null; });
      }
    }
  }

  String _calendarDescription(BuildContext context) {
    final lesson = _upcomingLesson;
    if (lesson != null && lesson.schedule!.time.endsAt.isAfter(DateTime.now())) {
      return '${lesson.title} · ${lessonTimeLabel(context, lesson.schedule!.time)}';
    }
    return _upcomingKnown && lesson == null
        ? 'No upcoming confirmed lessons. Arrange a time.'
        : 'View your upcoming lessons and arrange times.';
  }

  Future<void> _openCalendar({bool initialRequests = false}) async {
    if (_leaving) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => LessonCalendarScreen(
      api: widget.schedulingApi, token: widget.session.token, scholar: _account.role == 'tutor',
      requiresVerification: _account.requiresVerification, onUnauthorized: _leave,
      initialRequests: initialRequests,
    )));
    if (mounted && !_leaving) {
      await _refreshUpcomingLesson();
      await _refreshNotifications();
    }
  }

  Future<void> _openLessonSchedule(int requestId) async {
    if (_leaving) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => LessonScheduleScreen(
      api: widget.schedulingApi, token: widget.session.token, requestId: requestId,
      scholar: _account.role == 'tutor', requiresVerification: _account.requiresVerification,
      onUnauthorized: _leave,
    )));
    if (mounted && !_leaving) {
      await _refreshUpcomingLesson();
      await _refreshNotifications();
    }
  }

  Future<void> _openConversation(int id) async {
    if (_leaving) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => ChatScreen(
        api: widget.messagingApi, token: widget.session.token,
        conversationId: id, sends: _messageSends, onUnauthorized: _leave,
        onRead: () { _refreshNotifications(); _refreshMessageBadge(); },
        onCompletion: _openCompletion,
      )),
    );
    if (mounted && !_leaving) {
      await _refreshNotifications();
      await _refreshMessageBadge();
    }
  }

  Widget _messagesIcon(bool selected) => Stack(
    clipBehavior: Clip.none,
    children: [
      Icon(selected ? Icons.chat_bubble : Icons.chat_bubble_outline,
        color: selected ? quranBlue : null),
      if (_unreadMessages > 0)
        Positioned(top: -7, right: -10,
          child: Container(
            key: Key(selected ? 'messages-unread-selected' : 'messages-unread-count'),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(color: quranBlue, borderRadius: BorderRadius.circular(10)),
            child: Text(_unreadMessages > 99 ? '99+' : '$_unreadMessages',
              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
          )),
    ],
  );

  Future<void> _openNotifications() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => NotificationsScreen(
        api: widget.learningApi,
        token: widget.session.token,
        onUnauthorized: _leave,
        onVerification: _account.role == 'tutor' ? _openVerification : null,
        onConversation: _openConversation,
        onCompletion: _openCompletion,
        onReview: _openReview,
        onSchedule: () => _openCalendar(initialRequests: true),
        onLessonSchedule: _openLessonSchedule,
      )),
    );
    if (mounted) await _refreshNotifications();
  }

  Widget _notificationsButton() => IconButton(
    key: const Key('notifications-button'),
    tooltip: _unreadNotifications == 0
        ? 'Notifications' : 'Notifications, $_unreadNotifications unread',
    onPressed: _openNotifications,
    icon: Stack(
      clipBehavior: Clip.none,
      children: [
        const Icon(Icons.notifications_none_outlined, color: quranInk),
        if (_unreadNotifications > 0)
          Positioned(
            top: -6,
            right: -8,
            child: Container(
              key: const Key('notifications-unread-count'),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              constraints: const BoxConstraints(minWidth: 17, minHeight: 16),
              decoration: BoxDecoration(color: quranBlue, borderRadius: BorderRadius.circular(10)),
              child: Text(_unreadNotifications > 99 ? '99+' : '$_unreadNotifications',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
            ),
          ),
      ],
    ),
  );

  Future<void> _openVerification() async {
    if (_leaving || _account.role != 'tutor') return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => VerificationScreen(
        api: widget.verificationApi,
        token: widget.session.token,
        onUnauthorized: _leave,
      )),
    );
    if (mounted && !_leaving) {
      await _refresh();
      await _refreshNotifications();
    }
  }

  void _openWallet() {
    if (_leaving) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => WalletScreen(
        api: widget.walletApi,
        token: widget.session.token,
        scholar: _account.role == 'tutor',
        deposits: _walletDeposits,
        onUnauthorized: _leave,
      )),
    );
  }

  void _openProposals() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => ProposalsScreen(
        api: widget.learningApi,
        token: widget.session.token,
        scholar: true,
        onUnauthorized: _leave,
        onReview: _openReview,
        onSchedule: _openLessonSchedule,
      )),
    );
  }

  Future<void> _openScholars([int? requestId]) async {
    if (_leaving || _account.role != 'student') return;
    final browseRequests = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ScholarDirectoryScreen(
        api: widget.scholarApi, token: widget.session.token,
        requestId: requestId, onUnauthorized: _leave,
        allowRequestNavigation: requestId == null,
      )),
    );
    if (browseRequests == true && mounted && !_leaving) _selectTab(1);
  }

  void _openAiTutor() {
    if (_leaving || _account.role != 'student') return;
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => AiTutorScreen(
      api: widget.aiTutorApi, token: widget.session.token, onUnauthorized: _leave,
    )));
  }

  void _openRecitation() { _practiceRecitation(); }

  Future<void> _practiceRecitation([RecitationAttempt? attempt]) async {
    if (_leaving || _account.role != 'student') return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => RecitationScreen(
      api: widget.recitationApi, token: widget.session.token, onUnauthorized: _leave,
      practiceAgain: attempt,
    )));
  }

  void _openRecitationProgress() {
    if (_leaving || _account.role != 'student') return;
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => RecitationProgressScreen(
      api: widget.recitationApi, token: widget.session.token, onUnauthorized: _leave,
      onPractice: (attempt) => _practiceRecitation(attempt), initialTimezone: _progressTimezone,
      onTimezoneChanged: (value) { _progressTimezone = value; },
    )));
  }

  void _openModule(String title, String description) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(child: ModulePendingView(
          icon: Icons.construction_outlined,
          description: description,
        )),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scholar = _account.role == 'tutor';
    final title = switch (_selectedTab) {
      1 => scholar ? 'Active jobs' : 'Learning requests',
      2 => 'Messages',
      3 => 'Your profile',
      _ => 'QuranConnect',
    };
    final body = switch (_selectedTab) {
      1 => LearningRequestsScreen(
        api: widget.learningApi,
        token: widget.session.token,
        scholar: scholar,
        requiresVerification: _account.requiresVerification,
        onUnauthorized: _leave,
        onReview: _openReview,
        onSchedule: _openLessonSchedule,
        onRecommendScholars: scholar ? null : (id) => _openScholars(id),
      ),
      2 => ConversationInbox(
        api: widget.messagingApi, token: widget.session.token,
        onUnauthorized: _leave, onUnreadChanged: _updateUnreadMessages,
        onOpenConversation: _openConversation,
      ),
      3 => _profile(scholar),
      _ => scholar
          ? ScholarDashboard(
              account: _account,
              openJobs: () => _selectTab(1),
              openProposals: _openProposals,
              openProfile: () => _selectTab(3),
              openVerification: _openVerification,
              openWallet: _openWallet,
              openReviews: _openReceivedReviews,
              openCalendar: () => _openCalendar(),
              calendarDescription: _calendarDescription(context),
              openModule: _openModule,
            )
          : StudentDashboard(
              account: _account,
              openRequests: () => _selectTab(1),
              openScholars: () => _openScholars(),
              openAiTutor: _openAiTutor,
              openRecitation: _openRecitation,
              openRecitationProgress: _openRecitationProgress,
              openCalendar: () => _openCalendar(),
              calendarDescription: _calendarDescription(context),
              openWallet: _openWallet,
              openModule: _openModule,
            ),
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [_notificationsButton()],
      ),
      body: SafeArea(child: body),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: _selectTab,
        backgroundColor: Colors.white,
        indicatorColor: quranTint,
        destinations: [
          const NavigationDestination(
            key: Key('nav-home'),
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home, color: quranBlue),
            label: 'Home',
          ),
          NavigationDestination(
            key: const Key('nav-requests'),
            icon: Icon(scholar ? Icons.work_outline : Icons.assignment_outlined),
            selectedIcon: Icon(
              scholar ? Icons.work : Icons.assignment,
              color: quranBlue,
            ),
            label: scholar ? 'Jobs' : 'Requests',
          ),
          NavigationDestination(
            key: const Key('nav-messages'),
            icon: _messagesIcon(false),
            selectedIcon: _messagesIcon(true),
            label: 'Messages',
          ),
          const NavigationDestination(
            key: Key('nav-profile'),
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person, color: quranBlue),
            label: 'Profile',
          ),
        ],
      ),
    );
  }

  Widget _profile(bool scholar) {
    final name = '${_account.firstName} ${_account.lastName}'.trim();
    return ListView(
      key: const Key('account-profile'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: quranTint,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: quranBlue,
                child: Icon(
                  scholar ? Icons.menu_book_outlined : Icons.school_outlined,
                  color: Colors.white,
                  size: 28,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.isEmpty ? _account.username : name,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: quranInk,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      scholar ? 'Scholar account' : 'Student account',
                      style: const TextStyle(color: quranMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const Text('Account details', style: TextStyle(
          fontSize: 19, fontWeight: FontWeight.w700, color: quranInk,
        )),
        const SizedBox(height: 16),
        _detail('Username', _account.username),
        const Divider(height: 24),
        _detail('Email address', _account.email),
        if (scholar) ...[
          const SizedBox(height: 24),
          ScholarVerificationStatus(account: _account, onProfile: _openVerification),
        ],
        const SizedBox(height: 24),
        if (_error != null) ...[
          Text(
            _error!,
            key: const Key('account-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 12),
        ],
        if (_busy) const LinearProgressIndicator(),
        OutlinedButton(
          key: const Key('account-refresh'),
          onPressed: _busy ? null : _refresh,
          child: const Text('Refresh account'),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('account-logout'),
          onPressed: _busy ? null : _logout,
          child: const Text('Sign out'),
        ),
      ],
    );
  }

  Widget _detail(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(color: quranMuted, fontSize: 13)),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(color: quranInk, fontSize: 16)),
    ],
  );
}

