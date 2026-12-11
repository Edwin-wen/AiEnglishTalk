import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'audio/audio_backend.dart';
import 'audio/ohos_audio_backend.dart';
import 'audio/plugin_audio_backend.dart';

/// Recording, playback and the local audio cache.
///
/// All platform-specific work is delegated to an [AudioBackend]; this class owns
/// the parts that are the same everywhere: where files live, how a base64 WAV
/// from the gateway becomes a file, and which message is currently playing.
class AudioService {
  AudioService({AudioBackend? backend})
      : _backend = backend ?? _createBackend() {
    _completedSub = _backend.playbackCompleted.listen((failure) {
      _currentPlayingMessageId = null;
      _playingMessageController.add(null);
      if (failure != null) {
        _playbackErrors.add(failure);
      }
    });
  }

  final AudioBackend _backend;
  final Uuid _uuid = const Uuid();

  final StreamController<String?> _playingMessageController =
      StreamController<String?>.broadcast();
  final StreamController<String> _playbackErrors =
      StreamController<String>.broadcast();
  StreamSubscription<String?>? _completedSub;

  String? _currentPlayingMessageId;

  /// Picks the backend for the running platform.
  ///
  /// `Platform.isOhos` only exists in the OHOS SDK fork, so the check has to be
  /// the raw operating-system string: this file must compile under the official
  /// SDK used for Android and iOS too.
  static AudioBackend _createBackend() {
    if (Platform.operatingSystem == 'ohos') return OhosAudioBackend();
    return PluginAudioBackend();
  }

  Stream<String?> get playingMessageStream => _playingMessageController.stream;

  /// Playback failures the UI should show. The bubble is already reset to
  /// "stopped" by the time this fires.
  Stream<String> get playbackErrors => _playbackErrors.stream;

  String? get currentPlayingMessageId => _currentPlayingMessageId;

  Future<bool> hasPermission() => _backend.hasPermission();

  Future<Directory> _audioDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/audio_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<bool> startRecording() async {
    final dir = await _audioDir();
    // `.m4a` (AAC-LC) is produced by both backends: AVRecorder on HarmonyOS and
    // the `record` plugin elsewhere.
    final path = '${dir.path}/rec_${_uuid.v4()}.m4a';
    return _backend.startRecording(path);
  }

  Future<Recording> stopRecording({bool cancel = false}) =>
      _backend.stopRecording(cancel: cancel);

  /// Writes a base64 WAV returned by `/api/voice_chat` into the audio cache.
  ///
  /// The gateway synthesises 24 kHz 16-bit mono PCM WAV, so the duration is read
  /// straight out of the RIFF header (byte rate at offset 28) instead of being
  /// guessed from the payload size.
  Future<({String path, int durationMs})> saveBase64Wav(String b64) async {
    final bytes = base64Decode(b64);
    final dir = await _audioDir();
    final file = File('${dir.path}/tts_${_uuid.v4()}.wav');
    await file.writeAsBytes(bytes, flush: true);

    var durationMs = 0;
    if (bytes.length > 44) {
      final byteRate = _readUint32Le(bytes, 28);
      if (byteRate > 0) {
        durationMs = (((bytes.length - 44) / byteRate) * 1000).round();
      }
    }
    return (path: file.path, durationMs: durationMs);
  }

  int _readUint32Le(List<int> bytes, int offset) {
    return bytes[offset] |
        (bytes[offset + 1] << 8) |
        (bytes[offset + 2] << 16) |
        (bytes[offset + 3] << 24);
  }

  Future<void> togglePlay(String messageId, String audioPath) async {
    if (_currentPlayingMessageId == messageId) {
      await stopPlayback();
      return;
    }
    await _backend.stop();
    _currentPlayingMessageId = messageId;
    _playingMessageController.add(messageId);
    await _backend.play(audioPath);
  }

  Future<void> stopPlayback() async {
    await _backend.stop();
    _currentPlayingMessageId = null;
    _playingMessageController.add(null);
  }

  Future<void> dispose() async {
    await _completedSub?.cancel();
    await _backend.dispose();
    await _playbackErrors.close();
    await _playingMessageController.close();
  }
}
