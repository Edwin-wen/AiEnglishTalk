import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

class AudioService {
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  final Uuid _uuid = const Uuid();

  final StreamController<String?> _playingMessageController =
      StreamController<String?>.broadcast();
  String? _currentPlayingMessageId;
  DateTime? _recordStartAt;
  String? _recordingPath;

  AudioService() {
    _player.onPlayerComplete.listen((_) {
      _currentPlayingMessageId = null;
      _playingMessageController.add(null);
    });
  }

  Stream<String?> get playingMessageStream => _playingMessageController.stream;
  String? get currentPlayingMessageId => _currentPlayingMessageId;

  Future<bool> hasPermission() async {
    return await _recorder.hasPermission();
  }

  Future<Directory> _audioDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/audio_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<bool> startRecording() async {
    final granted = await _recorder.hasPermission();
    if (!granted) return false;

    final dir = await _audioDir();
    final path = '${dir.path}/rec_${_uuid.v4()}.m4a';
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 128000,
        sampleRate: 16000,
      ),
      path: path,
    );
    _recordingPath = path;
    _recordStartAt = DateTime.now();
    return true;
  }

  Future<({String? path, int durationMs})> stopRecording({
    bool cancel = false,
  }) async {
    final recordedPath = await _recorder.stop();
    final start = _recordStartAt;
    _recordStartAt = null;
    final path = recordedPath ?? _recordingPath;
    _recordingPath = null;

    final durationMs = start == null
        ? 0
        : DateTime.now().difference(start).inMilliseconds;

    if (cancel && path != null) {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
      return (path: null, durationMs: 0);
    }
    return (path: path, durationMs: durationMs);
  }

  Future<({String path, int durationMs})> saveBase64Wav(String b64) async {
    final bytes = base64Decode(b64);
    final dir = await _audioDir();
    final file = File('${dir.path}/tts_${_uuid.v4()}.wav');
    await file.writeAsBytes(bytes, flush: true);

    // Estimate WAV duration from 44-byte PCM header or byte rate (Kokoro outputs 24kHz 16-bit mono WAV)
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
    await _player.stop();
    _currentPlayingMessageId = messageId;
    _playingMessageController.add(messageId);
    await _player.play(DeviceFileSource(audioPath));
  }

  Future<void> stopPlayback() async {
    await _player.stop();
    _currentPlayingMessageId = null;
    _playingMessageController.add(null);
  }

  void dispose() {
    _recorder.dispose();
    _player.dispose();
    _playingMessageController.close();
  }
}
