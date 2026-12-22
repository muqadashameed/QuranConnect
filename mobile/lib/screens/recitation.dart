import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/json_api_client.dart';
import '../recitation/recitation_api.dart';
import '../recitation/recitation_audio.dart';
import '../recitation/recitation_reference.dart';
import '../recitation/recitation_progress_api.dart';
import '../theme.dart';

class RecitationScreen extends StatefulWidget {
  const RecitationScreen({super.key, required this.api, required this.token,
    required this.onUnauthorized, this.audio, this.practiceAgain});

  final RecitationApi api;
  final String token;
  final VoidCallback onUnauthorized;
  final RecitationAudio? audio;
  final RecitationAttempt? practiceAgain;

  @override
  State<RecitationScreen> createState() => _RecitationScreenState();
}

class _RecitationScreenState extends State<RecitationScreen> with WidgetsBindingObserver {
  final _surah = TextEditingController(text: '1');
  final _ayah = TextEditingController(text: '1');
  final _feedbackKey = GlobalKey();
  final _detectionKey = GlobalKey();
  final _manualKey = GlobalKey();
  late final RecitationAudio _audio;
  Timer? _timer;
  RecitationVerse? _verse;
  RecitationResult? _result;
  RecitationDetection? _detection;
  bool _manual = false;
  Uint8List? _bytes;
  String? _error;
  String? _savedHistoryToken, _historyErrorToken, _historyError;
  int _seconds = 0;
  int? _referenceAyah;
  bool _recording = false, _playing = false, _consent = false;
  bool _imported = false;
  RecitationFormat _format = RecitationFormat.wav;
  bool _busy = false, _expired = false, _background = false;
  static const _limit = 55;

  @override
  void initState() {
    super.initState();
    _audio = widget.audio ?? DeviceRecitationAudio();
    final attempt = widget.practiceAgain;
    if (attempt != null && !attempt.isPassage) {
      _surah.text = '${attempt.surah}';
      _ayah.text = '${attempt.ayah}';
      _manual = true;
    }
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _surah.dispose();
    _ayah.dispose();
    _bytes = null;
    _detection = null;
    unawaited(_audio.dispose().catchError((Object _) {}));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _background = false;
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _background = true;
      if (_recording && !_busy) {
        unawaited(_discard(interrupted: true));
      } else if (_playing && !_busy) {
        unawaited(_togglePlayback());
      }
    }
  }

  bool get _locked => _busy || _expired;
  void _begin() => setState(() { _busy = true; _error = null; });
  void _finish() {
    if (mounted) setState(() => _busy = false);
  }

  void _handleError(Object error, String fallback) {
    if (!mounted) return;
    if (error is AuthException && error.statusCode == 401) {
      _timer?.cancel();
      setState(() {
        _expired = true;
        _recording = false;
        _playing = false;
        _referenceAyah = null;
        _bytes = null;
        _result = null;
        _detection = null;
        _verse = null;
        _consent = false;
      });
      unawaited(_audio.discard().catchError((Object _) {}));
      widget.onUnauthorized();
      return;
    }
    setState(() => _error = error is AuthException ? error.message : fallback);
  }

  void _scrollTo(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = key.currentContext;
      if (mounted && target != null) {
        unawaited(Scrollable.ensureVisible(target,
          alignment: 0.05, duration: const Duration(milliseconds: 250)));
      }
    });
  }

  void _chooseMode(bool manual) {
    if (_locked || _recording || _playing) return;
    setState(() {
      _manual = manual;
      _verse = null;
      _result = null;
      _consent = false;
      _error = null;
    });
    if (manual) {
      _scrollTo(_manualKey);
    } else if (_detection != null) {
      _scrollTo(_detectionKey);
    }
  }

  void _redetect() {
    if (_locked || _playing || _recording) return;
    setState(() {
      _manual = false;
      _verse = null;
      _detection = null;
      _result = null;
      _consent = false;
      _error = null;
    });
  }

  Future<void> _loadVerse() async {
    if (_locked || !_manual || _verse != null) return;
    final surah = int.tryParse(_surah.text.trim());
    final ayah = int.tryParse(_ayah.text.trim());
    if (surah == null || surah < 1 || surah > 114 ||
        ayah == null || ayah < 1 || ayah > 286) {
      setState(() => _error = 'Enter a surah from 1–114 and an ayah from 1–286.');
      return;
    }
    FocusScope.of(context).unfocus();
    _begin();
    try {
      final verse = await widget.api.getVerse(widget.token, surah, ayah);
      if (mounted) setState(() => _verse = verse);
    } catch (error) {
      if (error is AuthException && error.statusCode == 404 && mounted) {
        setState(() => _error = 'That ayah was not found. Check the surah and ayah numbers.');
      } else {
        _handleError(error, 'Could not load the selected verse.');
      }
    } finally {
      _finish();
    }
  }

  Future<void> _start() async {
    if (_locked || _recording || _playing || (_manual && _verse == null)) return;
    _begin();
    setState(() {
      _bytes = null; _result = null; _detection = null;
      _consent = false; _seconds = 0; _imported = false; _format = RecitationFormat.wav;
      if (!_manual) _verse = null;
    });
    try {
      await _audio.start();
      if (!mounted) return;
      if (_background) {
        await _audio.discard();
        if (mounted) setState(() => _error = 'Recording interrupted. Please try again.');
        return;
      }
      setState(() => _recording = true);
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || !_recording) {
          timer.cancel();
          return;
        }
        setState(() => _seconds = timer.tick > _limit ? _limit : timer.tick);
        if (timer.tick >= _limit) unawaited(_stop());
      });
    } catch (error) {
      _handleError(error, 'Could not start the microphone. Check device permissions and try again.');
    } finally {
      _finish();
    }
  }

  Future<void> _stop() async {
    if (_locked || !_recording || _seconds < 1) return;
    _timer?.cancel();
    _begin();
    setState(() => _recording = false);
    try {
      final bytes = await _audio.stop();
      if (mounted) setState(() => _bytes = bytes);
    } catch (error) {
      _handleError(error, 'Could not save the recording. Try recording again.');
    } finally {
      _finish();
    }
  }

  Future<void> _importRecording() async {
    if (_locked || _recording || _playing || (_manual && _verse == null) || _bytes != null) return;
    _begin();
    try {
      final clip = await _audio.importRecording();
      if (mounted && clip != null) {
        setState(() {
          _bytes = clip.bytes;
          _format = clip.format;
          _imported = true;
          _seconds = 0;
          _consent = false;
          _result = null;
          _detection = null;
          if (!_manual) _verse = null;
        });
      }
    } catch (error) {
      _handleError(error, 'Could not open the recording. Try another WAV, MP3 or M4A file.');
    } finally {
      _finish();
    }
  }

  Future<void> _togglePlayback() async {
    if (_locked || _recording || (_bytes == null && !_playing)) return;
    _begin();
    try {
      if (_playing) {
        await _audio.stopPlayback();
        if (mounted) setState(() { _playing = false; _referenceAyah = null; });
      } else {
        setState(() => _playing = true);
        await _audio.play(() {
          if (mounted) setState(() => _playing = false);
        });
        if (_background) {
          await _audio.stopPlayback();
          if (mounted) setState(() => _playing = false);
        }
      }
    } catch (error) {
      if (mounted) setState(() { _playing = false; _referenceAyah = null; });
      _handleError(error, 'Could not play the recording.');
    } finally {
      _finish();
    }
  }

  Future<void> _toggleReferencePlayback(RecitationVerse verse, int ayah) async {
    if (_locked || _recording || (_playing && _referenceAyah != ayah)) return;
    if (_playing) {
      await _togglePlayback();
      return;
    }
    _begin();
    setState(() { _playing = true; _referenceAyah = ayah; });
    try {
      await _audio.playReference(verse.surah, ayah, () {
        if (mounted) setState(() { _playing = false; _referenceAyah = null; });
      });
      if (_background) {
        await _audio.stopPlayback();
        if (mounted) setState(() { _playing = false; _referenceAyah = null; });
      }
    } catch (error) {
      if (mounted) setState(() { _playing = false; _referenceAyah = null; });
      _handleError(error, 'Could not play the reference recitation. Check your internet connection.');
    } finally {
      _finish();
    }
  }

  Future<void> _discard({bool changeVerse = false, bool interrupted = false}) async {
    if (_locked) return;
    _timer?.cancel();
    _begin();
    setState(() {
      _recording = false; _playing = false; _referenceAyah = null; _bytes = null;
      _result = null; _detection = null; _consent = false; _seconds = 0; _imported = false; _format = RecitationFormat.wav;
      if (changeVerse || !_manual) _verse = null;
    });
    try {
      await _audio.discard();
      if (interrupted && mounted) {
        setState(() => _error = 'Recording interrupted. Please record again.');
      }
    } catch (error) {
      _handleError(error, 'Could not clean up the recording. Please try again.');
    } finally {
      _finish();
    }
  }

  Future<void> _analyze() async {
    final verse = _verse;
    final bytes = _bytes;
    if (_locked || _playing || _recording || !_consent || verse == null || bytes == null) return;
    _begin();
    setState(() { _consent = false; _result = null; });
    try {
      final result = await widget.api.analyze(widget.token, verse, bytes, consent: true, format: _format);
      if (mounted) {
        setState(() => _result = result);
        _scrollTo(_feedbackKey);
      }
    } catch (error) {
      _handleError(error, 'Could not analyze the recording. Please try again.');
    } finally {
      _finish();
    }
  }

  Future<void> _detect() async {
    final bytes = _bytes;
    if (_locked || _manual || _recording || _playing || !_consent || bytes == null) return;
    _begin();
    setState(() {
      _consent = false; _result = null; _verse = null; _detection = null;
    });
    try {
      final detection = await widget.api.detect(widget.token, bytes, consent: true, format: _format);
      if (mounted) {
        setState(() => _detection = detection);
        _scrollTo(_detectionKey);
      }
    } catch (error) {
      _handleError(error, 'Could not detect a verse. Try again or choose it manually.');
    } finally {
      _finish();
    }
  }

  Future<void> _confirm(RecitationVerse verse) async {
    final detection = _detection;
    if (_locked || _recording || _playing || detection == null || _bytes == null) return;
    _begin();
    try {
      final result = await widget.api.confirm(widget.token, detection, verse);
      if (mounted) {
        setState(() { _verse = result.verse; _result = result; });
        _scrollTo(_feedbackKey);
      }
    } catch (error) {
      _handleError(error, 'Could not confirm that verse. Try again.');
    } finally {
      _finish();
    }
  }

  Future<void> _saveToHistory(RecitationResult result) async {
    final historyToken = result.historyToken;
    if (_locked || _playing || _recording || historyToken == null ||
        _savedHistoryToken == historyToken || _result != result) {
      return;
    }
    _begin();
    setState(() { _historyError = null; _historyErrorToken = null; });
    try {
      final attempt = await widget.api.saveHistory(widget.token, historyToken);
      if (attempt.surah != result.verse.surah || attempt.ayah != result.verse.ayah ||
          attempt.endAyah != result.verse.lastAyah ||
          attempt.wordMatchPercent != result.wordMatchPercent) {
        throw const AuthException('The server returned an unexpected saved result.');
      }
      if (mounted) setState(() => _savedHistoryToken = historyToken);
    } catch (error) {
      if (!mounted) return;
      if (error is AuthException && error.statusCode == 401) {
        _handleError(error, 'Your session has expired.');
      } else {
        setState(() {
          _historyErrorToken = historyToken;
          _historyError = error is AuthException ? error.message :
              'Could not save this result. Retry the same save.';
        });
      }
    } finally {
      _finish();
    }
  }

  Widget _historyControls(RecitationResult result) {
    final token = result.historyToken!;
    final saved = _savedHistoryToken == token;
    return _Panel(tint: true, children: [
      if (saved)
        const Row(key: Key('recitation-history-saved'), children: [
          Icon(Icons.check_circle_outline, color: quranBlue),
          SizedBox(width: 10),
          Expanded(child: Text('Saved to practice history',
            style: TextStyle(fontWeight: FontWeight.w700, color: quranBlue))),
        ])
      else ...[
        const Text('Save this practice?', style: TextStyle(
          fontSize: 17, fontWeight: FontWeight.w700, color: quranInk)),
        const SizedBox(height: 6),
        const Text('Keep the verse reference, word-match score and expected words to review. '
          'Your recording and transcript are not stored in practice history.',
          style: TextStyle(color: quranMuted, height: 1.45)),
        const SizedBox(height: 12),
        FilledButton.icon(key: const Key('recitation-save-history'),
          onPressed: _locked || _playing || _recording ? null : () => _saveToHistory(result),
          icon: const Icon(Icons.bookmark_add_outlined),
          label: const Text('Save to practice history')),
      ],
      if (!saved && _historyErrorToken == token && _historyError != null) ...[
        const SizedBox(height: 8),
        Text(_historyError!, key: const Key('recitation-history-error'),
          style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
    ]);
  }

  Widget _referenceControls(RecitationVerse verse) => _Panel(children: [
    const Text('Reference recitation · $referenceReciter',
      style: TextStyle(fontWeight: FontWeight.w600, color: quranInk)),
    const Text('Audio from EveryAyah · internet required',
      style: TextStyle(color: quranMuted, fontSize: 12)),
    const SizedBox(height: 8),
    Wrap(spacing: 8, runSpacing: 4, children: [
      for (var ayah = verse.ayah; ayah <= verse.lastAyah; ayah++)
        OutlinedButton.icon(key: Key('recitation-reference-$ayah'),
          onPressed: _locked || _recording || (_playing && _referenceAyah != ayah)
            ? null : () => _toggleReferencePlayback(verse, ayah),
          icon: Icon(_referenceAyah == ayah ? Icons.stop_circle_outlined : Icons.play_circle_outline),
          label: Text(_referenceAyah == ayah ? 'Stop reference' :
            verse.endAyah == null ? 'Listen to reference' : 'Listen to ayah $ayah')),
    ]),
  ]);

  @override
  Widget build(BuildContext context) {
    final verse = _verse;
    final detection = _detection;
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('Tajweed practice')),
      body: SafeArea(child: SingleChildScrollView(
        key: const Key('recitation-scroll'),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Practice your recitation', style: TextStyle(
              fontSize: 25, color: quranInk, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            const Text('Record or upload your recitation, confirm the detected ayah or passage, and review recognized words.',
              style: TextStyle(color: quranMuted, height: 1.5)),
            const SizedBox(height: 20),
            if (widget.practiceAgain case final attempt?) ...[
              _Panel(tint: true, children: [
                Text('Practice again · ${attempt.displayLabel}',
                  key: const Key('recitation-practice-target'),
                  style: const TextStyle(fontWeight: FontWeight.w700, color: quranBlue)),
                const SizedBox(height: 6),
                Text(attempt.isPassage
                  ? 'Record the same passage, then confirm the detected ayah range.'
                  : 'Load the selected verse, then record a new attempt.',
                  style: const TextStyle(color: quranMuted, height: 1.4)),
              ]),
              const SizedBox(height: 12),
            ],
            if (_manual)
              TextButton.icon(key: const Key('recitation-automatic'),
                onPressed: _locked || _recording || _playing ? null : () => _chooseMode(false),
                icon: const Icon(Icons.auto_awesome),
                label: Text(detection == null ? 'Use automatic detection' : 'Back to detected matches'))
            else if (detection == null && verse == null)
              TextButton.icon(key: const Key('recitation-manual'),
                onPressed: _locked || _recording || _playing ? null : () => _chooseMode(true),
                icon: const Icon(Icons.menu_book_outlined), label: const Text('Choose verse manually')),
            if (_manual && verse == null) ...[
              Row(key: _manualKey, children: [
                Expanded(child: TextField(key: const Key('recitation-surah'),
                  controller: _surah, enabled: !_locked, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Surah', hintText: '1–114'))),
                const SizedBox(width: 12),
                Expanded(child: TextField(key: const Key('recitation-ayah'),
                  controller: _ayah, enabled: !_locked, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Ayah', hintText: '1–286'))),
              ]),
              const SizedBox(height: 12),
              FilledButton.icon(key: const Key('recitation-load'),
                onPressed: _locked ? null : _loadVerse,
                icon: const Icon(Icons.menu_book_outlined), label: const Text('Load verse')),
            ],
            if (verse != null) ...[
              _Panel(tint: true, children: [
                Row(children: [
                  Expanded(child: Text(verse.displayLabel, style: const TextStyle(
                    fontWeight: FontWeight.w700, color: quranBlue, fontSize: 17))),
                  TextButton(key: const Key('recitation-change'),
                    onPressed: _locked || _recording || _playing ? null : () {
                      if (detection != null) {
                        _chooseMode(false);
                      } else {
                        unawaited(_discard(changeVerse: true));
                      }
                    },
                    child: const Text('Change verse')),
                ]),
                const SizedBox(height: 10),
                SelectableText(verse.arabic, textDirection: TextDirection.rtl,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 30, height: 1.8, color: quranInk)),
                if (result == null) _referenceControls(verse),
                ExpansionTile(tilePadding: EdgeInsets.zero, title: const Text('Verse excerpt'),
                  children: [SelectableText(verse.excerpt, style: const TextStyle(
                    color: quranMuted, height: 1.45))]),
              ]),
              const SizedBox(height: 16),
            ],
            if (!_manual || verse != null) ...[
              _Panel(children: [
                const Text('Your recording', style: TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w700, color: quranInk)),
                const SizedBox(height: 8),
                Text(_manual ? 'Record one ayah (1–55 seconds), or upload a 1–60 second recording. Audio stays on your device until you choose to send it to Groq.' : 'Recite one to ten consecutive ayahs from one Surah (1–55 seconds), or upload a 1–60 second recording. Audio stays on your device until you choose to send it to Groq.',
                  style: const TextStyle(color: quranMuted, height: 1.45)),
                const SizedBox(height: 16),
                Center(child: Icon(_recording ? Icons.mic : Icons.mic_none,
                  size: 38, color: _recording ? Colors.red.shade700 : quranBlue)),
                if (!_imported) Center(child: Text('00:${_seconds.toString().padLeft(2, '0')}',
                  key: const Key('recitation-timer'), style: const TextStyle(
                    fontSize: 32, fontWeight: FontWeight.w700, color: quranInk))),
                Center(child: Text(_recording ? 'Recording…' : _bytes == null ?
                  'Ready to record or upload' : _imported ? 'Imported recording ready' : 'Recording ready', style: const TextStyle(color: quranMuted))),
                const SizedBox(height: 14),
                if (_recording)
                  FilledButton.icon(key: const Key('recitation-stop'),
                    onPressed: _locked || _seconds < 1 ? null : _stop,
                    icon: const Icon(Icons.stop), label: const Text('Stop recording'))
                else
                  FilledButton.icon(key: const Key('recitation-record'),
                    onPressed: _locked || _playing ? null : _start,
                    icon: const Icon(Icons.mic_none),
                    label: Text(_bytes == null ? 'Start recording' : 'Record again')),
                if (_bytes == null && !_recording) ...[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(key: const Key('recitation-import'),
                    onPressed: _locked || _playing ? null : _importRecording,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('Upload recording')),
                  const Text('WAV, MP3 or M4A · up to 6 MiB',
                    style: TextStyle(color: quranMuted, fontSize: 12)),
                ],
                if (_bytes != null && !_recording) ...[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(key: const Key('recitation-play'),
                    onPressed: _locked || _referenceAyah != null ? null : _togglePlayback,
                    icon: Icon(_playing && _referenceAyah == null ? Icons.stop_circle_outlined : Icons.play_circle_outline),
                    label: Text(_playing && _referenceAyah == null ? 'Stop playback' : 'Listen to recording')),
                ],
                if (_recording || _bytes != null)
                  TextButton.icon(key: const Key('recitation-discard'),
                    onPressed: _locked ? null : () => _discard(),
                    icon: const Icon(Icons.delete_outline), label: const Text('Discard recording')),
              ]),
              if (_bytes != null && !_recording && detection == null) ...[
                const SizedBox(height: 14),
                CheckboxListTile(key: const Key('recitation-consent'), contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('I consent to sending this recording to Groq for transcription.'),
                  subtitle: const Text('Avoid private information. Provider retention depends on its policy.'),
                  value: _consent, onChanged: _locked || _playing ? null :
                    (value) => setState(() => _consent = value ?? false)),
                FilledButton.icon(key: Key(_manual ? 'recitation-analyze' : 'recitation-detect'),
                  onPressed: _locked || !_consent || _playing ? null : _manual ? _analyze : _detect,
                  icon: Icon(_manual ? Icons.analytics_outlined : Icons.search),
                  label: Text(_manual ? 'Analyze recitation' : 'Detect verse')),
              ],
            ],
            if (detection != null && result == null) ...[
              const SizedBox(height: 16),
              if (!_manual)
                _Panel(key: _detectionKey, tint: true, children: [
                  Text(detection.status == 'matches' ? 'Possible verse matches' :
                    detection.status == 'no_transcript' ? 'No reliable speech detected' :
                    'No reliable verse match', style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w700, color: quranInk)),
                  const SizedBox(height: 8),
                  Text(detection.status == 'matches'
                    ? 'Confirm the verse or passage you intended to recite. Recognition can be wrong.'
                    : detection.status == 'no_transcript'
                      ? 'The recording may be silent, too quiet or unclear. Listen to it and record again in a quiet place.'
                      : 'Listen to your recording first. Try recording closer to the microphone in a quiet place, or choose the intended verse manually.',
                    style: const TextStyle(color: quranMuted, height: 1.5)),
                  if (detection.status != 'no_transcript' && detection.transcript.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text('Recognized transcript', style: TextStyle(fontWeight: FontWeight.w600)),
                    SelectableText(detection.transcript, textDirection: TextDirection.rtl,
                      style: const TextStyle(fontSize: 22, height: 1.6, color: quranInk)),
                  ],
                  for (final candidate in detection.candidates) ...[
                    const SizedBox(height: 12),
                    _Panel(children: [
                      Text(candidate.displayLabel, style: const TextStyle(
                        fontWeight: FontWeight.w700, color: quranBlue)),
                      const SizedBox(height: 8),
                      SelectableText(candidate.arabic, textDirection: TextDirection.rtl,
                        style: const TextStyle(fontSize: 23, height: 1.6, color: quranInk)),
                      FilledButton(key: Key('recitation-confirm-${candidate.surah}-${candidate.ayah}${candidate.endAyah == null ? '' : '-${candidate.endAyah}'}'),
                        onPressed: _locked || _playing ? null : () => _confirm(candidate),
                        child: Text('Confirm ${candidate.chapterName} ${candidate.surah}:${candidate.ayahRange}')),
                    ]),
                  ],
                  if (detection.moreCandidates) const Text(
                    'More verses share similar wording. Choose manually if the intended verse is not shown.',
                    style: TextStyle(color: quranMuted)),
                  if (detection.status != 'no_transcript')
                    TextButton(key: const Key('recitation-manual'),
                      onPressed: _locked || _playing ? null : () => _chooseMode(true),
                      child: const Text('Choose verse manually')),
                  TextButton(key: const Key('recitation-redetect'),
                    onPressed: _locked || _playing ? null : _redetect,
                    child: const Text('Detect again')),
                ])
              else if (verse != null)
                FilledButton(key: const Key('recitation-confirm-manual'),
                  onPressed: _locked || _playing ? null : () => _confirm(verse),
                  child: const Text('Confirm selected verse')),
            ],
            if (_busy) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(key: Key('recitation-loading')),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, key: const Key('recitation-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            if (result != null) ...[
              const SizedBox(height: 20),
              Column(key: _feedbackKey, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _referenceControls(result.verse),
                const SizedBox(height: 12),
                _Feedback(result: result,
                  historyControls: result.historyToken != null && result.wordMatchPercent != null
                      ? _historyControls(result) : null),
              ]),
            ],
            const SizedBox(height: 20),
            const Text('This tool compares recognized wording, not Tajweed pronunciation rules. Ask a qualified scholar to assess articulation and recitation.',
              style: TextStyle(color: quranMuted, fontSize: 13, height: 1.5)),
          ]),
        )),
      )),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({super.key, required this.children, this.tint = false});
  final List<Widget> children;
  final bool tint;
  @override
  Widget build(BuildContext context) => Material(
    color: tint ? quranTint : Colors.white,
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: Color(0xFFD8E4E7)),
      borderRadius: BorderRadius.circular(18),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    ),
  );
}

String _label(WordMatch match) => switch (match) {
  WordMatch.correct => 'Matched',
  WordMatch.wrong => 'Different',
  WordMatch.missing => 'Missing',
  WordMatch.extra => 'Extra',
};
Color _color(WordMatch match) => switch (match) {
  WordMatch.correct => const Color(0xFF176B50),
  WordMatch.wrong => const Color(0xFFAF3636),
  WordMatch.missing => const Color(0xFF855900),
  WordMatch.extra => const Color(0xFF6550A0),
};

class _Feedback extends StatelessWidget {
  const _Feedback({required this.result, this.historyControls});
  final RecitationResult result;
  final Widget? historyControls;
  @override
  Widget build(BuildContext context) {
    final score = result.wordMatchPercent;
    return _Panel(children: [
      const Text('Recitation feedback', style: TextStyle(
        fontSize: 21, fontWeight: FontWeight.w800, color: quranInk)),
      const SizedBox(height: 8),
      Text(result.verse.displayLabel,
        style: const TextStyle(color: quranBlue, fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      if (score == null)
        const Text('No reliable Arabic speech was recognized. Try recording closer to the microphone in a quiet place.',
          key: Key('recitation-no-transcript'), style: TextStyle(color: quranMuted, height: 1.5))
      else ...[
        Container(padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: quranTint, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$score%', key: const Key('recitation-score'),
              style: const TextStyle(color: quranBlue, fontSize: 36, fontWeight: FontWeight.w800)),
            const Text('Recognized word match', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: score / 100),
          ])),
        const SizedBox(height: 16),
        Wrap(spacing: 12, runSpacing: 8, children: [
          for (final match in WordMatch.values)
            Text('${_label(match)}: ${result.words.where((word) => word.match == match).length}',
              style: TextStyle(color: _color(match), fontWeight: FontWeight.w600)),
        ]),
      ],
      if (historyControls case final controls?) ...[
        const SizedBox(height: 16),
        controls,
      ],
      if (result.transcript.trim().isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text('Recognized transcript', style: TextStyle(fontWeight: FontWeight.w700)),
        SelectableText(result.transcript, textDirection: TextDirection.rtl,
          style: const TextStyle(fontSize: 22, height: 1.6, color: quranInk)),
      ],
      if (result.words.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text('Word-by-word comparison', style: TextStyle(fontWeight: FontWeight.w700)),
        for (var index = 0; index < result.words.length; index++)
          _WordRow(key: ValueKey('recitation-word-$index'), word: result.words[index]),
      ],
      const SizedBox(height: 14),
      Text(result.disclaimer, style: const TextStyle(color: quranMuted, fontSize: 13, height: 1.45)),
    ]);
  }
}

class _WordRow extends StatelessWidget {
  const _WordRow({super.key, required this.word});
  final RecitationWord word;
  @override
  Widget build(BuildContext context) {
    final color = _color(word.match);
    Widget value(String label, String? value) => Expanded(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 12, color: quranMuted)),
        Text(value ?? '—', textDirection: TextDirection.rtl,
          style: const TextStyle(fontSize: 21, color: quranInk)),
      ],
    ));
    return Container(
      margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.07),
        border: Border.all(color: color.withValues(alpha: 0.3)), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_label(word.match), style: TextStyle(color: color, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          value('Expected', word.expected), const SizedBox(width: 10), value('Recognized', word.heard),
        ]),
      ]),
    );
  }
}

