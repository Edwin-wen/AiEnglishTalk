// Verifies the audio backend on a real device.
//
//   flutter test integration_test/audio_test.dart -d <device>
//   flutter test integration_test/audio_test.dart -d <device> --plain-name playback
//
// Split in two on purpose: playback needs no OS permission and can run
// unattended, while recording has to sit through the platform's microphone
// prompt, which only a human can accept.
//
// On iOS this exercises record_darwin + audioplayers_darwin; on HarmonyOS the
// same assertions go through the ArkTS AVRecorder/AVPlayer bridge.
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_english_talk/services/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

/// A silent 24 kHz 16-bit mono WAV, the shape the gateway's TTS returns.
Uint8List silentWav({int millis = 700, int rate = 24000}) {
  final frames = rate * millis ~/ 1000;
  final data = Uint8List(frames * 2);
  final header = BytesBuilder();
  void u32(int v) => header.add([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]);
  void u16(int v) => header.add([v & 0xff, (v >> 8) & 0xff]);

  header.add('RIFF'.codeUnits);
  u32(36 + data.length);
  header.add('WAVE'.codeUnits);
  header.add('fmt '.codeUnits);
  u32(16);
  u16(1); // PCM
  u16(1); // mono
  u32(rate);
  u32(rate * 2); // byte rate
  u16(2); // block align
  u16(16); // bits
  header.add('data'.codeUnits);
  u32(data.length);
  return Uint8List.fromList([...header.takeBytes(), ...data]);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('playback of a local WAV finishes and clears the playing id',
      (tester) async {
    final audio = AudioService();
    addTearDown(audio.dispose);

    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/probe_${DateTime.now().millisecondsSinceEpoch}.wav');
    await file.writeAsBytes(silentWav(), flush: true);
    addTearDown(() async {
      if (await file.exists()) await file.delete();
    });

    final failures = <String>[];
    final errorsSub = audio.playbackErrors.listen(failures.add);
    addTearDown(errorsSub.cancel);

    final finished =
        audio.playingMessageStream.firstWhere((id) => id == null).timeout(
              const Duration(seconds: 20),
            );

    await audio.togglePlay('probe', file.path);
    expect(audio.currentPlayingMessageId, 'probe');

    await finished; // emitted when playback ends on its own
    // ignore: avoid_print
    print('AUDIO playback finished, errors=$failures');
    expect(failures, isEmpty, reason: 'playback reported an error');
    expect(audio.currentPlayingMessageId, isNull);
  });

  testWidgets('records to a file',
      (tester) async {
    final audio = AudioService();
    addTearDown(audio.dispose);

    final granted = await audio.hasPermission();
    // ignore: avoid_print
    print('AUDIO permission=$granted');
    expect(granted, isTrue, reason: 'microphone permission must be granted');

    final started = await audio.startRecording();
    // ignore: avoid_print
    print('AUDIO started=$started');
    expect(started, isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final rec = await audio.stopRecording();
    // ignore: avoid_print
    print('AUDIO path=${rec.path} durationMs=${rec.durationMs}');

    expect(rec.path, isNotNull);
    final file = File(rec.path!);
    expect(await file.exists(), isTrue, reason: 'recording must produce a file');
    final bytes = await file.length();
    // ignore: avoid_print
    print('AUDIO bytes=$bytes');
    // An m4a carrying a real AAC track is comfortably over a kilobyte; an empty
    // header would not be.
    expect(bytes, greaterThan(1024), reason: 'recording looks empty');
    expect(rec.durationMs, greaterThan(500));

    await file.delete();
  });
}
