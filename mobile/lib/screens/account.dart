import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../theme.dart';

/// A minimal signed-in destination while the full dashboards are developed.
class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.api,
    required this.session,
    required this.signedOutBuilder,
  });

  final AuthApi api;
  final AuthSession session;
  final WidgetBuilder signedOutBuilder;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late Account _account;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _account = widget.session.account;
  }

  void _leave() {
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

  @override
  Widget build(BuildContext context) {
    final scholar = _account.role == 'tutor';
    final name = '${_account.firstName} ${_account.lastName}'.trim();
    return Scaffold(
      appBar: AppBar(title: const Text('QuranConnect')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: quranTint,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(scholar ? Icons.menu_book_outlined : Icons.school_outlined,
                      size: 36, color: quranBlue),
                  const SizedBox(height: 16),
                  Text('Assalamu alaikum, ${name.isEmpty ? _account.username : name}',
                      style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800,
                          color: quranInk)),
                  const SizedBox(height: 8),
                  Text(scholar ? 'Scholar account' : 'Student account',
                      style: const TextStyle(fontSize: 16, color: quranMuted)),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const Text('Your account',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            Text('Username: ${_account.username}'),
            const SizedBox(height: 8),
            Text('Email: ${_account.email}'),
            if (scholar) ...[
              const SizedBox(height: 16),
              Text(_account.requiresVerification
                  ? 'Verification required (${_account.verificationStatus ?? 'unverified'}).'
                  : 'Scholar account verified.'),
            ],
            const SizedBox(height: 24),
            if (_error != null) ...[
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 12),
            ],
            if (_busy) const LinearProgressIndicator(),
            OutlinedButton(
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
        ),
      ),
    );
  }
}
