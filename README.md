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
hdc install -r build/ohos/hap/entry-default-signed.hap   # 鸿蒙
hdc shell aa start -a EntryAbility -b com.edwin.aienglishtalk

xcrun devicectl device install app --device <id> build/ios/iphoneos/Runner.app  # iOS
```

**iOS 侧载（不装 Xcode 也能装）**：打成 IPA 交给 Sideloadly / AltStore 等工具，

```sh
./tool/build_ipa.sh        # 未签名，输出 dist/AiEnglishTalk-<版本>-unsigned.ipa
```

包是**故意不签名**的 —— 侧载工具会用你自己的 Apple ID 在安装时重签，所以包本身不带任何证书。
个人（免费）账号 7 天过期，到期重新侧载一次。

也可以直接从 GitHub 下载（推送后由 Actions 自动构建）：

```
https://github.com/Edwin-wen/AiEnglishTalk/releases/tag/ios-ipa
```

> 签名用的 Team 是个人账号 `<TEAM_ID>`。`--signed` 出的包内嵌证书与设备 UDID，
> 只能自己用，`dist/` 已在 `.gitignore` 里。细节见
> [docs/platforms.md](docs/platforms.md#ios-打包成-ipa侧载用)。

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
tool/            env.sh（切 SDK）、prepare_ohos.sh（修复插件列表）、mock_gateway.py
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
