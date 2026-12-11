import 'dart:async';

/// What a finished recording produced.
///
/// [path] is null when the recording was cancelled and the file removed.
typedef Recording = ({String? path, int durationMs});

/// The recording and playback primitives the app needs, per platform.
///
/// This exists because the plugin ecosystem is uneven: `record` and
/// `audioplayers` cover Android and iOS, and neither has a working HarmonyOS
/// implementation. Those two targets use [PluginAudioBackend]; HarmonyOS uses an
/// ArkTS bridge. Everything above this interface — the audio cache directory,
/// base64 WAV decoding, message-level play/stop bookkeeping — is shared and
/// therefore lives in `AudioService`, not here.
abstract class AudioBackend {
  /// Whether the platform currently allows microphone capture, prompting the
  /// user if the OS still permits a prompt.
  Future<bool> hasPermission();

  /// Starts capturing to [path]. Returns false if permission was refused.
  Future<bool> startRecording(String path);

  /// Stops capturing. When [cancel] is true the file is deleted and
  /// [Recording.path] is null.
  Future<Recording> stopRecording({required bool cancel});

  /// Plays [path] from the start, replacing anything already playing.
  Future<void> play(String path);

  /// Stops playback. Completes even when nothing is playing.
  Future<void> stop();

  /// Emits once each time a playback run reaches its end on its own.
  ///
  /// Stopping deliberately must not emit: the caller already knows it stopped.
  ///
  /// A payload of null means "finished normally"; a non-null string is a
  /// playback failure the UI should report. Failures have to come through this
  /// stream rather than `play()`'s future: a source can fail *after* it was
  /// accepted, and the caller has long since moved on by then.
  Stream<String?> get playbackCompleted;

  /// Releases native resources.
  Future<void> dispose();
}
