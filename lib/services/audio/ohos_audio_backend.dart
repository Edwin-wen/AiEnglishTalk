import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'audio_backend.dart';

/// HarmonyOS backend, talking to the ArkTS `AiEnglishTalkAudioPlugin` that ships
/// in `ohos/entry/src/main/ets/plugins/`.
///
/// Neither `record` nor `audioplayers` has a working OpenHarmony implementation
/// (pub.dev has `record_ohos`, but it pins the abandoned 1.x platform interface,
/// and there is no `audioplayers_ohos` at all). Rather than take a dependency we
/// cannot build against, the two capabilities this app needs — capture to a file
/// and play a file — are implemented directly on `AVRecorder` / `AVPlayer`.
///
/// The channel is deliberately thin and mirrors [AudioBackend]: everything that
/// can be done in Dart stays there.
class OhosAudioBackend implements AudioBackend {
  static const MethodChannel _channel =
      MethodChannel('ai_english_talk/audio');

  static const EventChannel _events =
      EventChannel('ai_english_talk/audio/events');

  StreamSubscription<dynamic>? _eventSub;
  final StreamController<String?> _completed =
      StreamController<String?>.broadcast();
  DateTime? _startedAt;
  String? _startedPath;

  OhosAudioBackend() {
    _eventSub = _events.receiveBroadcastStream().listen(
      (event) {
        if (event is! String) return;
        if (event == 'playbackCompleted') {
          _completed.add(null);
        } else if (event.startsWith('playbackFailed:')) {
          _completed.add(event.substring('playbackFailed:'.length));
        }
      },
      // A missing handler means the ArkTS plugin is not registered (for
      // example a hot-reload into a stale HAP). Recording and playback then
      // fail loudly on their own calls; the stream itself just goes quiet.
      onError: (Object _) {},
    );
  }

  @override
  Stream<String?> get playbackCompleted => _completed.stream;

  @override
  Future<bool> hasPermission() async {
    try {
      final granted = await _channel.invokeMethod<bool>('hasPermission');
      return granted ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> startRecording(String path) async {
    final granted = await _channel.invokeMethod<bool>('startRecording', {
      'path': path,
    });
    if (granted != true) return false;
    _startedPath = path;
    _startedAt = DateTime.now();
    return true;
  }

  @override
  Future<Recording> stopRecording({required bool cancel}) async {
    final startedAt = _startedAt;
    _startedAt = null;
    final fallback = _startedPath;
    _startedPath = null;

    String? path;
    try {
      path = await _channel.invokeMethod<String>('stopRecording', {
        'cancel': cancel,
      });
    } on PlatformException {
      path = fallback;
    }
    path ??= fallback;

    final durationMs = startedAt == null
        ? 0
        : DateTime.now().difference(startedAt).inMilliseconds;

    if (cancel) {
      if (path != null) {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      }
      return (path: null, durationMs: 0);
    }
    return (path: path, durationMs: durationMs);
  }

  @override
  Future<void> play(String path) =>
      _channel.invokeMethod<void>('play', {'path': path});

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  @override
  Future<void> dispose() async {
    await _eventSub?.cancel();
    _eventSub = null;
    try {
      await _channel.invokeMethod<void>('dispose');
    } on PlatformException {
      // Engine is already going away; nothing to release.
    } on MissingPluginException {
      // Same: no native side to call.
    }
    await _completed.close();
  }
}
