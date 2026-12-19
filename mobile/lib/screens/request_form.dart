import 'package:material_ui/material_ui.dart';

import '../auth/auth_api.dart';
import '../learning/learning_api.dart';
import '../theme.dart';

class RequestFormScreen extends StatefulWidget {
  const RequestFormScreen({
    super.key,
    required this.api,
    required this.token,
    required this.onUnauthorized,
  });

  final LearningApi api;
  final String token;
  final VoidCallback onUnauthorized;

  @override
  State<RequestFormScreen> createState() => _RequestFormScreenState();
}

class _RequestFormScreenState extends State<RequestFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _startTime = TextEditingController();
  final _endTime = TextEditingController();
  final _budgetMin = TextEditingController();
  final _budgetMax = TextEditingController();
  String? _course;
  String? _gender;
  int _step = 0;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _title, _description, _startTime, _endTime, _budgetMin, _budgetMax,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'This field is required' : null;

  int? _minutes(String value) {
    final match = RegExp(r'^([01][0-9]|2[0-3]):([0-5][0-9])$').firstMatch(value.trim());
    if (match == null) return null;
    return int.parse(match[1]!) * 60 + int.parse(match[2]!);
  }

  String? _time(String? value) =>
      value == null || _minutes(value) == null ? 'Enter time as HH:mm (24-hour)' : null;

  String? _end(String? value) {
    final error = _time(value);
    if (error != null) return error;
    final start = _minutes(_startTime.text);
    if (start != null && _minutes(value!)! <= start) {
      return 'End time must be later than start time';
    }
    return null;
  }

  String? _budget(String? value) {
    final amount = value?.trim() ?? '';
    if (!RegExp(r'^[0-9]{1,7}(\.[0-9]{1,2})?$').hasMatch(amount) ||
        (double.tryParse(amount) ?? 0) <= 0) {
      return 'Enter a positive USD amount';
    }
    return null;
  }

  String? _maxBudget(String? value) {
    final error = _budget(value);
    if (error != null) return error;
    final min = double.tryParse(_budgetMin.text.trim());
    if (min != null && double.parse(value!.trim()) < min) {
      return 'Must be at least the minimum budget';
    }
    return null;
  }

  void _next() {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _step = 1;
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.createRequest(widget.token, LearningRequestDraft(
        title: _title.text.trim(),
        course: _course!,
        description: _description.text.trim(),
        preferredGender: _gender!,
        startTime: _startTime.text.trim(),
        endTime: _endTime.text.trim(),
        budgetMin: _budgetMin.text.trim(),
        budgetMax: _budgetMax.text.trim(),
      ));
      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        widget.onUnauthorized();
      } else {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Post a learning request')),
      body: SafeArea(
        child: ListView(
          key: ValueKey('request-step-$_step'),
          padding: const EdgeInsets.all(20),
          children: [
            Text('Step ${_step + 1} of 2', style: const TextStyle(
              color: quranBlue, fontWeight: FontWeight.w700,
            )),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: (_step + 1) / 2),
            const SizedBox(height: 24),
            Text(
              _step == 0 ? 'Tell us what you want to learn' : 'Set your schedule and budget',
              style: const TextStyle(color: quranInk, fontSize: 25, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            Text(
              _step == 0 ? 'Describe your learning goals for prospective scholars.'
                  : 'Enter your preferred times in PKT and budget in USD.',
              style: const TextStyle(color: quranMuted, height: 1.4),
            ),
            const SizedBox(height: 24),
            Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _step == 0 ? _learningDetails() : _logistics(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, key: const Key('learning-form-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 20),
            if (_step == 1) ...[
              OutlinedButton(
                key: const Key('request-previous'),
                onPressed: _busy ? null : () => setState(() {
                  _step = 0;
                  _error = null;
                }),
                child: const Text('Back to learning details'),
              ),
              const SizedBox(height: 10),
            ],
            FilledButton(
              key: Key(_step == 0 ? 'request-next' : 'request-submit'),
              onPressed: _busy ? null : (_step == 0 ? _next : _submit),
              child: _busy
                  ? const SizedBox(width: 22, height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_step == 0 ? 'Continue' : 'Post request'),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _learningDetails() => [
    _field(_title, 'request-title', 'Request title', maxLength: 255),
    DropdownButtonFormField<String>(
      key: const Key('request-course'),
      initialValue: _course,
      decoration: const InputDecoration(labelText: 'Course'),
      isExpanded: true,
      items: learningCourses.entries.map((entry) => DropdownMenuItem(
        value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis),
      )).toList(),
      onChanged: (value) => setState(() => _course = value),
      validator: _required,
    ),
    const SizedBox(height: 16),
    _field(_description, 'request-description', 'Learning goals',
        maxLength: 4000, maxLines: 4),
    DropdownButtonFormField<String>(
      key: const Key('request-gender'),
      initialValue: _gender,
      decoration: const InputDecoration(labelText: 'Preferred scholar gender'),
      isExpanded: true,
      items: const [
        DropdownMenuItem(value: 'Male', child: Text('Male')),
        DropdownMenuItem(value: 'Female', child: Text('Female')),
        DropdownMenuItem(value: 'Any', child: Text('Any')),
      ],
      onChanged: (value) => setState(() => _gender = value),
      validator: _required,
    ),
  ];

  List<Widget> _logistics() => [
    _field(_startTime, 'request-start', 'Start time (HH:mm)',
        hint: '17:00', keyboard: TextInputType.datetime, validator: _time),
    _field(_endTime, 'request-end', 'End time (HH:mm)',
        hint: '18:00', keyboard: TextInputType.datetime, validator: _end),
    _field(_budgetMin, 'request-budget-min', 'Minimum budget (USD)',
        hint: '10.00', keyboard: const TextInputType.numberWithOptions(decimal: true),
        validator: _budget),
    _field(_budgetMax, 'request-budget-max', 'Maximum budget (USD)',
        hint: '20.00', keyboard: const TextInputType.numberWithOptions(decimal: true),
        validator: _maxBudget),
  ];

  Widget _field(
    TextEditingController controller,
    String key,
    String label, {
    String? hint,
    TextInputType? keyboard,
    int? maxLength,
    int maxLines = 1,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      key: Key(key),
      controller: controller,
      decoration: InputDecoration(labelText: label, hintText: hint),
      enabled: !_busy,
      keyboardType: keyboard,
      maxLength: maxLength,
      maxLines: maxLines,
      validator: validator ?? _required,
    ),
  );
}
