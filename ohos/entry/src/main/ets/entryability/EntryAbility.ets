import { FlutterAbility, FlutterEngine, Log } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import AiEnglishTalkAudioPlugin from '../plugins/AiEnglishTalkAudioPlugin';

export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)

    // Registered by hand: GeneratedPluginRegistrant.ets is rewritten by the
    // Flutter tool on every `pub get`/build from the plugin list in
    // pubspec.yaml, and this one is not a pub package — it lives in this repo.
    try {
      flutterEngine.getPlugins()?.add(new AiEnglishTalkAudioPlugin());
    } catch (e) {
      Log.e('EntryAbility', 'failed to register the audio plugin: ' + e);
    }
  }
}
