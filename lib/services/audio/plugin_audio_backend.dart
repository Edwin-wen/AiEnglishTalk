import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';

import 'audio_backend.dart';

/// Android and iOS backend, built on the `record` and `audioplayers` plugins.
///
/// Both have first-party implementations on these platforms, so this class does
/// no platform branching of its own.
class PluginAudioBackend implements AudioBackend {
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  final StreamController<String?> _completed =
      StreamController<String?>.broadcast();
  StreamSubscription<void>? _completeSub;

  /// Set while [startRecording] is in flight so [stopRecording] can report the
  /// elapsed time even if the plugin returns a path we did not request.
  DateTime? _startedAt;
  String? _startedPath;

  PluginAudioBackend() {
    _completeSub = _player.onPlayerComplete.listen((_) {
      _completed.add(null);
    });
  }

  @override
  Stream<String?> get playbackCompleted => _completed.stream;

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<bool> startRecording(String path) async {
    if (!await _recorder.hasPermission()) return false;
    await _recorder.start(
      // AAC-LC in an MPEG-4 container is what the gateway's STT backend
      // (`faster-whisper` via ffmpeg) accepts with no transcoding, and what
      // HarmonyOS AVRecorder writes as well — so `.m4a` is the one format every
      // target can produce.
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 128000,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: path,
    );
    _startedPath = path;
    _startedAt = DateTime.now();
    return true;
  }

  @override
  Future<Recording> stopRecording({required bool cancel}) async {
    final recordedPath = await _recorder.stop();
    final startedAt = _startedAt;
    final path = recordedPath ?? _startedPath;
    _startedAt = null;
    _startedPath = null;

    final durationMs = startedAt == null
        ? 0
        : DateTime.now().difference(startedAt).inMilliseconds;

    if (cancel && path != null) {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
      return (path: null, durationMs: 0);
    }
    return (path: path, durationMs: durationMs);
  }

  @override
  Future<void> play(String path) async {
    await _player.stop();
    await _player.play(DeviceFileSource(path));
  }

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() async {
    await _completeSub?.cancel();
    await _recorder.dispose();
    await _player.dispose();
    await _completed.close();
  }
}
