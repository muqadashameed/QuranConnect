import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../api/json_api_client.dart';
import 'imported_wav.dart';
import 'recitation_api.dart';
import 'recitation_reference.dart';

abstract interface class RecitationAudio {
  Future<void> start();
  Future<Uint8List> stop();
  Future<RecitationClip?> importRecording();
  Future<void> play(void Function() onComplete);
  Future<void> playReference(int surah, int ayah, void Function() onComplete);
  Future<void> stopPlayback();
  Future<void> discard();
  Future<void> dispose();
}

typedef RecitationFilePicker = Future<FilePickerResult?> Function({
  required FileType type,
  required bool allowMultiple,
  required bool withData,
});

/// One private temporary recording per route. Serialize native operations,
/// especially when navigating away during a permission or recording request.
class DeviceRecitationAudio implements RecitationAudio {
  DeviceRecitationAudio({
    this._pickFiles,
    Future<Directory> Function()? temporaryDirectory,
  }) : _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  final RecitationFilePicker? _pickFiles;
  final Future<Directory> Function() _temporaryDirectory;
  AudioRecorder? _recorder;
  AudioPlayer? _player;
  StreamSubscription<void>? _completion;
  Directory? _directory;
  String? _path;
  RecitationFormat _format = RecitationFormat.wav;
  bool _recording = false;
  bool _closed = false;
  Future<void> _pending = Future<void>.value();

  Future<T> _run<T>(Future<T> Function() action) {
    final task = _pending.then((_) => action());
    _pending = task.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return task;
  }

  Future<void> _stopPlaying() async {
    await _completion?.cancel();
    _completion = null;
    await _player?.stop();
  }

  Future<void> _clear() async {
    try {
      await _stopPlaying();
    } finally {
      try {
        if (_recording) await _recorder?.cancel();
      } finally {
        _recording = false;
        _path = null;
        _format = RecitationFormat.wav;
        final directory = _directory;
        if (directory != null) {
          if (await directory.exists()) await directory.delete(recursive: true);
          _directory = null;
        }
      }
    }
  }

  @override
  Future<void> start() => _run(() async {
    if (_closed) throw const AuthException('Recording is no longer available.');
    await _clear();
    final recorder = _recorder ??= AudioRecorder();
    if (!await recorder.hasPermission()) {
      throw const AuthException('Microphone permission is required. Enable it in device settings.');
    }
    if (_closed) return;
    final temp = await _temporaryDirectory();
    _directory = await temp.createTemp('qc-recitation-');
    final path = '${_directory!.path}/recitation.wav';
    try {
      _recording = true;
      await recorder.start(const RecordConfig(
        encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1,
      ), path: path);
      _path = path;
    } catch (_) {
      await _clear();
      rethrow;
    }
  });

  @override
  Future<Uint8List> stop() => _run(() async {
    if (!_recording || _closed) throw const AuthException('No active recording.');
    try {
      final path = await _recorder!.stop();
      _recording = false;
      if (path == null || path != _path) {
        throw const AuthException('No recording was saved. Try again.');
      }
      final file = File(path);
      final size = await file.length();
      if (size <= 44 || size > maxRecitationBytes) {
        throw const AuthException('The recording is empty or too large. Please record again.');
      }
      return await file.readAsBytes();
    } catch (_) {
      await _clear();
      rethrow;
    }
  });

  @override
  Future<RecitationClip?> importRecording() => _run(() async {
    if (_closed || _recording || _path != null) {
      throw const AuthException('Discard the current recording before importing another.');
    }
    // Android document providers can misclassify M4A files or report generic
    // MIME types. Let the system return the chosen file, then validate its
    // extension and size here instead of relying on the native MIME filter.
    final RecitationFilePicker pickFiles =
        _pickFiles ?? FilePicker.platform.pickFiles;
    final result = await pickFiles(
      type: FileType.any,
      allowMultiple: false,
      withData: false,
    );
    if (result == null || result.files.isEmpty || _closed) return null;
    if (result.files.length != 1) {
      throw const AuthException('Choose one recording at a time.');
    }
    final selected = result.files.single;
    final path = selected.path;
    final format = RecitationFormat.fromExtension(selected.extension);
    if (format == null) {
      throw const AuthException('Choose a WAV, MP3 or M4A recording.');
    }
    if (path == null || selected.size > maxRecitationBytes) {
      throw const AuthException('Choose an accessible audio file no larger than 6 MiB.');
    }
    try {
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in File(path).openRead()) {
        if (_closed) return null;
        if (buffer.length + chunk.length > maxRecitationBytes) {
          throw const AuthException('Choose an audio file no larger than 6 MiB.');
        }
        buffer.add(chunk);
      }
      final bytes = buffer.takeBytes();
      if (bytes.isEmpty) {
        throw const AuthException('The recording is empty.');
      }
      if (format == RecitationFormat.wav) validateImportedWav(bytes);
      if (_closed) return null;
      final temp = await _temporaryDirectory();
      _directory = await temp.createTemp('qc-recitation-');
      final privatePath = '${_directory!.path}/recitation.${format.extension}';
      await File(privatePath).writeAsBytes(bytes);
      _path = privatePath;
      _format = format;
      return RecitationClip(bytes, format);
    } on IOException {
      await _clear();
      throw const AuthException('Could not read or save the selected recording.');
    } catch (_) {
      await _clear();
      rethrow;
    }
  });

  @override
  Future<void> play(void Function() onComplete) => _run(() async {
    final path = _path;
    if (_closed || _recording || path == null) {
      throw const AuthException('Record a verse first.');
    }
    await _playSource(DeviceFileSource(path, mimeType: _format.mimeType), onComplete);
  });

  @override
  Future<void> playReference(int surah, int ayah, void Function() onComplete) => _run(() async {
    if (_closed || _recording) {
      throw const AuthException('Stop recording before playing a reference.');
    }
    final uri = referenceRecitationUri(surah, ayah);
    await _playSource(UrlSource(uri.toString(), mimeType: 'audio/mpeg'), onComplete);
  });

  Future<void> _playSource(Source source, void Function() onComplete) async {
    await _stopPlaying();
    final player = _player ??= AudioPlayer();
    _completion = player.onPlayerComplete.listen((_) => onComplete(),
      onError: (Object _) => onComplete());
    try {
      await player.play(source);
    } catch (_) {
      await _completion?.cancel();
      _completion = null;
      rethrow;
    }
  }

  @override
  Future<void> stopPlayback() => _run(_stopPlaying);
  @override
  Future<void> discard() => _run(_clear);

  @override
  Future<void> dispose() {
    _closed = true;
    return _run(() async {
      try {
        await _clear();
      } finally {
        try {
          await _recorder?.dispose();
        } finally {
          await _player?.dispose();
        }
      }
    });
  }
}
