/*
 * HarmonyOS audio bridge for AiEnglishTalk.
 *
 * `record` and `audioplayers` — the two plugins the Android/iOS build uses —
 * have no usable OpenHarmony backend, so this file implements the two things the
 * app actually needs with the platform SDK: capture the microphone to a file
 * (AVRecorder) and play a file back (AVPlayer).
 *
 * The Dart side is `lib/services/audio/ohos_audio_backend.dart`; the channel
 * surface is deliberately tiny so the two stay in step.
 */

import {
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodResult,
  MethodChannel,
  EventChannel,
  EventSink,
  StreamHandler,
} from '@ohos/flutter_ohos';
import abilityAccessCtrl, { Permissions } from '@ohos.abilityAccessCtrl';
import bundleManager from '@ohos.bundle.bundleManager';
import fs from '@ohos.file.fs';
import { media } from '@kit.MediaKit';
import { BusinessError } from '@kit.BasicServicesKit';

const TAG = 'AiEnglishTalkAudio';

const MESSAGE_CHANNEL = 'ai_english_talk/audio';
const EVENT_CHANNEL = 'ai_english_talk/audio/events';

const MIC_PERMISSION: Permissions = 'ohos.permission.MICROPHONE';

/**
 * Bridges AVPlayer's callback-based completion event onto the Flutter
 * EventChannel.
 */
class AudioEventSink implements StreamHandler {
  private events: EventSink | null = null;

  onListen(args: ESObject, events: EventSink): void {
    this.events = events;
  }

  onCancel(args: ESObject): void {
    this.events = null;
  }

  /** Report that a playback run reached its end on its own. */
  playbackCompleted(): void {
    this.events?.success('playbackCompleted');
  }

  /**
   * Report that playback could not start or died mid-way.
   *
   * Without this the Dart side keeps believing something is playing, so the
   * bubble stays on "stop" forever and the next tap just stops nothing.
   */
  playbackFailed(message: string): void {
    this.events?.success(`playbackFailed:${message}`);
  }
}

export default class AiEnglishTalkAudioPlugin implements FlutterPlugin {
  private channel: MethodChannel | null = null;
  private eventChannel: EventChannel | null = null;
  private sink: AudioEventSink = new AudioEventSink();

  private recorder: media.AVRecorder | null = null;
  private recorderFile: fs.File | null = null;
  private recorderPath: string = '';

  private player: media.AVPlayer | null = null;
  /** AVPlayer reads from an `fd://` source; this is the open handle behind it. */
  private playerFile: fs.File | null = null;
  /** Guards against the `complete` callback of a previous track stopping a new one. */
  private playerGeneration: number = 0;

  getUniqueClassName(): string {
    return 'AiEnglishTalkAudioPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), MESSAGE_CHANNEL);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        this.handle(call, result);
      },
    });

    this.eventChannel = new EventChannel(binding.getBinaryMessenger(), EVENT_CHANNEL);
    this.eventChannel.setStreamHandler(this.sink);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    this.eventChannel?.setStreamHandler(null);
    this.eventChannel = null;
    this.releaseRecorder();
    this.releasePlayer();
  }

  private handle(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'hasPermission':
        this.hasPermission().then((granted: boolean) => {
          result.success(granted);
        }).catch((error: BusinessError) => {
          console.error(`${TAG} hasPermission failed: ${error.message}`);
          result.success(false);
        });
        break;
      case 'startRecording':
        this.startRecording(call.argument('path') as string)
          .then((granted: boolean) => result.success(granted))
          .catch((error: BusinessError) => {
            console.error(`${TAG} startRecording failed: ${error.message}`);
            result.error('RECORD_START_FAILED', error.message, null);
          });
        break;
      case 'stopRecording':
        this.stopRecording(call.argument('cancel') === true)
          .then((path: string) => result.success(path))
          .catch((error: BusinessError) => {
            console.error(`${TAG} stopRecording failed: ${error.message}`);
            result.error('RECORD_STOP_FAILED', error.message, null);
          });
        break;
      case 'play':
        this.play(call.argument('path') as string)
          .then(() => result.success(null))
          .catch((error: BusinessError) => {
            console.error(`${TAG} play failed: ${error.message}`);
            result.error('PLAY_FAILED', error.message, null);
          });
        break;
      case 'stop':
        this.stop()
          .then(() => result.success(null))
          .catch((error: BusinessError) => {
            console.error(`${TAG} stop failed: ${error.message}`);
            result.success(null);
          });
        break;
      case 'dispose':
        this.releaseRecorder();
        this.releasePlayer();
        result.success(null);
        break;
      default:
        result.notImplemented();
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // Permission
  // ---------------------------------------------------------------------------

  /**
   * Returns whether capture is allowed, prompting the user when it is still
   * undecided. `requestPermissionsFromUser` only shows a dialog for permissions
   * that are not already granted or permanently denied, so calling it
   * unconditionally is safe and keeps the flow to one round trip.
   */
  private async hasPermission(): Promise<boolean> {
    const atManager = abilityAccessCtrl.createAtManager();
    const bundleInfo = await bundleManager.getBundleInfoForSelf(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION,
    );
    const tokenId = bundleInfo.appInfo.accessTokenId;

    const status = await atManager.checkAccessToken(tokenId, MIC_PERMISSION);
    if (status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
      return true;
    }

    const context = getContext(this);
    const requested = await atManager.requestPermissionsFromUser(context, [MIC_PERMISSION]);
    return requested.authResults.length > 0 && requested.authResults[0] === 0;
  }

  // ---------------------------------------------------------------------------
  // Recording
  // ---------------------------------------------------------------------------

  private async startRecording(path: string): Promise<boolean> {
    if (path === undefined || path === null || path.length === 0) {
      throw new Error('startRecording requires an output path');
    }
    if (!await this.hasPermission()) {
      return false;
    }

    await this.releaseRecorder();

    // AVRecorder cannot be handed a path: it writes to an already-open file
    // descriptor. `fd://` is the accepted way to declare that.
    this.recorderFile = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    this.recorderPath = path;

    const recorder = await media.createAVRecorder();
    this.recorder = recorder;

    const profile: media.AVRecorderProfile = {
      audioBitrate: 128000,
      audioChannels: 1,
      audioCodec: media.CodecMimeType.AUDIO_AAC,
      audioSampleRate: 16000,
      fileFormat: media.ContainerFormatType.CFT_MPEG_4A,
    };
    const config: media.AVRecorderConfig = {
      audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
      profile: profile,
      url: `fd://${this.recorderFile.fd}`,
    };

    await recorder.prepare(config);
    await recorder.start();
    return true;
  }

  /**
   * Stops capture and returns the output path, or an empty string when the
   * recording was cancelled or never started.
   */
  private async stopRecording(cancel: boolean): Promise<string> {
    const path = this.recorderPath;
    const recorder = this.recorder;

    if (recorder !== null) {
      try {
        if (recorder.state === 'started' || recorder.state === 'paused') {
          await recorder.stop();
        }
        await recorder.reset();
        await recorder.release();
      } catch (error) {
        // Already torn down (engine detached mid-recording); the file on disk is
        // still what the caller wants to know about.
        console.error(`${TAG} recorder teardown: ${(error as BusinessError).message}`);
      }
    }
    this.recorder = null;
    this.recorderPath = '';

    if (this.recorderFile !== null) {
      fs.closeSync(this.recorderFile);
      this.recorderFile = null;
    }

    if (cancel) {
      this.deleteQuietly(path);
      return '';
    }
    return path;
  }

  private releaseRecorder(): void {
    const recorder = this.recorder;
    this.recorder = null;
    this.recorderPath = '';
    if (recorder !== null) {
      recorder.release().catch((error: BusinessError) => {
        console.error(`${TAG} recorder release: ${error.message}`);
      });
    }
    if (this.recorderFile !== null) {
      try {
        fs.closeSync(this.recorderFile);
      } catch (error) {
        console.error(`${TAG} recorder fd close: ${(error as BusinessError).message}`);
      }
      this.recorderFile = null;
    }
  }

  private deleteQuietly(path: string): void {
    if (path === undefined || path === null || path.length === 0) {
      return;
    }
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (error) {
      console.error(`${TAG} unlink ${path}: ${(error as BusinessError).message}`);
    }
  }

  // ---------------------------------------------------------------------------
  // Playback
  // ---------------------------------------------------------------------------

  private async play(path: string): Promise<void> {
    if (path === undefined || path === null || path.length === 0) {
      throw new Error('play requires a file path');
    }
    await this.releasePlayer();

    const generation = ++this.playerGeneration;
    const player = await media.createAVPlayer();
    this.player = player;

    player.on('stateChange', (state: string) => {
      if (state === 'initialized') {
        // `prepare` is only legal from `initialized`, which is reached after the
        // source is set — hence doing it in the state callback rather than in
        // sequence after construction.
        player.prepare().catch((error: BusinessError) => {
          console.error(`${TAG} prepare: ${error.message}`);
        });
      } else if (state === 'prepared') {
        player.play().catch((error: BusinessError) => {
          console.error(`${TAG} play: ${error.message}`);
        });
      } else if (state === 'completed') {
        if (generation === this.playerGeneration) {
          this.sink.playbackCompleted();
        }
      }
    });

    player.on('error', (error: BusinessError) => {
      console.error(`${TAG} player error: ${error.message}`);
      // Surface the failure instead of leaving the UI stuck on "playing".
      if (generation === this.playerGeneration) {
        this.sink.playbackFailed(error.message ?? 'playback failed');
      }
    });

    // AVPlayer accepts `fd://` or a network address only — a plain `file://`
    // URL is rejected with errorCode 401 ("The input parameter is not fd:// or
    // network address"). Open the file ourselves and pass the descriptor.
    this.playerFile = fs.openSync(path, fs.OpenMode.READ_ONLY);
    player.url = `fd://${this.playerFile.fd}`;
  }

  private async stop(): Promise<void> {
    await this.releasePlayer();
  }

  private async releasePlayer(): Promise<void> {
    const player = this.player;
    this.player = null;
    // Bump the generation so a late `completed` from this player cannot be
    // reported against the next track.
    this.playerGeneration++;
    if (player === null) {
      return;
    }
    try {
      player.off('stateChange');
      player.off('error');
      if (player.state === 'playing' || player.state === 'paused' ||
          player.state === 'prepared' || player.state === 'completed') {
        await player.stop();
      }
      await player.release();
    } catch (error) {
      console.error(`${TAG} player release: ${(error as BusinessError).message}`);
    }
    if (this.playerFile !== null) {
      try {
        fs.closeSync(this.playerFile);
      } catch (error) {
        console.error(`${TAG} player fd close: ${(error as BusinessError).message}`);
      }
      this.playerFile = null;
    }
  }
}
