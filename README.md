# AiEnglishTalk

本地大模型对话客户端，两个目标：**练英语口语**，以及**把语音/文字对话留在自己的机器上**。

Android、iOS、鸿蒙三端共用同一份 `lib/`，连的是自己局域网里的
`llama-server` + `voice_app` 网关，没有第三方服务。

```
手机 App ──HTTP(S)+Bearer──► voice_app (FastAPI, :8090)
                                  ├── faster-whisper  (STT)
                                  ├── kokoro-onnx     (TTS)
                                  └── llama-server    (:8080, 本机)
```

## 功能

- **语音优先**：主页默认语音输入，按住说话 → 转写 → 大模型回复 → 自动朗读
- **文字对话**：一键切到键盘输入，历史上下文随对话带上
- **逐条翻译**：语音条/文字旁一个「翻译」按钮，结果展开在气泡下方
- **多服务端**：可保存多个网关地址（局域网 IPv4 / IPv6 / 域名 / HTTPS 隧道）并切换
- **本地留存**：会话、消息、音频文件、译文都在本机，`shared_preferences` + 文件缓存

## 三端构建

两个 Flutter SDK 都钉在 **3.44.9**（Dart 3.12.2），所以 `lib/` 不需要任何条件编译：

| 平台 | SDK | 命令 | 产物 |
|---|---|---|---|
| Android | 官方 3.44.9 | `flutter build apk --debug` | `build/app/outputs/flutter-apk/app-debug.apk` |
| iOS | 官方 3.44.9 | `flutter build ios --release` | `build/ios/iphoneos/Runner.app` |
| 鸿蒙 | `~/ENV/flutter-ohos` 3.44.9+ohos-1.0.0 | `flutter build hap --debug` | `build/ohos/hap/entry-default-signed.hap` |

```sh
source tool/env.sh
use_official    # Android / iOS
use_ohos        # HarmonyOS
flutter_env     # 当前生效的工具链
```

**签名**在两端都已就位：

- 鸿蒙：在 DevEco 里做过一次 Automatically generate signature，证书材料落在 `ohos/.sign/`
  （已 gitignore，内含密码）。`hvigor` 自动读取它，所以 `build-profile.json5` 的
  `signingConfigs` 保持空数组、密码不进仓库，产物仍是 **signed** HAP。
- iOS：`project.pbxproj` 里是 `CODE_SIGN_STYLE = Automatic` + `DEVELOPMENT_TEAM`，
  `flutter build ios` 自动选证书。

装真机：

```sh
./tool/install_ohos.sh     # 鸿蒙：编译 + 安装 + 拉起，一条命令

xcrun devicectl device install app --device <id> build/ios/iphoneos/Runner.app  # iOS
```

**鸿蒙装真机**就用 `./tool/install_ohos.sh`（`--release` / `--no-launch` 可选）。
它替你处理了两个手搓容易踩的坑：

1. **插件列表要先修**。用官方 SDK 跑过 `pub get`（装 Android/iOS 时就会）之后，
   `.flutter-plugins-dependencies` 里没有 `ohos` 键，直接 `flutter build hap` 会在 ArkTS 阶段报
   `Cannot find module 'shared_preferences_ohos'`。脚本会先跑 `tool/prepare_ohos.sh`。
2. **versionCode 要对齐**。HAP 的 versionCode 取自 `pubspec.yaml` 的 `+N`，
   **不是** `ohos/AppScope/app.json5` 里的值。这两个数字不在同一量级时，
   命令行/CI 的包会被判成降级，`hdc install -r` 报 `install version downgrade`。
   现在 `pubspec.yaml` 写的是 `version: 1.0.0+1000000`，与 DevEco 用的 `1000000` 同级，
   可以直接覆盖安装。脚本仍保留了降级时的兜底（`bm uninstall -k` 保数据重装），
   以防哪天有人在 DevEco 里把 versionCode 调高。

**iOS 侧载（不用 Xcode）**：拿 IPA 交给 Sideloadly / AltStore 等工具签名安装，
完整步骤见 [iOS 侧载安装](#ios-侧载安装不用-xcode)。

### iOS 真机：debug 包点不开（iOS 14+）

装上 debug 包后点桌面图标，只会看到一行白底文字：

> In iOS 14+, debug mode Flutter apps can only be launched from Flutter tooling,
> IDEs with Flutter plugins or from Xcode.

**这不是配置错误**，是 iOS 14 起禁止未附加调试器的进程使用 JIT。debug 版跑的正是 JIT，
引擎启动前必须先通过 ptrace 打开 tracing，做不到就停在上面那句。profile/release 是 AOT
机器码，不需要 JIT，所以没这个限制。触发条件在引擎源码里写得很直白
（`engine/src/flutter/runtime/ptrace_check.h`）：

```c
#define TRACING_CHECKS_NECESSARY \
  (FML_OS_IOS || FML_OS_OHOS) && !TARGET_OS_SIMULATOR && \
      (FLUTTER_RUNTIME_MODE == FLUTTER_RUNTIME_MODE_DEBUG)
```

| 构建模式 | 真机 | 模拟器 |
|---|---|---|
| debug | ❌ 只能由调试器启动 | ✅ |
| profile | ✅ | ✅ |
| release | ✅ | ✅ |

按场景选一个：

```sh
# 开发期：debug + 工具链启动（保留热重载）
flutter run -d <device-id>
# 或 Xcode 打开 ios/Runner.xcworkspace 点 Run

# 当普通 App 用：出 AOT 包，之后点桌面图标即可
flutter build ios --release
xcrun devicectl device install app --device <device-id> build/ios/iphoneos/Runner.app

# 要脱离工具链但仍要 DevTools
flutter build ios --profile
```

两条注意：

- 给别人的手机装（TestFlight / Ad-hoc）**必须** release，debug 包在别人机上一律打不开。
- release 没有 VM Service，异常会静默；排查问题仍要用 debug 或 profile。

平台适配的完整说明（权限声明、包名、为什么音频要自己写、两套 SDK 的坑）见
[docs/platforms.md](docs/platforms.md)。

切回鸿蒙流水线后、或用 DevEco 打开 `ohos/` 之前，跑一次：

```sh
./tool/prepare_ohos.sh
```

它用 OHOS SDK 重写 `.flutter-plugins-dependencies` 里的插件列表。不跑会触发
`Cannot read properties of undefined (reading 'filter')` —— 官方 SDK 的 `pub get`
不知道 ohos 平台，写出了没有 `plugins.ohos` 键的文件。

平台适配的完整说明（权限声明、包名、为什么音频要自己写、两套 SDK 的坑）见
[docs/platforms.md](docs/platforms.md)。

## iOS 侧载安装（不用 Xcode）

不需要开发者账号付费，也不需要装 Xcode：拿一个未签名 IPA，用侧载工具在安装时用你的
**个人 Apple ID** 现场重签。

### 1. 拿到 IPA

两种方式任选：

```sh
# 本地构建
./tool/build_ipa.sh        # -> dist/AiEnglishTalk-<版本>-unsigned.ipa
```

或者直接从 GitHub 下载（`master` 有相关改动时由 Actions 自动构建，同一页还提供 Android APK）：

```
https://github.com/Edwin-wen/AiEnglishTalk/releases/tag/packages
```

> 包是**故意不签名**的。侧载工具会在安装时重签，所以包本身不带任何证书 —— 这既让它能装到
> 你的设备上，也避免把别人的证书和设备 UDID 传出去。

### 2. 准备设备

1. 用数据线把 iPhone 连到电脑，手机上点「信任此电脑」，并保持解锁
2. **打开开发者模式**（iOS 16+ 必需）：
   设置 → 隐私与安全性 → 开发者模式 → 打开 → 按提示重启 → 重启后再确认一次
   - 如果设置里**找不到**这一项：先用侧载工具尝试安装一次（或把设备连一次装有 Xcode 的 Mac），
     这个开关才会出现

### 3. 用侧载工具安装

以 **Sideloadly**（Windows / macOS 都有）为例：

1. 安装并打开 Sideloadly
2. 确认左上角识别到了你的 iPhone
3. 把 `.ipa` 拖进 Sideloadly 的 IPA 框（或点 IPA 图标选择文件）
4. 在 **Apple ID** 栏填你的 Apple ID
5. 点 **Start**，按提示输入密码；开了双重认证会要你填一次验证码
6. 等到出现 `Done` 即安装完成

**AltStore** 的区别：先在电脑装 AltServer、手机装 AltStore，
再用 AltStore 的 `My Apps → +` 选这个 IPA。它的好处是设备与电脑在同一 Wi-Fi 时，
每 7 天会自动帮你续签。

> 其他工具（Scarlet、ESign、Bullfrog Assistant 等）流程大同小异，本质都是「拿 Apple ID 重签」。

### 4. 信任开发者证书（首次必做）

设置 → 通用 → VPN 与设备管理 → **开发者 App** → 选中你的 Apple ID → 信任

不信任的话，点图标会提示「无法验证」或直接闪退。

### 5. 打开 App

桌面出现 **Ai English Talk**，点击即可。首次进入需要在登录页填服务端地址、端口、
访问密钥（见 [首次连接](#首次连接)）。

### 免费账号的限制

- **7 天过期**：到期后 App 打不开，重新侧载一次即可；AltStore 可在同一 Wi-Fi 下自动续签
- **同时最多 3 个**自签 App
- 证书只绑定你的 Apple ID 和这台设备，**别人要装得用他自己的账号签**

### 常见问题

| 现象 | 原因 / 处理 |
|---|---|
| 提示「无法验证 App」、闪退 | 没做第 4 步，去信任开发者证书 |
| 提示「Developer Mode disabled」 | 没开第 2 步的开发者模式 |
| 装完几天后突然打不开 | 7 天到期，重新侧载 |
| 安装时卡在 `Generating...` | 双重认证没填验证码，或网络问题 |
| 重装后数据没了 | 工具改了 Bundle ID（为避开冲突）。用原 Bundle ID 覆盖安装才会保留数据 |

> 仓库里不写死 Team ID，签名用你自己的开发者账号（在 Xcode 的 Signing & Capabilities 里选）。
> `--signed` 出的包内嵌证书与设备 UDID，只能自己用，`dist/` 已在 `.gitignore` 里。
> 细节见 [docs/platforms.md](docs/platforms.md#ios-打包成-ipa侧载用)。

## 首次连接

1. 服务端起 `llama-server` 与 `voice_app`，记下访问密钥（`AUTH_SECRET`）
2. App 登录页填地址（如 `192.168.1.10`）、端口（默认 `8090`）、密钥
3. 鉴权成功即进入主页；地址会被保存，下次启动自动校验

服务端接口与鉴权规范见 [docs/api_spec.md](docs/api_spec.md)，
页面与交互设计见 [docs/ui_design.md](docs/ui_design.md)。

## 目录

```
lib/
  models/        服务端配置、会话、消息
  services/      api_client（HTTP + IPv6 规范化）、storage、audio
    audio/       平台音频后端：Android/iOS 用插件，鸿蒙用 ArkTS 桥
  providers/     app_state（登录/多服务端）、chat_state（会话/收发/翻译）
  pages/         登录页、主页、配置页、气泡与输入栏
android/         Gradle 工程
ios/             Xcode 工程
ohos/            DevEco 工程 + 自带的 ArkTS 音频插件
integration_test/ 真机集成测试（音频回放、真实网络链路）
tool/            env.sh（切 SDK）、prepare_ohos.sh（修复插件列表）
                 install_ohos.sh（鸿蒙编译+安装）、build_ipa.sh、mock_gateway.py
docs/            接口、界面、实现计划、三端适配
backend/         Colab 部署脚本与 notebook
```

## 测试

```sh
flutter test      # 单元测试，两套 SDK 都能跑
flutter analyze
```

真机上的集成测试（需要先起 mock 网关，见下）：

```sh
# 无需网络的音频回放验证
flutter test integration_test/audio_test.dart -d <device> --plain-name playback

# 真实网络链路：登录 / 会话 / 翻译 / 语音上传
python3 tool/mock_gateway.py --port 8091 --secret devsecret &
hdc rport tcp:8091 tcp:8091        # 鸿蒙：把 Mac 端口映射到设备本地
flutter test integration_test/live_network_test.dart -d <device> \
  --dart-define=MOCK_HOST=169.254.12.251 --dart-define=MOCK_PORT=8091
```

`tool/mock_gateway.py` 是标准库实现的假网关，只覆盖 App 实际调用的五个接口，
用来在没有 `llama-server` / `faster-whisper` / `kokoro-onnx` 的机器上验证客户端。

> 鸿蒙侧 `flutter test -d` 不被 OHOS fork 支持（其 `test` 命令未接入 ohos 设备），
> 鸿蒙的联调走真实 UI：`hdc rport` + 手动输入 `127.0.0.1:8091`。

## License

见 [LICENSE](LICENSE)。
