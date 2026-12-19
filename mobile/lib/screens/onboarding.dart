import 'package:material_ui/material_ui.dart';

import '../theme.dart';

enum AccountRole {
  student('Student', 'student', Icons.school_outlined,
      'Find tutors and build your Quran learning journey.'),
  tutor('Scholar', 'tutor', Icons.menu_book_outlined,
      'Share your knowledge with learners around the world.');

  const AccountRole(this.label, this.apiValue, this.icon, this.description);

  final String label;
  final String apiValue;
  final IconData icon;
  final String description;
}

void _open(BuildContext context, Widget screen) {
  Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => screen),
  );
}

class _PageFrame extends StatelessWidget {
  const _PageFrame({required this.children, this.title});

  final List<Widget> children;
  final String? title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: title == null ? null : AppBar(title: Text(title!)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return _PageFrame(
      children: [
        const SizedBox(height: 12),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.menu_book_rounded, size: 27, color: quranBlue),
            SizedBox(width: 9),
            Text(
              'QuranConnect',
              style: TextStyle(
                color: quranBlue,
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.6,
              ),
            ),
          ],
        ),
        const SizedBox(height: 34),
        Container(
          height: 190,
          decoration: BoxDecoration(
            color: quranTint,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Center(
            child: Container(
              width: 112,
              height: 112,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(34),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x16007D9E),
                    blurRadius: 24,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: const Icon(
                Icons.menu_book_rounded,
                color: quranBlue,
                size: 64,
                semanticLabel: 'Open book',
              ),
            ),
          ),
        ),
        const SizedBox(height: 30),
        const Text(
          'Find, Learn, Connect',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: quranInk,
            fontSize: 30,
            fontWeight: FontWeight.w800,
            height: 1.15,
            letterSpacing: -0.9,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Connect with Quran scholars, practice your recitation, and learn at your own pace.',
          textAlign: TextAlign.center,
          style: TextStyle(color: quranMuted, fontSize: 16, height: 1.5),
        ),
        const SizedBox(height: 32),
        FilledButton(
          key: const Key('welcome-create'),
          onPressed: () => _open(context, const RoleSelectionScreen()),
          child: const Text('Create an account'),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          key: const Key('welcome-signin'),
          onPressed: () => _open(context, const AuthScreen()),
          child: const Text('Sign in'),
        ),
      ],
    );
  }
}

class RoleSelectionScreen extends StatefulWidget {
  const RoleSelectionScreen({super.key});

  @override
  State<RoleSelectionScreen> createState() => _RoleSelectionScreenState();
}

class _RoleSelectionScreenState extends State<RoleSelectionScreen> {
  AccountRole? _selected;

  @override
  Widget build(BuildContext context) {
    return _PageFrame(
      title: 'Join QuranConnect',
      children: [
        const SizedBox(height: 12),
        const Text(
          'How would you like to join?',
          style: TextStyle(
            color: quranInk,
            fontSize: 28,
            fontWeight: FontWeight.w800,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Choose your role to get the right experience.',
          style: TextStyle(color: quranMuted, fontSize: 16, height: 1.5),
        ),
        const SizedBox(height: 28),
        for (final role in AccountRole.values) ...[
          _RoleOption(
            role: role,
            selected: _selected == role,
            onTap: () => setState(() => _selected = role),
          ),
          const SizedBox(height: 14),
        ],
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('role-continue'),
          onPressed: _selected == null
              ? null
              : () => _open(context, AuthScreen(role: _selected!)),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _RoleOption extends StatelessWidget {
  const _RoleOption({
    required this.role,
    required this.selected,
    required this.onTap,
  });

  final AccountRole role;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        key: ValueKey('role-${role.apiValue}'),
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          backgroundColor: selected ? quranTint : Colors.white,
          padding: const EdgeInsets.all(16),
          side: BorderSide(
            color: selected ? quranBlue : const Color(0xFFC9D9DE),
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: selected ? Colors.white : quranTint,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(role.icon, color: quranBlue, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    role.label,
                    style: const TextStyle(
                      color: quranInk,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    role.description,
                    style: const TextStyle(
                      color: quranMuted,
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected ? Icons.check_circle : Icons.radio_button_unchecked,
              color: quranBlue,
            ),
          ],
        ),
      ),
    );
  }
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.role});

  // A null role means sign-in. Registration always has a selected role.
  final AccountRole? role;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  bool _hidePassword = true;
  bool _hideConfirmation = true;

  bool get _register => widget.role != null;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'This field is required' : null;

  String? _email(String? value) {
    if (_required(value) != null) return 'Enter your email address';
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value!.trim())) {
      return 'Enter a valid email address';
    }
    return null;
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return 'Enter your password';
    if (_register && value.length < 8) return 'Use at least 8 characters';
    return null;
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Preview validated. Account services are not connected yet.'),
      ),
    );
  }

  Widget _field({
    required String label,
    required String keyName,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        key: Key(keyName),
        decoration: InputDecoration(labelText: label),
        keyboardType: keyboardType,
        textInputAction: TextInputAction.next,
        validator: validator ?? _required,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final roleName = widget.role?.label.toLowerCase();
    return _PageFrame(
      title: _register ? 'Create account' : 'Sign in',
      children: [
        const SizedBox(height: 8),
        Text(
          _register ? 'Create your $roleName account' : 'Welcome back',
          style: const TextStyle(
            color: quranInk,
            fontSize: 29,
            fontWeight: FontWeight.w800,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'UI preview only. Use test information; nothing is sent or saved.',
          style: TextStyle(color: quranMuted, fontSize: 14, height: 1.45),
        ),
        const SizedBox(height: 24),
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_register) ...[
                _field(label: 'First name', keyName: 'first-name'),
                _field(label: 'Last name', keyName: 'last-name'),
              ],
              _field(label: 'Username', keyName: 'username'),
              if (_register) ...[
                _field(
                  label: 'Email address',
                  keyName: 'email',
                  keyboardType: TextInputType.emailAddress,
                  validator: _email,
                ),
                DropdownButtonFormField<String>(
                  key: const Key('gender'),
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Gender'),
                  items: const [
                    DropdownMenuItem(value: 'male', child: Text('Male')),
                    DropdownMenuItem(value: 'female', child: Text('Female')),
                    DropdownMenuItem(value: 'other', child: Text('Other')),
                  ],
                  onChanged: (_) {},
                  validator: _required,
                ),
                const SizedBox(height: 16),
              ],
              TextFormField(
                key: const Key('password'),
                controller: _password,
                obscureText: _hidePassword,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Password',
                  suffixIcon: IconButton(
                    tooltip: _hidePassword ? 'Show password' : 'Hide password',
                    onPressed: () =>
                        setState(() => _hidePassword = !_hidePassword),
                    icon: Icon(
                      _hidePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
                validator: _validatePassword,
              ),
              if (_register) ...[
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('confirm-password'),
                  obscureText: _hideConfirmation,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Confirm password',
                    suffixIcon: IconButton(
                      tooltip: _hideConfirmation
                          ? 'Show confirmation'
                          : 'Hide confirmation',
                      onPressed: () =>
                          setState(() => _hideConfirmation = !_hideConfirmation),
                      icon: Icon(
                        _hideConfirmation ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                  validator: (value) =>
                      value == null || value.isEmpty
                          ? 'Confirm your password'
                          : value != _password.text
                              ? 'Passwords do not match'
                              : null,
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                key: const Key('auth-submit'),
                onPressed: _submit,
                child: Text(_register ? 'Create account' : 'Sign in'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
