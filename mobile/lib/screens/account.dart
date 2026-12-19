import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../learning/learning_api.dart';
import '../theme.dart';
import 'dashboard.dart';
import 'learning_requests.dart';
import 'proposals.dart';

/// Signed-in navigation for both student and scholar roles.
class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.api,
    required this.learningApi,
    required this.session,
    required this.signedOutBuilder,
  });

  final AuthApi api;
  final LearningApi learningApi;
  final AuthSession session;
  final WidgetBuilder signedOutBuilder;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late Account _account;
  bool _busy = false;
  int _selectedTab = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _account = widget.session.account;
  }

  void _leave() {
    if (!mounted) return;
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
  }

  void _openProposals() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => ProposalsScreen(
        api: widget.learningApi,
        token: widget.session.token,
        scholar: true,
        onUnauthorized: _leave,
      )),
    );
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
      ),
      2 => const ModulePendingView(
        icon: Icons.chat_bubble_outline,
        description: 'Your conversations will appear here once the messaging API is connected.',
      ),
      3 => _profile(scholar),
      _ => scholar
          ? ScholarDashboard(
              account: _account,
              openJobs: () => _selectTab(1),
              openProposals: _openProposals,
              openProfile: () => _selectTab(3),
              openModule: _openModule,
            )
          : StudentDashboard(
              account: _account,
              openRequests: () => _selectTab(1),
              openModule: _openModule,
            ),
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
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
          const NavigationDestination(
            key: Key('nav-messages'),
            icon: Icon(Icons.chat_bubble_outline),
            selectedIcon: Icon(Icons.chat_bubble, color: quranBlue),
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
          ScholarVerificationStatus(account: _account),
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
