import 'package:material_ui/material_ui.dart';

import '../ai_tutor/ai_tutor_api.dart';
import '../auth/auth_api.dart';
import '../theme.dart';

class AiTutorScreen extends StatefulWidget {
  const AiTutorScreen({
    super.key,
    required this.api,
    required this.token,
    required this.onUnauthorized,
  });

  final AiTutorApi api;
  final String token;
  final VoidCallback onUnauthorized;

  @override
  State<AiTutorScreen> createState() => _AiTutorScreenState();
}

class _TutorTurn {
  _TutorTurn(this.question);

  final String question;
  final anchor = GlobalKey();
  TutorAnswer? response;
  String? error;
}

class _AiTutorScreenState extends State<AiTutorScreen> {
  final _question = TextEditingController();
  final _turns = <_TutorTurn>[];
  _TutorTurn? _pending;
  String? _validation;
  bool _sessionExpired = false;

  bool get _busy => _pending != null;

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  void _showTurn(_TutorTurn turn) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = turn.anchor.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target, alignment: 0.05,
          duration: const Duration(milliseconds: 200));
      }
    });
  }

  Future<void> _submit() async {
    if (_busy || _sessionExpired) return;
    final question = _question.text.trim();
    if (question.length < 3 || question.length > 500) {
      setState(() => _validation = 'Enter a question between 3 and 500 characters.');
      return;
    }
    FocusScope.of(context).unfocus();
    final turn = _TutorTurn(question);
    setState(() {
      _validation = null;
      _question.clear();
      _turns.add(turn);
      // Bound the in-memory history; no questions are written to disk.
      if (_turns.length > 30) _turns.removeAt(0);
    });
    await _ask(turn);
  }

  Future<void> _ask(_TutorTurn turn) async {
    if (_busy || _sessionExpired) return;
    setState(() {
      _pending = turn;
      turn.error = null;
    });
    _showTurn(turn);
    try {
      final result = await widget.api.ask(widget.token, turn.question);
      if (!mounted) return;
      setState(() => turn.response = result);
    } on AuthException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        setState(() {
          _sessionExpired = true;
          _turns.clear();
          _question.clear();
        });
        widget.onUnauthorized();
      } else {
        setState(() {
          turn.error = error.statusCode == 503
              ? 'The AI Quran Tutor is currently unavailable. Try again later.'
              : error.message;
        });
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  void _clear() {
    if (_busy || _sessionExpired) return;
    setState(() {
      _turns.clear();
      _validation = null;
      _question.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Quran Tutor'),
        actions: [
          IconButton(
            key: const Key('tutor-clear'),
            tooltip: 'Clear conversation',
            onPressed: _busy || _turns.isEmpty ? null : _clear,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                key: const Key('tutor-chat'),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_turns.isEmpty) _welcome(),
                    for (final turn in _turns) ...[
                      _turn(turn),
                      const SizedBox(height: 20),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Ask a complete question. Each question is independent. '
                    'Do not share private information.',
                    style: TextStyle(color: quranMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('tutor-question'),
                          controller: _question,
                          enabled: !_busy && !_sessionExpired,
                          maxLength: 500,
                          minLines: 1,
                          maxLines: 3,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _submit(),
                          onChanged: (_) {
                            if (_validation != null) {
                              setState(() => _validation = null);
                            }
                          },
                          decoration: InputDecoration(
                            hintText: 'Ask about the Quran or Hadith',
                            errorText: _validation,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        key: const Key('tutor-send'),
                        onPressed: _busy || _sessionExpired ? null : _submit,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(52, 54),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                        child: const Icon(Icons.send, semanticLabel: 'Send question'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _welcome() {
    const suggestions = [
      'What does the Quran teach about patience?',
      'What does Islam teach about gratitude?',
      'What does the Quran say about kindness?',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: quranTint,
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.menu_book_outlined, color: quranBlue, size: 34),
              SizedBox(height: 12),
              Text('Explore Quranic knowledge',
                style: TextStyle(color: quranInk, fontSize: 23, fontWeight: FontWeight.bold)),
              SizedBox(height: 8),
              Text('Ask a question and read the supporting Quran and Hadith sources.',
                style: TextStyle(color: quranMuted, height: 1.45)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'AI-generated educational guidance, not a fatwa. Always check the sources.',
          style: TextStyle(color: quranMuted, fontSize: 13, height: 1.4),
        ),
        const SizedBox(height: 20),
        const Text('Try a question',
          style: TextStyle(color: quranInk, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (var i = 0; i < suggestions.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton(
              key: Key('tutor-suggestion-$i'),
              onPressed: _busy || _sessionExpired ? null : () {
                _question.text = suggestions[i];
                _validation = null;
                _submit();
              },
              child: Text(suggestions[i], textAlign: TextAlign.center),
            ),
          ),
      ],
    );
  }

  Widget _turn(_TutorTurn turn) {
    final result = turn.response;
    final error = turn.error;
    return Column(
      key: turn.anchor,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: quranBlue,
              borderRadius: BorderRadius.circular(16),
            ),
            child: SelectableText(turn.question,
              style: const TextStyle(color: Colors.white, height: 1.4)),
          ),
        ),
        const SizedBox(height: 14),
        const Row(
          children: [
            Icon(Icons.menu_book_outlined, color: quranBlue, size: 20),
            SizedBox(width: 8),
            Text('QuranConnect tutor', style: TextStyle(
              color: quranInk, fontWeight: FontWeight.w700,
            )),
          ],
        ),
        const SizedBox(height: 8),
        if (_pending == turn)
          const Row(
            key: Key('tutor-loading'),
            children: [
              SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 12),
              Expanded(child: Text('Looking for relevant sources…', style: TextStyle(color: quranMuted))),
            ],
          ),
        if (error != null) ...[
          Text(error, key: const Key('tutor-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: 8),
          if (identical(_turns.last, turn))
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                key: const Key('tutor-retry'),
                onPressed: _busy ? null : () => _ask(turn),
                child: const Text('Retry question'),
              ),
            ),
        ],
        if (result != null) _TutorAnswerCard(answer: result),
      ],
    );
  }
}

class _TutorAnswerCard extends StatelessWidget {
  const _TutorAnswerCard({required this.answer});

  final TutorAnswer answer;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFDCE7EA)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!answer.answered)
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text('No sufficient references', style: TextStyle(
                color: quranInk, fontWeight: FontWeight.w700,
              )),
            ),
          SelectableText(answer.answer, style: const TextStyle(
            color: quranInk, height: 1.5, fontSize: 15,
          )),
          if (answer.references.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('References', style: TextStyle(
              color: quranInk, fontWeight: FontWeight.w700, fontSize: 16,
            )),
            const SizedBox(height: 6),
            for (final reference in answer.references)
              _SourceTile(reference: reference),
          ],
          const SizedBox(height: 12),
          Text(answer.disclaimer, style: const TextStyle(
            color: quranMuted, fontSize: 12, height: 1.4,
          )),
        ],
      ),
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({required this.reference});

  final TutorReference reference;

  @override
  Widget build(BuildContext context) {
    final showArabic = reference.arabic.isNotEmpty &&
        !reference.excerpt.contains(reference.arabic);
    return ExpansionTile(
      key: ValueKey('tutor-reference-${reference.id}'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 12),
      title: Text(reference.label, style: const TextStyle(
        color: quranBlue, fontWeight: FontWeight.w600, fontSize: 14,
      )),
      subtitle: reference.grade == null ? null : Text('Reported grade: ${reference.grade}'),
      children: [
        if (showArabic)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SelectableText(reference.arabic, textDirection: TextDirection.rtl,
              style: const TextStyle(color: quranInk, fontSize: 18, height: 1.6)),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: SelectableText(reference.excerpt, style: const TextStyle(
            color: quranInk, height: 1.5,
          )),
        ),
      ],
    );
  }
}
