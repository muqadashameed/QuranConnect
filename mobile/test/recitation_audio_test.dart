import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quranconnect/api/json_api_client.dart';
import 'package:quranconnect/recitation/recitation_api.dart';
import 'package:quranconnect/recitation/recitation_audio.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qc-picker-test-');
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  DeviceRecitationAudio audioFor(FilePickerResult? result) {
    final audio = DeviceRecitationAudio(
      temporaryDirectory: () async => temp,
      pickFiles: ({
        required FileType type,
        required bool allowMultiple,
        required bool withData,
      }) async {
        expect(type, FileType.any);
        expect(allowMultiple, isFalse);
        expect(withData, isFalse);
        return result;
      },
    );
    addTearDown(audio.dispose);
    return audio;
  }

  for (final format in [RecitationFormat.m4a, RecitationFormat.mp3]) {
    test('Unrestricted picker imports ${format.extension} with spaces in name',
        () async {
      // Only test the local import/copy; Django validates compressed codecs.
      final name = 'Bismillah 2.${format.extension.toUpperCase()}';
      final original = File('${temp.path}/$name');
      final bytes = [1, 2, 3, 4];
      await original.writeAsBytes(bytes);
      final audio = audioFor(FilePickerResult([
        PlatformFile(name: name, path: original.path, size: bytes.length),
      ]));

      final clip = await audio.importRecording();
      expect(clip?.format, format);
      expect(clip?.bytes, orderedEquals(bytes));

      await audio.discard();
      expect(await original.exists(), isTrue);
    });
  }

  test('An unsupported selection is rejected by the app', () async {
    final audio = audioFor(FilePickerResult([
      PlatformFile(name: 'not_audio.png', size: 10),
    ]));
    await expectLater(audio.importRecording(),
        throwsA(isA<AuthException>().having(
            (error) => error.message, 'message',
            'Choose a WAV, MP3 or M4A recording.')));
  });

  test('A file larger than the limit is rejected before being read', () async {
    final audio = audioFor(FilePickerResult([
      PlatformFile(
        name: 'large.m4a',
        path: '${temp.path}/nonexistent.m4a',
        size: maxRecitationBytes + 1,
      ),
    ]));
    await expectLater(audio.importRecording(),
        throwsA(isA<AuthException>().having(
            (error) => error.message, 'message',
            'Choose an accessible audio file no larger than 6 MiB.')));
  });

  test('Cancelling the picker leaves no recording', () async {
    final audio = audioFor(null);
    expect(await audio.importRecording(), isNull);
  });

  test('An empty picker result also leaves no recording', () async {
    final audio = audioFor(FilePickerResult([]));
    expect(await audio.importRecording(), isNull);
  });
}
