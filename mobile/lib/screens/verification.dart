import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../theme.dart';
import '../verification/document_picker.dart';
import '../verification/verification_api.dart';

class VerificationScreen extends StatefulWidget {
  const VerificationScreen({
    super.key,
    required this.api,
    required this.token,
    required this.onUnauthorized,
    this.picker = pickVerificationDocument,
  });

  final VerificationApi api;
  final String token;
  final VoidCallback onUnauthorized;
  final DocumentPicker picker;

  @override
  State<VerificationScreen> createState() => _VerificationScreenState();
}

class _VerificationScreenState extends State<VerificationScreen> {
  final _form = GlobalKey<FormState>();
  final _qualification = TextEditingController();
  final _institute = TextEditingController();
  final _experience = TextEditingController();
  final _subjects = TextEditingController();
  VerificationStatus? _status;
  VerificationDocument? _certificate;
  VerificationDocument? _identity;
  bool _busy = false;
  bool _picking = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _qualification.dispose();
    _institute.dispose();
    _experience.dispose();
    _subjects.dispose();
    super.dispose();
  }

  void _apply(VerificationStatus status) {
    setState(() {
      _status = status;
      _qualification.text = status.qualification;
      _institute.text = status.institute;
      _experience.text = status.experience?.toString() ?? '';
      _subjects.text = status.subjects;
      _certificate = null;
      _identity = null;
      _error = null;
    });
  }

  void _handle(AuthException error) {
    if (!mounted) return;
    if (error.statusCode == 401) {
      widget.onUnauthorized();
    } else {
      setState(() => _error = error.message);
    }
  }

  Future<void> _load() async {
    if (_busy || _picking) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await widget.api.getStatus(widget.token);
      if (!mounted) return;
      if (_status?.canSubmit == true && status.canSubmit &&
          _status?.status == status.status) {
        setState(() => _status = status);
      } else {
        _apply(status);
      }
    } on AuthException catch (error) {
      _handle(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick(bool certificate) async {
    if (_busy || _picking) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final document = await widget.picker(certificate);
      if (!mounted || document == null) return;
      document.validate(allowPdf: certificate);
      setState(() {
        if (certificate) {
          _certificate = document;
        } else {
          _identity = document;
        }
      });
    } on AuthException catch (error) {
      _handle(error);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _submit() async {
    if (_busy || _picking || _status?.canSubmit != true) return;
    if (!_form.currentState!.validate()) return;
    final certificate = _certificate;
    final identity = _identity;
    if (certificate == null || identity == null) {
      setState(() => _error = 'Select both required documents.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await widget.api.submit(widget.token, VerificationDraft(
        qualification: _qualification.text.trim(),
        institute: _institute.text.trim(),
        experience: int.parse(_experience.text.trim()),
        subjects: _subjects.text.trim(),
        certificate: certificate,
        identityImage: identity,
      ));
      if (mounted) _apply(status);
    } on AuthException catch (error) {
      _handle(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'This field is required.' : null;

  String? _years(String? value) {
    final years = int.tryParse(value?.trim() ?? '');
    return years == null || years < 0 || years > 80
        ? 'Enter a whole number from 0 to 80.' : null;
  }

  Widget _field(String keyName, String label, TextEditingController controller,
      {bool optional = false, bool years = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      key: Key(keyName),
      controller: controller,
      enabled: !_busy && !_picking,
      decoration: InputDecoration(labelText: label),
      maxLength: years ? 2 : 255,
      keyboardType: years ? TextInputType.number : TextInputType.text,
      validator: years ? _years : optional ? null : _required,
    ),
  );

  Widget _document(bool certificate) {
    final doc = certificate ? _certificate : _identity;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(certificate ? 'Qualification certificate' : 'Identity image',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(certificate ? 'PDF, JPEG or PNG · up to 5 MB' :
              'JPEG or PNG · up to 5 MB',
              style: const TextStyle(color: quranMuted)),
            if (doc != null) ...[
              const SizedBox(height: 8),
              Text(doc.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: Key(certificate ? 'verification-certificate' : 'verification-identity'),
              onPressed: _busy || _picking ? null : () => _pick(certificate),
              icon: const Icon(Icons.attach_file),
              label: Text(doc == null ? 'Choose file' : 'Replace file'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusCard(VerificationStatus status) {
    final label = switch (status.status) {
      'pending' => 'Awaiting admin review',
      'approved' => status.verified ? 'Verification approved' : 'Verification unavailable',
      'rejected' => 'Verification rejected',
      _ => 'Verification required',
    };
    final description = switch (status.status) {
      'pending' => 'Your documents have been submitted. You can browse jobs while the admin reviews them.',
      'approved' => status.verified
          ? 'You are verified and can submit proposals to student requests.'
          : 'Contact the administrator to confirm your verification.',
      'rejected' => 'Review the feedback, correct your details and select both documents again.',
      _ => 'Submit your qualifications and documents before applying to student requests.',
    };
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: quranTint, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(status.verified ? Icons.check_circle_outline : Icons.info_outline,
            color: quranBlue, size: 30),
          const SizedBox(height: 10),
          Text(label, key: const Key('verification-state'),
            style: const TextStyle(color: quranInk, fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(description, style: const TextStyle(color: quranMuted, height: 1.4)),
          if (status.reviewNote.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Admin feedback', style: TextStyle(fontWeight: FontWeight.w700)),
            Text(status.reviewNote),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scholar verification'),
        actions: [
          IconButton(
            key: const Key('verification-refresh'),
            tooltip: 'Refresh verification status',
            onPressed: _busy || _picking ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: status == null && _busy
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (status != null) ...[
                    _statusCard(status),
                    const SizedBox(height: 20),
                    if (status.canSubmit)
                      Form(
                        key: _form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text('Teaching qualifications',
                              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 12),
                            _field('verification-qualification', 'Higher qualification', _qualification),
                            _field('verification-institute', 'Institute name', _institute),
                            _field('verification-experience', 'Teaching experience (years)', _experience, years: true),
                            _field('verification-subjects', 'Subjects (optional)', _subjects, optional: true),
                            const Text('Required documents',
                              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 8),
                            const Text('Development build: use fabricated test documents only. Do not upload real identity information.'),
                            const SizedBox(height: 10),
                            _document(true),
                            const SizedBox(height: 10),
                            _document(false),
                            const SizedBox(height: 16),
                            FilledButton(
                              key: const Key('verification-submit'),
                              onPressed: _busy || _picking ? null : _submit,
                              child: Text(_busy ? 'Submitting…' : 'Submit for review'),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      const Text('Submission details',
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 12),
                      Text('Qualification: ${status.qualification}'),
                      Text('Institute: ${status.institute}'),
                      Text('Teaching experience: ${status.experience ?? 'Not recorded'} years'),
                      if (status.subjects.isNotEmpty) Text('Subjects: ${status.subjects}'),
                      const SizedBox(height: 12),
                      Text(status.hasCertificate ? 'Certificate received' : 'Certificate not available'),
                      Text(status.hasIdentityImage ? 'Identity image received' : 'Identity image not available'),
                      const SizedBox(height: 16),
                      OutlinedButton(
                        onPressed: _busy ? null : _load,
                        child: const Text('Refresh status'),
                      ),
                    ],
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, key: const Key('verification-error'),
                      style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    if (status == null)
                      OutlinedButton(onPressed: _busy ? null : _load, child: const Text('Try again')),
                  ],
                ],
              ),
      ),
    );
  }
}
