# 三端构建与平台适配

AiEnglishTalk 的 `lib/` 由 **Android、iOS、鸿蒙** 共用同一份代码。
本文说明两套 Flutter 流水线、各端原生配置的落点，以及为了三端共存做过哪些取舍。

---

## 1. 两套 Flutter SDK（必须版本对齐）

官方 Flutter 至今不支持 OpenHarmony，鸿蒙能力来自社区 fork。本机装了两套：

| 用途 | 路径 | 版本 | Dart |
|---|---|---|---|
| Android / iOS | `~/ENV/flutter-sdk/flutter_official` | **3.44.9** | 3.12.2 |
| 鸿蒙 | `~/ENV/flutter-ohos` | **3.44.9+ohos-1.0.0** | 3.12.2 |

`+ohos-1.0.0` 是 SemVer 的 build metadata，**不参与版本优先级比较**：
`3.44.9+ohos-1.0.0` 的框架层就是上游 3.44.9。两者 Dart 都是 **3.12.2**，
所以 `pubspec.yaml` 里只写一条约束 `sdk: ^3.12.2`，`lib/` 不需要任何条件编译。

> 升级时**两个 SDK 必须一起升**。只升一边会立刻在 `pubspec.yaml` 的
> SDK 约束上炸掉，这是刻意的：宁可构建失败，也不要悄悄退化成两套语言集。

### 切换工具链

```sh
source tool/env.sh
use_official    # Android / iOS
use_ohos        # HarmonyOS
flutter_env     # 打印当前生效的工具路径与版本
```

`tool/env.sh` 同时把 `ohpm`、`hvigorw`、`hdc`、`adb` 放进 `PATH`，并把
`DEVECO_SDK_HOME` 钉到 DevEco Studio 自带的 SDK —— 缺这三样，鸿蒙工具链会报
"No Hmos SDK found"，即使 DevEco 装了也没用。

---

## 2. 三端构建命令

```sh
# Android
source tool/env.sh && use_official
flutter build apk --debug

# iOS（真机需要另行签名；模拟器/无签名构建用 --no-codesign）
source tool/env.sh && use_official
flutter build ios --debug --no-codesign

# HarmonyOS：一条命令完成 编译 + 安装 + 拉起
./tool/install_ohos.sh
# 等价于：
#   source tool/env.sh && use_ohos
#   ./tool/prepare_ohos.sh
#   flutter build hap --debug
#   hdc install -r build/ohos/hap/entry-default-signed.hap
#   hdc shell aa start -a EntryAbility -b com.edwin.aienglishtalk

# 只构建不安装
source tool/env.sh && use_ohos
flutter build hap --debug
# 产物（签名配置就位时）：build/ohos/hap/entry-default-signed.hap
# 未配置签名时：ohos/entry/build/default/outputs/default/entry-default-unsigned.hap
```

`tool/install_ohos.sh` 额外处理了两件事，手搓很容易漏：

- 先跑 `prepare_ohos.sh`。否则用官方 SDK `pub get` 过后，ArkTS 阶段会报
  `Cannot find module '<plugin>'`
- 遇到 `install version downgrade` 时自动 `bm uninstall -k`（保留数据）再装。

关于 versionCode：HAP 用的是 `pubspec.yaml` 的 `+N`（经 Flutter 工具转成 versionCode），
**不是** `ohos/AppScope/app.json5` 里的数字。两者不在同一量级时，DevEco 装过的设备会把
命令行包认成降级。现已把 build number 定成 `1000000`（`version: 1.0.0+1000000`），
与 app.json5 同级，因此可以直接覆盖安装：

| 场景 | 结果 |
|---|---|
| 设备 v1 → 装 v1000000 | ✅ |
| 设备 v1000000 → 再装 v1000000 | ✅（同版本可覆盖） |

同一个 build number 也作用于 Android 的 `versionCode` 和 iOS 的 `CFBundleVersion`，
三端保持一致。

### 鸿蒙签名

在 DevEco 里做过一次 **Automatically generate signature** 之后，证书材料落在：

```
ohos/.sign/sign-config.json5      # 引用 ~/.ohos/config/ 下的 .cer/.p12/.p7b
```

`hvigor` 会**自动发现**这个文件，因此：

- `ohos/build-profile.json5` 的 `signingConfigs` 保持 `[]` 即可，**不需要**把签名块
  抄进去 —— 那会把加密后的 store/key 密码写进会被提交的文件。
- 产物直接是**已签名**的：`build/ohos/hap/entry-default-signed.hap`
- `.sign/` 里是明文（DevEco 自家加密）的密码，已加入 `ohos/.gitignore`，**绝不可提交**。

> 换机器 / 换开发者账号时，新机器上需要重新在 DevEco 里生成一次签名；`.sign/` 是
> 本地产物，不随仓库走。

**包名必须与 profile 绑定的一致**：profile（`.p7b`）里写死了 `bundle-name` 和调试设备的
UDID 白名单。`ohos/AppScope/app.json5` 的 `bundleName` 或换设备都会让签名失败。本机实测：

| 项 | 值 |
|---|---|
| profile `bundle-name` | `com.edwin.aienglishtalk` |
| 真机 UDID（`bm get --udid`） | 必须出现在 profile 的 `debug-info.device-ids` 白名单里，否则签名无效 |

### iOS：debug 版不能从桌面启动（iOS 14+）

装到真机后点桌面图标，只会看到一行白底文字：

> In iOS 14+, debug mode Flutter apps can only be launched from Flutter tooling,
> IDEs with Flutter plugins or from Xcode.

**这不是配置错误，是 iOS 14 起的系统限制**，触发条件在引擎源码里写得很直白
（`engine/src/flutter/runtime/ptrace_check.h`）：

```c
#define TRACING_CHECKS_NECESSARY                     \
  (FML_OS_IOS || FML_OS_OHOS) && !TARGET_OS_SIMULATOR && \
      (FLUTTER_RUNTIME_MODE == FLUTTER_RUNTIME_MODE_DEBUG)
```

含义：

| 构建模式 | 真机 | 模拟器 |
|---|---|---|
| debug | ❌ 必须由调试器启动 | ✅ 随便启动 |
| profile | ✅ | ✅ |
| release | ✅ | ✅ |

**为什么**：iOS 14 禁止未附加调试器的进程使用 JIT。debug 版跑的是 JIT（`kernel_blob.bin`），
引擎启动前必须先用 ptrace 打开 tracing；做不到就渲染那段占位文字，接着 VM 启动会直接崩。
profile/release 是 AOT（`App.framework` 里是编译好的机器码），不需要 JIT，所以没有这个限制。

**处置，按场景选一个**：

```sh
# 1) 开发期：保持 debug + 工具链启动（有热重载）
flutter run -d <device-id>
#    或者用 Xcode 打开 ios/Runner.xcworkspace 点 Run
#    或者用带 Flutter 插件的 IDE

# 2) 想当普通 App 用：出 AOT 包再装
flutter build ios --release
xcrun devicectl device install app --device <device-id> build/ios/iphoneos/Runner.app
#    之后点桌面图标即可

# 3) 想脱离工具链但仍要 DevTools：profile（AOT，保留 VM Service）
flutter build ios --profile
```

> 给别人的手机装（TestFlight / Ad-hoc）**必须**用 release —— debug 包在别人手机上一律打不开。

> 工程里没有依赖 debug 的代码路径（无 `kDebugMode` 分支），所以 release 与 debug 行为一致。
> 唯一损失是：release 没有 VM Service，异常只会静默，排查问题要用 debug 或 profile。

### iOS 签名

`ios/Runner.xcodeproj/project.pbxproj` 里写的是 `DEVELOPMENT_TEAM` + `CODE_SIGN_STYLE = Automatic`，
`flutter build ios` 会自动取匹配的开发证书与描述文件。

仓库里**不写死任何 Team ID**（`DEVELOPMENT_TEAM` 留空），签谁的账号由每位开发者自己决定：

- 图形界面：Xcode → target `Runner` → **Signing & Capabilities** → 选你的 Team，Xcode 会把它写回 `project.pbxproj`
- 命令行：把 `ios/Runner.xcodeproj/project.pbxproj` 里三处 `DEVELOPMENT_TEAM = "";` 填成你的 Team ID

> 自己的 Team ID 可以这样查：
> `security find-identity -v -p codesigning` 拿到证书，再用
> `openssl x509 -noout -subject` 看 `OU=`，那就是 Team ID。
>
> 不要把这行提交回去 —— 它标识的是你的开发者账号。

实测产物：

- `codesign -dv` → `Authority=Apple Development: …`，标识 `com.edwin.aiEnglishTalk`
- 内嵌 profile 的 `ProvisionedDevices` 包含目标机 UDID（否则装不上）

装真机：`xcrun devicectl device install app --device <id> build/ios/iphoneos/Runner.app`

### iOS 打包成 IPA（侧载用）

```sh
./tool/build_ipa.sh                  # 未签名，输出 dist/AiEnglishTalk-<版本>-unsigned.ipa
./tool/build_ipa.sh --signed         # 用当前 DEVELOPMENT_TEAM 签名，仅自己设备用
```

默认出**未签名**包。这不是偷懒，而是侧载的正确形态：Sideloadly / AltStore 这类工具
会在安装时用**你自己的 Apple ID** 重签，所以包本身不该带任何人的证书。
个人（免费）账号签出来的描述文件 **7 天过期**，到期重新侧载一次即可。

> ⚠️ `--signed` 产出的包内嵌你的证书和描述文件（含设备 UDID），**绝不能**上传到公开仓库。
> `dist/` 已加入 `.gitignore`。本仓库的 GitHub Actions 只发布未签名包。

侧载的完整操作步骤（开发者模式、工具选择、信任证书、7 天续签）写在
[README 的「iOS 侧载安装」](../README.md#ios-侧载安装不用-xcode)。

**一个必须知道的坑**：`--no-codesign` 的**增量**构建会复用 DerivedData 里上次签名构建的产物。
实测残留的 `libswift_Concurrency.dylib` 仍带着上一次签名所用的开发者团队标识，
而 app 根目录还会留下 `embedded.mobileprovision` 和 `_CodeSignature`。发布这种包等于泄露账号信息。

所以脚本默认先 `flutter clean`，并在打包后做两道校验：

1. `codesign -dv` 必须报 `not signed at all`
2. 包里不能出现 `project.pbxproj` 里的 `DEVELOPMENT_TEAM`

两个校验任一不过就拒绝出包。确实想跳过 clean 用 `--no-clean`，但校验照样会拦。

> 已确认干净构建后，包内只剩 Apple 自己的签名信息（如 `libswift_Concurrency.dylib`
> 的 `TeamIdentifier=59GAB85EFG`），那属于系统运行时库，与本项目账号无关。

### GitHub Actions 自动出三端安装包

`.github/workflows/packages.yml` 在 `master` 有相关改动时（或手动触发）构建并把产物挂到
固定 tag 的 Release：

```
https://github.com/Edwin-wen/AiEnglishTalk/releases/tag/packages
```

| 平台 | 产物 | CI 里的做法 | 能直接装吗 |
|---|---|---|---|
| Android | `*.apk` | `ubuntu-latest` + JDK 17 + `flutter build apk --release` | ✅ release 构建，沿用 debug 签名可侧载 |
| iOS | `*-unsigned.ipa` | `macos-latest` + 最新稳定 Xcode + `tool/build_ipa.sh` | 需侧载工具重签 |
| 鸿蒙 | `*.hap` | **仅手动触发**，跑在自托管 macOS runner | ✅ 用本机 DevEco 签名 |

Flutter 统一钉 3.44.9（Dart 3.12.2），与本机工具链对齐。项目用 Swift Package Manager 管
Darwin 插件，没有 Podfile，所以 CI 里不需要 `pod install`。

**鸿蒙为什么不能跑在 GitHub 托管 runner 上**，两个硬阻塞：

1. **拿不到 SDK**。`flutter build hap` 需要 OHOS 版 Flutter（在 gitcode，不在 GitHub）
   加上 DevEco 的 HarmonyOS SDK（API 26）。公共镜像 `repo.huaweicloud.com/harmonyos/sdk/`
   里**只有 `SDK_2.1.1.22`**，现代 SDK 没有公开下载。
2. **签不了名**。`ohos/.sign/sign-config.json5` 里的 profile 同时绑定 bundleName 和具体设备的
   UDID，且按设计不进仓库。即便能构建，产出的也是装不上的未签名 HAP。

所以这个 job 用 `runs-on: [self-hosted, macOS]`，由你在自己 Mac 上注册 runner 后手动触发
（`workflow_dispatch` 勾选 `build_ohos`）。那台机器上工具链和签名材料都现成，产物直接可装。
平时不勾选，这个 job 会被跳过，不影响其它两端出包。

---

## 3. 包名（三端各自声明）

三端统一用 `com.edwin.aienglishtalk`：

| 平台 | 声明位置 | 值 |
|---|---|---|
| Android | `android/app/build.gradle.kts` 的 `namespace` / `applicationId` | `com.edwin.ai_english_talk`（历史值，未改） |
| iOS | `ios/Runner.xcodeproj/project.pbxproj` 的 `PRODUCT_BUNDLE_IDENTIFIER` | `com.edwin.aiEnglishTalk` |
| 鸿蒙 | `ohos/AppScope/app.json5` 的 `bundleName` | `com.edwin.aienglishtalk` |

> Android 用的是 `ai_english_talk`（下划线）而非 `aienglishtalk`：这已经是发布过
> 的 applicationId，改它会让已安装的用户变成两个 app。鸿蒙/iOS 是新建的标识符，
> 取驼峰/无分隔写法更符合各自生态的习惯。

---

## 4. 各端原生配置对照

网络是明文 HTTP 直连用户自己的局域网服务，所以三端都要显式放开明文流量。

| 能力 | Android | iOS | HarmonyOS |
|---|---|---|---|
| 网络权限 | `INTERNET`（AndroidManifest） | 无需声明 | `ohos.permission.INTERNET`（`module.json5`） |
| 明文 HTTP | `android:usesCleartextTraffic="true"` | `NSAppTransportSecurity → NSAllowsArbitraryLoads` | 默认允许（`networkSecurity.isCleartextPermitted()` 默认 `true`），无需声明 |
| 麦克风权限 | `RECORD_AUDIO`（运行时申请） | `NSMicrophoneUsageDescription` | `ohos.permission.MICROPHONE` + `reason` / `usedScene` |
| 局域网访问说明 | — | `NSLocalNetworkUsageDescription` | — |
| 应用名 | `android:label` | `CFBundleDisplayName` | `AppScope/.../string.json` 的 `app_name` |

**鸿蒙的 `reason` 是必需的**：`MICROPHONE` 属于 `user_grant` 权限，从 API 9 起
`requestPermissions` 必须带 `reason`（指向一个 string 资源）和 `usedScene`，否则
安装/运行期会报错。对应字符串在 `ohos/entry/src/main/resources/{base,zh_CN,en_US}/element/string.json`。

---

## 5. 插件选型：为什么音频要自己写

带原生代码的插件是鸿蒙生态的主要风险，纯 Dart 包无碍。本项目的依赖分三类：

### 5.1 三端都有实现（federated plugin）

| 包 | 鸿蒙实现 |
|---|---|
| `shared_preferences` | `shared_preferences_ohos` |
| `path_provider` | `path_provider_ohos` |

这两个在 `pubspec.yaml` 里作为**普通依赖**声明即可。官方 SDK 的 `pub get` 会
把它们记进 `.flutter-plugins-dependencies` 但**不会**注册到 Android/iOS；只有
OHOS 工具链的 `pub get` 会写出 `plugins.ohos` 列表并接进 hvigor。

### 5.2 鸿蒙没有可用实现：`record` / `audioplayers`

- `audioplayers`：pub.dev 上**没有** `audioplayers_ohos`。
- `record`：有 `record_ohos 1.0.0`，但它依赖 `record_platform_interface ^1.0.2`，
  而 `record` 7.x 用的是 2.x —— 接口不兼容，且两者又都与 `uuid ^4` 冲突。

所以 Android / iOS 继续用这两个插件，鸿蒙走**自带的 ArkTS 桥**：

```
lib/services/audio/audio_backend.dart          接口（三种能力：录、放、完成事件）
lib/services/audio/plugin_audio_backend.dart   Android / iOS（record + audioplayers）
lib/services/audio/ohos_audio_backend.dart     鸿蒙（MethodChannel）
ohos/entry/src/main/ets/plugins/
    AiEnglishTalkAudioPlugin.ets               ArkTS 侧（AVRecorder + AVPlayer）
```

上层 `AudioService`（音频缓存目录、base64 WAV 落盘、当前播放消息记账）是共享的，
放在平台无关的一侧。**新增平台时只需要实现那四个方法**，不用碰 UI 或状态层。

#### 鸿蒙音频桥的两个平台细节

真机联调时踩到的两处，都写进了 `AiEnglishTalkAudioPlugin.ets` 的注释：

1. **AVRecorder / AVPlayer 都不吃文件路径，只吃 `fd://`。**
   `player.url = 'file:///...'` 会被拒：`errorCode 401, "The input parameter is not
   fd:// or network address"`。必须自己 `fs.openSync()` 拿到 fd，再传 `fd://<fd>`，
   并在 release 时 `fs.closeSync()`。录放两侧都是这个规矩。

2. **失败必须走事件通道，不能只依赖 `play()` 的 future。**
   音源可能在被接受*之后*才失败（比如上面的 401），此时 `togglePlay()` 早已返回，
   Dart 侧仍认为“正在播放”，气泡会永远卡在停止图标。所以 ArkTS 侧在 `player.on('error')`
   里额外发一个 `playbackFailed:<msg>` 事件，Dart 侧把 `playbackCompleted` 的载荷从
   `void` 改成 `String?`（`null` 表示正常结束），`AudioService.playbackErrors` 再把它
   冒泡给 `ChatState` 显示成错误提示。

选择平台的分支写在 `AudioService._createBackend()`：

```dart
if (Platform.operatingSystem == 'ohos') return OhosAudioBackend();
return PluginAudioBackend();
```

> 不能用 `Platform.isOhos` —— 那个 getter 只在 OHOS fork 的 Dart SDK 里存在，
> 官方 SDK 编译时会直接报错。`operatingSystem == 'ohos'` 两边都能编译。

### 5.3 为什么不用 `material_ui`

`pubspec.yaml` 原本依赖 `package:material_ui`（Flutter 把 Material 拆成独立包后的
新家）。它**不能用于鸿蒙**：OHOS fork 给 `TargetPlatform` 增加了 `ohos` 枚举值，
而 `material_ui` / `cupertino_ui` 里大量 `switch (defaultTargetPlatform)` 是穷尽匹配，
编译期直接报：

```
Error: The type 'TargetPlatform' is not exhaustively matched by the switch cases
since it doesn't match 'TargetPlatform.ohos'.
```

OHOS fork 自带的 `package:flutter/material.dart` 是打过补丁的（39 个文件加了 `ohos` 分支），
官方 SDK 也照常提供 `package:flutter/material.dart`。所以三端统一用框架自带的
Material，去掉 `material_ui` 依赖 —— 这也是本仓库唯一一处为三端共存做的源码改动（仅 import）。

---

## 6. 两套 SDK 共用目录的坑

### 6.1 DevEco 报 `Cannot read properties of undefined (reading 'filter')`

`flutter pub get` 会生成 `.flutter-plugins-dependencies`。用**官方 SDK** 跑时它不知道
ohos 平台，写出的文件里**没有 `plugins.ohos`** 键；而 OHOS 侧的
`flutter_tools/hvigor/src/plugin/flutter-hvigor-plugin.ts` 是这样读的：

```ts
const ohosPlugins = JSON.parse(fileContent).plugins.ohos
const filteredPlugins = ohosPlugins.filter(plugin => plugin.native_build !== false)
```

对 `undefined` 直接 `.filter` → 崩。所以它只在"先构建 iOS/Android，再打开 DevEco"时出现。

**处置（两层）**：

1. `ohos/hvigorconfig.ts` 在 `injectNativeModules` 之前**自愈**：发现缺 `ohos` 键就补
   一个空数组并打印警告。保证 DevEco 永远能构建。
2. `tool/prepare_ohos.sh` 做**正确**的修复：用 OHOS SDK 跑一遍 `flutter pub get`，
   让插件列表真实生成。切换流水线后、或用 DevEco 打开 `ohos/` 之前跑一次。

> 自愈只补**空**列表，能救 DevEco 的 ArkTS 编译，但注册不到任何插件。本项目
> `path_provider_ohos` / `shared_preferences_ohos` 是**必须**注册的，所以两者缺不得。
>
> 另一个会咬人的状态：自愈补空列表后，`entry/src/main/ets/plugins/GeneratedPluginRegistrant.ets`
> 还留着上一次 OHOS 构建写的内容（引用 `shared_preferences_ohos` 等），而该模块此时没被任何
> `oh-package.json5` 依赖 —— ArkTS 编译期报 `Cannot find module 'shared_preferences_ohos'`。
> 这个文件**不要手工编辑或删除**，跑一次 `flutter build hap` 让工具重新生成即可。
>
> 实测通过的组合（2026-12-10）：
> 官方 `pub get` → `./tool/prepare_ohos.sh` → 在 `ohos/` 里 `hvigorw assembleHap` **构建成功**。

### 6.2 鸿蒙下 `flutter pub get` 返回 1

```
Got dependencies!
[!] No Hmos SDK found. Try setting the HOS_SDK_HOME environment variable.
```

退出码 1，但**依赖和 `.flutter-plugins-dependencies` 都已经写好了**（含 `ohos` 键）。
原因在 fork 收尾的自检 `updateLocalProperties(requireHarmonySdk: true)`：它拿的是另一条
SDK 解析路径，判空就抛错，而构建（`flutter build hap`）本身能正常找到 SDK。
SDK 是钉死的外部依赖，改不了。

**处置**：`tool/prepare_ohos.sh` 不吃这个退出码 —— 它先删旧文件，把 `pub get` 的退出码
降级成提示，最后**按结果判定**（文件存在且含 `ohos` 键才算成功）。真失败时文件根本写不出来。

### 6.3 `pubspec.lock` 里的镜像 URL

`PUB_HOSTED_URL=https://pub.flutter-io.cn` 会把 lockfile 里每个包的 `url:` 从
`https://pub.dev` 改写成镜像地址。**不要提交这个改动**：锁定的版本号一样，变的只是
下载源，提交了会把这个镜像钉进公开仓库：

```sh
git checkout -- pubspec.lock
```

---

## 7. 验证清单

### 构建（2026-12-10，本机实测）

- [x] `flutter analyze` 在**两套 SDK** 下均无 issue
- [x] `flutter test` 全部通过
- [x] `flutter build apk --debug` 成功（145 MB，`aapt2 badging` 确认包名与两项权限）
- [x] `flutter build ios --debug` 成功并自动签名
- [x] `flutter build hap --debug` 成功并输出 **signed** HAP（105 MB）
- [x] 官方 `pub get` → `prepare_ohos.sh` → 纯 hvigor 构建（`hvigorw assembleHap`）成功
- [x] 两套 SDK 对 `pubspec.lock` 的解析结果**完全一致**

### 真机（2026-12-10，本机实测）

鸿蒙（Mate 60 / OpenHarmony 7.0.0.111 / API 26）：

- [x] `hdc install` 成功，`aa start` 拉起，进程存活无崩溃
- [x] 登录页正常渲染（截图）
- [x] **完整文字对话**：登录 `POST /api/auth/login` → `POST /api/chat` → 气泡显示回复
      （经 `hdc rport` 反向隧道连到本机 mock 网关，`200`）
- [x] **完整语音链路**：长按录音（`AVRecorder` 实际写出 m4a）→ `POST /api/voice_chat`
      `200` → 收到 STT 文本与 TTS 音频 → 语音气泡渲染
- [x] **麦克风权限**：系统弹窗显示 `module.json5` 里配置的 `reason` 文案，允许后授权
- [x] **回放**：`AVPlayer` 状态机走通 `2(initialized) → 4(prepared) → 5(playing) → 8(completed)`，
      时长 600 ms 与音频一致，UI 播放态正常复位

iOS（iPhone 15 / iOS 18.3.1）：

- [x] `devicectl install` + `launch` 成功，进程存活
- [x] 登录页渲染正常（经 VM Service `debugDumpApp` 确认 widget 树含 `LoginPage`）
- [x] **本地音频回放**（`integration_test/audio_test.dart --plain-name playback`）：
      写入 WAV → 播放 → 完成事件触发、无错误、播放态复位

### 未验证 / 环境限制

- [ ] **iOS 网络联调**：调试机的 iPhone 当时没有可用网络（连 `example.com` 的 DNS 都失败，
      169.254.x 仅是 USB 链路），无法验证明文 HTTP 与局域网登录。属环境问题，非代码问题。
- [ ] **iOS 录音**：需要在真机上点系统麦克风授权弹窗，未在自动化里跑（`audio_test.dart`
      的 `records to a file` 用例已写好，手动执行时点「允许」即可）。
- [ ] **鸿蒙 `flutter test -d`**：OHOS fork 的工具链不支持该组合（报 `No Hmos SDK found`，
      其 `test` 命令未接入 ohos 设备）。因此鸿蒙的音频验证走的是**真实 UI 操作 +
      hilog 状态机**，不是 integration_test。

> 复现鸿蒙端联调：起 `python3 tool/mock_gateway.py --port 8091 --secret devsecret`，
> `hdc rport tcp:8091 tcp:8091`，在 App 里填 `127.0.0.1:8091` + 密钥 `devsecret`。
