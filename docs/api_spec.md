# AiEnglishTalk 服务端接口与鉴权规范

本文档定义 `~/Application/local_llm/voice_app` 对外提供的 HTTP 接口规范、双栈网络配置及鉴权机制。

---

## 1. 网络与部署规范

### 1.1 双栈监听（局域网 IPv4 + IPv6）
- 修改 `~/Application/local_llm/start_voice.sh` 默认监听参数：
  - `HOST="${VOICE_HOST:-::}"`
  - `PORT="${VOICE_PORT:-8090}"`
- 在 Linux 环境下，Uvicorn 绑定 `::`（IPv6 wildcard）会启用双栈 socket，同时接收 IPv4（`0.0.0.0:8090`）与 IPv6（`[::]:8090`）直连请求。
- 本地 `llama-server` 保持默认监听 `127.0.0.1:8080`，不直接暴露到外网/局域网，由 `voice_app` 统一代理与鉴权。

### 1.2 IPv6 URL 拼接规范
客户端与测试脚本在拼接服务端基础地址时必须遵循 RFC 3986：
- **IPv4**：`http://192.168.1.100:8090`
- **IPv6**（必须使用方括号包裹地址）：`http://[240e:3b1:xxxx::1]:8090` 或 `http://[fe80::1]:8090`
- **域名 / 本机**：`http://127.0.0.1:8090`、`http://[::1]:8090`

> 客户端输入处理规则：用户在登录页或配置页填写 IP 时，允许输入裸 IPv6（如 `240e:3b1:xxxx::1`）或已带方括号的 IPv6（如 `[240e:3b1:xxxx::1]`），客户端 `ApiClient` 自动检测冒号数量并规范化为 `[addr]:port` 格式。

### 1.3 CORS 配置
FastAPI 启用 `CORSMiddleware`：
- `allow_origins`: `["*"]`
- `allow_methods`: `["*"]`
- `allow_headers`: `["Authorization", "Content-Type"]`

---

## 2. 鉴权机制

### 2.1 环境变量与配置
| 环境变量 | 说明 | 默认值 |
|---|---|---|
| `AUTH_SECRET` | 预设访问密钥（API Key / 登录密码），同时参与 Token HMAC 签名 | 需显式配置（或本地生成持久化密钥文件 `voice_app/.auth_secret`） |
| `TOKEN_EXPIRE_HOURS` | Token 有效期（小时） | `168`（7 天） |
| `VOICE_HOST` | 服务监听地址 | `::` |
| `VOICE_PORT` | 服务监听端口 | `8090` |
| `LLM_URL` | 本机大模型 OpenAI 兼容接口地址 | `http://127.0.0.1:8080/v1/chat/completions` |
| `LLM_MODEL` | 本机大模型名称 | `Qwen4-35B-A3B` |

### 2.2 Token 签发与校验规则
1. 客户端通过 `POST /api/auth/login` 提交预设访问密钥 `api_key`。
2. 服务端使用常量时间比较（`hmac.compare_digest`）校验 `api_key` 与 `AUTH_SECRET` 是否一致。
3. 校验通过后，服务端生成无状态 HMAC-SHA256 Token：
   - Payload JSON：`{"iat": <unix_ts>, "exp": <unix_ts>, "nonce": "<random_hex>"}`
   - Token 格式：`<base64url(payload)>.<base64url(hmac_sha256(payload_b64, AUTH_SECRET))>`
4. **鉴权拦截范围**：
   - 白名单（免鉴权）：`GET /health`、`POST /api/auth/login`、`GET /`（现有本地测试网页可选保留或受限）。
   - 受保护接口：所有 `/api/*`（除 `/api/auth/login`）必须携带请求头：
     `Authorization: Bearer <access_token>`
   - 缺失请求头、格式错误、签名无效或已过期，统一返回 HTTP `401 Unauthorized`：
     ```json
     {
       "detail": "Invalid or expired token"
     }
     ```

---

## 3. 接口详细定义

### 3.1 健康检查
- **请求**：`GET /health`
- **鉴权**：无
- **成功响应（200 OK）**：
```json
{
  "status": "ok",
  "stt": true,
  "tts": true,
  "llm_model": "Qwen4-35B-A3B",
  "auth_required": true
}
```

---

### 3.2 密钥登录换取 Token
- **请求**：`POST /api/auth/login`
- **鉴权**：无
- **Headers**：`Content-Type: application/json`
- **请求体**：
```json
{
  "api_key": "your-preset-secret-key"
}
```
- **成功响应（200 OK）**：
```json
{
  "access_token": "eyJpYXQiOjE3OTY4Mj...",
  "token_type": "bearer",
  "expires_in": 604800,
  "server_info": {
    "llm_model": "Qwen4-35B-A3B",
    "stt": true,
    "tts": true
  }
}
```
- **错误响应**：
  - `401 Unauthorized`：密钥错误。

---

### 3.3 Token 校验与服务信息查询
- **请求**：`GET /api/auth/verify`
- **鉴权**：`Authorization: Bearer <access_token>`
- **成功响应（200 OK）**：
```json
{
  "valid": true,
  "expires_at": 1797428400,
  "server_info": {
    "llm_model": "Qwen4-35B-A3B",
    "stt": true,
    "tts": true
  }
}
```
- **错误响应**：
  - `401 Unauthorized`：Token 缺失、无效或已过期。

---

### 3.4 文字对话接口
- **请求**：`POST /api/chat`
- **鉴权**：`Authorization: Bearer <access_token>`
- **Headers**：`Content-Type: application/json`
- **请求体**：
```json
{
  "message": "Hello, how can I practice English speaking?",
  "history": [
    {"role": "user", "content": "Hi"},
    {"role": "assistant", "content": "Hello! How can I help you today?"}
  ],
  "system_prompt": "Optional custom system prompt",
  "reasoning_effort": "off"
}
```
  - `message`（必填，string）：当前用户输入的文本。
  - `history`（可选，array）：历史消息列表（服务端截取最近若干轮，如 12 条）。
  - `system_prompt`（可选，string）：自定义系统提示词；未传或为空时使用服务端默认提示词。
  - `reasoning_effort`（可选，string）：默认 `"off"`。
- **成功响应（200 OK）**：
```json
{
  "reply": "You can practice by having short daily conversations on topics you enjoy.",
  "timings": {
    "llm_ms": 620
  }
}
```
- **错误响应**：
  - `400 Bad Request`：`message` 为空。
  - `401 Unauthorized`：未鉴权或 Token 失效。
  - `502 Bad Gateway`：本机 `llama-server` 调用异常或不可达。

---

### 3.5 语音对话接口
- **请求**：`POST /api/voice_chat`
- **鉴权**：`Authorization: Bearer <access_token>`
- **Headers**：`Content-Type: multipart/form-data`
- **Form 字段**：
  - `audio`（可选，File）：用户录音文件（支持 `.wav`、`.m4a`、`.aac`、`.webm` 等常见格式；由 `faster-whisper` 解码转写）。
  - `text`（可选，string）：当未上传 `audio` 时，可直接传文本以生成语音回复。
  - `voice`（可选，string）：Kokoro TTS 音色，默认 `"af_heart"`。
  - `speed`（可选，float）：语速倍率，默认 `1.0`（建议范围 `0.5` ~ `2.0`）。
  - `history`（可选，string）：JSON 字符串格式的历史对话数组，默认 `"[]"`。
  - `system_prompt`（可选，string）：自定义系统提示词。
  - `language`（可选，string）：STT 识别语言，默认 `"en"`（支持传 `"auto"` 自动检测）。
- **成功响应（200 OK）**：
```json
{
  "transcript": "How is the weather today?",
  "reply": "It looks sunny and mild today. Are you planning to go outside?",
  "audio_base64": "UklGRiQAAABXQVZFZm10...",
  "audio_format": "wav",
  "timings": {
    "stt_ms": 430,
    "llm_ms": 580,
    "tts_ms": 310
  }
}
```
  - 当录音未识别出有效语音（`transcript` 为空）时，返回 `200 OK` 且 `transcript: ""`、`reply: ""`、`audio_base64: ""`。
- **错误响应**：
  - `401 Unauthorized`：未鉴权或 Token 失效。
  - `502 Bad Gateway`：LLM 服务异常。
  - `503 Service Unavailable`：Whisper / Kokoro 模型仍在加载中。

---

### 3.6 文本翻译接口（用于语音条翻译）
- **请求**：`POST /api/translate`
- **鉴权**：`Authorization: Bearer <access_token>`
- **Headers**：`Content-Type: application/json`
- **请求体**：
```json
{
  "text": "It looks sunny and mild today. Are you planning to go outside?",
  "target_lang": "zh-CN",
  "source_lang": "auto"
}
```
  - `text`（必填，string）：待翻译文本（语音消息的转写文本或 AI 回复文本）。
  - `target_lang`（可选，string）：目标语言代码或名称，默认 `"zh-CN"`（如 `"zh-CN"` 简体中文、`"en"` 英文、`"ja"` 日文）。
  - `source_lang`（可选，string）：源语言，默认 `"auto"`。
- **成功响应（200 OK）**：
```json
{
  "source_text": "It looks sunny and mild today. Are you planning to go outside?",
  "target_lang": "zh-CN",
  "translated_text": "今天天气看起来晴朗温和。你打算出去吗？",
  "timings": {
    "llm_ms": 340
  }
}
```
- **错误响应**：
  - `400 Bad Request`：`text` 为空。
  - `401 Unauthorized`：未鉴权或 Token 失效。
  - `502 Bad Gateway`：本机 `llama-server` 翻译调用失败。
