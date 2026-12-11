import fs from 'fs'
import path from 'path'
import { injectNativeModules } from 'flutter-hvigor-plugin';

// Two Flutter SDKs share this directory: the official one for Android/iOS, and
// the OHOS fork for HarmonyOS. Only the fork's `pub get` knows about the `ohos`
// platform, so after an official `pub get` — or a plain `flutter build apk` —
// `.flutter-plugins-dependencies` has no `plugins.ohos` key at all.
//
// The OHOS hvigor plugin reads it unguarded:
//
//   const ohosPlugins = JSON.parse(fileContent).plugins.ohos
//   const filteredPlugins = ohosPlugins.filter(p => p.native_build !== false)
//
// so `undefined.filter` kills the build with
// "TypeError: Cannot read properties of undefined (reading 'filter')".
// That is exactly the "build iOS/Android, then open DevEco" sequence.
//
// Repairing the list here keeps DevEco usable either way. It is a fallback, not
// the fix: an empty list registers no plugins, so run `tool/prepare_ohos.sh`
// (or `flutter build hap`) after switching pipelines to write the real one.
function ensureOhosPluginList(flutterProjectPath: string): void {
  const file = path.join(flutterProjectPath, '.flutter-plugins-dependencies')
  if (!fs.existsSync(file)) {
    return
  }
  try {
    const document = JSON.parse(fs.readFileSync(file, 'utf-8'))
    if (document?.plugins === undefined) {
      return
    }
    if (!Array.isArray(document.plugins.ohos)) {
      document.plugins.ohos = []
      fs.writeFileSync(file, JSON.stringify(document), 'utf-8')
      console.warn(
        '[flutter-ohos] .flutter-plugins-dependencies had no ohos plugin list ' +
        '(the last pub get used the official SDK); added an empty one so hvigor ' +
        'can build. Run `tool/prepare_ohos.sh` to populate the real list.',
      )
    }
  } catch (error) {
    console.warn('[flutter-ohos] could not repair .flutter-plugins-dependencies:', error)
  }
}

const flutterProjectPath = path.dirname(__dirname)
ensureOhosPluginList(flutterProjectPath)

injectNativeModules(__dirname, flutterProjectPath)
