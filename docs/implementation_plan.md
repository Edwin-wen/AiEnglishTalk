# AiEnglishTalk 本地大模型对话 App 实现计划

## 1. 项目基本信息

- **Flutter 项目路径**：`~/github/Edwin/AiEnglishTalk`
- **Flutter SDK 路径**：`~/ENV/flutter`
- **目标平台**：Android、iOS、鸿蒙（HarmonyOS）
  - **当前交付范围**：三端（Android / iOS / 鸿蒙）**均已构建通过**，共用同一份 `lib/`。
    Android 已完成端到端联调；iOS 与鸿蒙已完成构建与原生配置，待真机验证语音链路。
  - **平台适配细节**（两套 SDK、插件选型、权限声明、已知坑）见
    [platforms.md](platforms.md)。
- **本机大模型服务路径**：`~/Application/local_llm`
  - **大语言模型引擎**：`llama.cpp`（`Qwen4-35B-A3B`），默认监听 `127.0.0.1:8080`，提供 OpenAI 兼容接口（`/v1/chat/completions`）。
  - **语音与网关服务**：`voice_app/server.py`（FastAPI + `faster-whisper` STT + `kokoro-onnx` TTS），当前默认监听 `127.0.0.1:8090` 且尚未接入鉴权与翻译接口。

---

## 2. 总体架构设计

```text
+-----------------------------------------------------------------------+
|                  AiEnglishTalk Flutter App (Android 优先)              |
|  - 登录页 (IPv4 / IPv6 + 端口 + 访问密钥)                              |
|  - 主页 (侧边栏会话管理 + 对话区 + 语音条/翻译 + 默认语音/文字输入)     |
|  - 配置页 (多本地大模型服务切换 + 常规配置)                             |
+-----------------------------------+-----------------------------------+
                                    |
        局域网 IPv4 (192.168.x.x:8090) 或 IPv6 ([240e:...]:8090)
        HTTP + Authorization: Bearer <access_token>
                                    |
                                    v
+-----------------------------------------------------------------------+
|            服务端网关 (FastAPI / Uvicorn, 监听 [::]:8090 双栈)          |
|                                                                       |
|  +-----------------------+    +------------------------------------+  |
|  | 鉴权模块               |    | 业务接口层 (/api/*)                 |  |
|  | - POST /api/auth/login|--->| - GET  /api/auth/verify            |  |
|  | - HMAC-SHA256 Token   |    | - POST /api/chat        (文字对话)  |  |
|  | - 统一 401 拦截校验    |    | - POST /api/voice_chat  (语音对话)  |  |
|  +-----------------------+    | - POST /api/translate   (文本翻译)  |  |
|                               +----+--------------------------+----+  |
+------------------------------------|--------------------------|-------+
                                     |                          |
                     HTTP (127.0.0.1:8080/v1)          本地模型推理 (CPU)
                                     v                          v
+-----------------------------------------+    +------------------------+
| llama-server (Qwen4-35B-A3B)            |    | voice_app 本地语音引擎  |
| - 127.0.0.1:8080                        |    | - faster-whisper (STT) |
| - 对话生成 / 翻译推理                    |    | - kokoro-onnx (TTS)    |
+-----------------------------------------+    +------------------------+
```

### 核心设计要点
1. **双栈直连**：`voice_app` 监听 `[::]:8090`（Linux 双栈 socket），同时接受局域网 IPv4 与公网/局域网 IPv6 直连；`llama-server` 保持监听本地 `127.0.0.1:8080`，由服务端网关统一对外暴露鉴权后的 API，避免模型端口裸露。
2. **轻量高可靠鉴权**：采用预设访问密钥（`AUTH_SECRET`）登录换取 HMAC-SHA256 签名 Bearer Token，无需引入外部数据库即可实现防未授权访问与 Token 过期校验。
3. **跨平台分层架构**：将网络请求、本地存储、音频录制与播放封装在 `lib/services/`，为后续 iOS 与鸿蒙适配预留平台兼容边界。

---

## 3. Flutter 项目目录规划

```text
~/github/Edwin/AiEnglishTalk/
├── docs/                                  # 设计与实现文档
│   ├── implementation_plan.md
│   ├── api_spec.md
│   └── ui_design.md
├── android/                               # Android 原生工程配置（权限、明文流量等）
├── lib/
│   ├── main.dart                          # 应用入口、主题与启动路由（自动鉴权校验）
│   ├── models/
│   │   ├── server_profile.dart            # 服务端配置模型（名称、Host/IPv6、端口、密钥、Token）
│   │   ├── conversation.dart              # 会话模型（id、标题、创建时间、更新时间）
│   │   └── message.dart                   # 消息模型（角色、文字/语音类型、音频路径、时长、译文）
│   ├── services/
│   │   ├── api_client.dart                # HTTP 客户端（IPv6 [addr]:port 自动拼接、Bearer Token、401 处理）
│   │   ├── storage_service.dart           # 本地持久化（服务列表、当前配置、会话与消息、常规设置）
│   │   └── audio_service.dart             # 录音与音频播放封装（WAV/M4A 录制、Base64 WAV 解码播放）
│   ├── providers/
│   │   ├── app_state.dart                 # 全局状态（当前服务端、鉴权状态、TTS/翻译/输入模式等配置）
│   │   └── chat_state.dart                # 对话状态（会话列表、消息流、发送、录音、单条翻译状态）
│   └── pages/
│       ├── login_page.dart                # 登录页（IP/IPv6、端口、密钥连接与鉴权）
│       ├── home_page.dart                 # 主页（顶部标题、侧边栏、消息列表、底部输入栏）
│       ├── settings_page.dart             # 配置页（多服务端管理切换 + 常规配置）
│       └── widgets/
│           ├── app_drawer.dart            # 侧边栏（会话列表、新建/重命名/删除、底部个人配置按钮）
│           ├── message_bubble.dart        # 消息气泡（文字气泡、语音条、旁边翻译按钮与下方译文）
│           └── chat_input_bar.dart        # 底部输入栏（默认语音模式，一键切换文字模式）
├── test/                                  # 单元测试与 Widget 测试
└── pubspec.yaml                           # 依赖声明
```

---

## 4. 分阶段实施步骤

### 阶段 1：服务端双栈 + 鉴权 + 对话/翻译接口升级（`~/Application/local_llm`）
1. 升级 `voice_app/server.py`：
   - 新增 CORS 中间件，允许移动端/桌面端直连请求。
   - 实现基于 `AUTH_SECRET` 与 `TOKEN_EXPIRE_HOURS` 的 HMAC-SHA256 Token 签发与校验模块，提供 `POST /api/auth/login` 与 `GET /api/auth/verify`。
   - 对所有 `/api/*`（除 `/api/auth/login`）统一施加 Bearer Token 鉴权拦截，未认证或失效返回 `401`。
   - 新增 `POST /api/chat`（纯文字对话接口，透传上下文与可选 `system_prompt` 至本机 `Qwen4-35B-A3B`）。
   - 保持并完善 `POST /api/voice_chat`（支持常见移动端录音格式如 `.m4a` / `.wav` / `.aac` / `.webm`，返回 `transcript`、`reply`、`audio_base64`、`timings`）。
   - 新增 `POST /api/translate`（调用本机 `Qwen4-35B-A3B` 对指定文本翻译至目标语言，返回 `translated_text`）。
2. 升级 `start_voice.sh`：
   - 默认监听改为 `HOST="${VOICE_HOST:-::}"`，支持 IPv4 与 IPv6 双栈访问。
   - 支持读取配置/环境变量中的 `AUTH_SECRET`（未设置时提供明确提示或安全默认值），启动就绪后打印本机局域网 IPv4 与 IPv6 访问示例。

### 阶段 2：Flutter 项目初始化与 Android 平台配置
1. 使用 `~/ENV/flutter/bin/flutter` 在 `~/github/Edwin/AiEnglishTalk` 初始化 Flutter 工程（保留现有 `docs/`、`plan/` 与 `.git`）。
2. 配置 `pubspec.yaml` 核心依赖（HTTP 客户端、状态管理、本地持久化、录音与音频播放、路径管理、UUID 等）。
3. 配置 Android 原生工程：
   - `AndroidManifest.xml` 添加 `INTERNET`、`RECORD_AUDIO` 权限及 `android:usesCleartextTraffic="true"`（支持局域网 HTTP 直连）。
   - 检查 `minSdkVersion` 与录音/音频插件兼容要求，确保 Gradle 可正常构建 APK。

### 阶段 3：核心服务层与数据模型实现
1. 实现 `models/`：`ServerProfile`、`Conversation`、`Message` 及其 JSON 序列化逻辑。
2. 实现 `services/api_client.dart`：
   - URL 构建自动识别纯 IPv6 地址（如 `240e:...`）并规范化为 `http://[240e:...]:port`，兼容已带 `[]` 的 IPv6、IPv4 与域名。
   - 统一注入 `Authorization: Bearer <token>`，遇到 `401` 触发回调通知状态层重置登录态。
3. 实现 `services/storage_service.dart`：持久化服务配置列表、当前选中服务、会话列表、消息历史（含本地音频文件引用与译文缓存）以及常规配置项。
4. 实现 `services/audio_service.dart`：封装麦克风权限申请、录音启停与本地音频文件保存、Base64 WAV 解码落盘及播放器状态/进度监听。

### 阶段 4：页面与交互实现
1. 实现 `app_state.dart` 与 `chat_state.dart`：驱动登录验证、服务切换、会话增删改查、语音/文字消息发送、单条消息翻译与状态更新。
2. 实现 `login_page.dart`：地址（IPv4/IPv6/域名）、端口、密钥表单与连接登录反馈，以及启动自动鉴权检查。
3. 实现 `home_page.dart` 及子组件：
   - `app_drawer.dart`：顶部新建对话、会话列表管理、底部固定「个人配置」按钮跳转配置页。
   - `message_bubble.dart`：区分用户/AI 气泡；语音消息渲染语音条 + **旁边「翻译」按钮** + **语音条下方翻译结果区**。
   - `chat_input_bar.dart`：**默认语音模式**，支持与文字输入模式一键切换。
4. 实现 `settings_page.dart`：多本地大模型服务管理与一键切换、常规配置（目标翻译语言、TTS 音色/语速、默认输入模式、System Prompt、退出登录、清空记录）。

### 阶段 5：联调与 Android 验证
1. 服务端接口联调与权限边界验证。
2. Flutter 静态检查、单元测试与 Android 构建运行验证。

---

## 5. 验证清单

### 5.1 服务端验证
- [ ] `llama-server` 与升级后的 `voice_app` 正常启动，监听 `[::]:8090`。
- [ ] 使用 `127.0.0.1:8090`、局域网 IPv4（`<LAN_IP>:8090`）、IPv6（`[<IPv6>]:8090`）均可连通 `/health`。
- [ ] 未携带 Token 请求 `/api/chat`、`/api/voice_chat`、`/api/translate`、`/api/auth/verify` 均返回 `401 Unauthorized`。
- [ ] 提交错误密钥调用 `/api/auth/login` 返回 `401`；提交正确密钥返回有效 `access_token`。
- [ ] 携带有效 `Bearer <token>` 调用 `/api/chat`、`/api/voice_chat`、`/api/translate` 均正常返回结果。

### 5.2 Flutter 与 Android 验证
- [ ] 运行 `~/ENV/flutter/bin/flutter analyze` 无 error/warning。
- [ ] 运行 `~/ENV/flutter/bin/flutter test` 全部通过（涵盖 IPv6 URL 拼接、数据模型序列化、核心状态逻辑）。
- [ ] 运行 `flutter build apk --debug`（或真机/模拟器 `flutter run`）成功构建并安装到 Android。
- [ ] 端到端实测：
  1. 登录页输入局域网 IPv4 / IPv6 与端口、密钥，鉴权成功后进入主页。
  2. 主页默认处于语音输入模式，录音发送后收到 AI 语音回复并可正常播放。
  3. 点击语音条旁边的「翻译」按钮，在语音条正下方显示翻译结果。
  4. 切换底部输入栏至文字模式，发送文字对话并正常显示回复。
  5. 打开侧边栏新建/切换/删除会话，顶部会话标题同步更新。
  6. 点击侧边栏底部「个人配置」进入配置页，新增并切换另一个本地大模型服务地址，校验生效。
