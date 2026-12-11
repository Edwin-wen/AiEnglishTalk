# Google Colab 部署与域名穿透操作指引

本文档说明如何将 `AiEnglishTalk` 后端服务部署到 **Google Colab 免费 T4（15GB VRAM）**，并通过 Cloudflare Tunnel 让 Android 手机在公网直连使用，同时保留后续绑定自有域名（如腾讯云 `example.com`）的升级路径。

> **本文档与 `colab_deploy.ipynb` 的关系**：Notebook 的默认配置就是**免费 T4**：
> LLM 用 `qwen2.5:7b`（约 4.7GB，可完整装进 15GB 显存），Whisper 用 `small` + CPU int8。
> Cell 1 的 `LLM_MODEL` 还有一个 `auto（按显存与优先级自动选）` 选项，是留给 A100 / L4 / G4
> 这类大显存卡的 —— 它会按实际显存挑最大的、能完整装入的模型。**在 T4 上保持默认的
> `qwen2.5:7b` 即可**，不要改成 auto 之外的大家伙：35GB 的 Qwen4-35B 和 70B+ 模型都会 OOM。
> **固定域名部分（第四、五节）与显卡型号无关。**

---

## 一、架构说明：为什么继续用 Python，不用 Go 重写？

1. **耗时瓶颈在 AI 模型推理，不在 Web 框架**：一次语音对话的耗时绝大部分在 `Whisper`（语音识别）、`LLM` 推理和 `Kokoro`（语音合成），合计通常为 1~5 秒；FastAPI 处理路由和 Token 鉴权耗时不到 2ms，换成 Go 几乎没有感知差异。
2. **语音库强依赖 Python 生态**：后端直接进程内调用 `faster-whisper` 和 `kokoro-onnx`；如果用 Go 重写，仍需额外部署 Python 语音微服务或用 CGO 重写音素处理与推理逻辑，复杂度反而增加。
3. **Colab 原生面向 Python**：Colab 每次启动都是全新容器，直接通过 `pip install` 与 Python 启动服务最轻量、最稳定。

---

## 二、两种公网穿透方案对比

| 对比项 | 方案一：Cloudflare Quick Tunnel（本期默认） | 方案二：Cloudflare Named Tunnel（后续绑定自有域名） |
|---|---|---|
| **是否需要账号 / 改 DNS** | 不需要，零配置开箱即用 | 需要 Cloudflare 免费账号 + 将域名 NS 托管到 Cloudflare |
| **是否需要公网服务器 / VPS** | **不需要** | **不需要** |
| **访问地址** | 随机临时域名 `https://xxxx.trycloudflare.com` | 固定域名，如 `https://ai.example.com` |
| **Colab 重启后地址** | 会变化，需重新粘贴到 App 中 | **永久不变**，App 配置一次一直用 |
| **费用** | 免费 | 免费 |

---

## 三、方案一：Google Colab 免费 T4 快速部署（临时隧道）

### 1. T4 显存与模型搭配（15GB VRAM）
- **为什么不直接在免费 T4 上跑本地 `Qwen4-35B-A3B`？**
  - 本机的 `Qwen4-35B-A3B-UD-Q4_K_XL` 模型文件总计 **35GB**（加上 `mmproj` 约 35GB），本机之所以能跑，是因为使用了 **RTX 3060 12GB 显存 + 62GB 系统内存** 做 MoE 专家 CPU 卸载。
  - Google Colab 免费 T4 虽然有 **15GB 显存**，但系统内存仅有 **约 12.7GB**（显存 + 内存总计约 27.7GB），根本装不下 35GB 的 `Qwen4-35B-A3B` 权重，强行加载会直接 OOM 崩溃；即便强行更低量化也缺乏空闲内存。
  - 相比之下，`qwen2.5:7b`（约 4.7GB 显存）或 `qwen3:8b`（约 5GB 显存）可以**秒级加载并完整放进 T4 的 15GB 显存里 100% GPU 推理**，在免费版 2 核 CPU / 12.7GB 内存限制下最稳定、不会超时；若需要更高质量也可选 `qwen2.5:14b`（约 9GB，首次冷加载耗时更长）。
- **大语言模型（Ollama）**：默认 `qwen2.5:7b`（稳定 100% GPU 不超时；可在 Cell 1 下拉切换 `qwen3:8b` / `qwen2.5:14b`）。
- **语音识别（STT）**：`faster-whisper` `small` 模型（CPU `int8` 运行，不抢占 LLM 显存）。
- **语音合成（TTS）**：`kokoro-onnx`（CPU 运行，自动下载 `kokoro-v1.0.onnx` 与 `voices-v1.0.bin`）。

### 2. Colab 运行步骤（如何让 `.ipynb` 生效）
> **说明**：`colab_deploy.ipynb` 是 Jupyter Notebook 脚本，不会在本机电脑自动生效，需要上传到 Google Colab 网页并运行，才能在 Google 的 T4 GPU 服务器上拉起大模型和语音网关。

#### 第 1 步：在 Google Colab 打开 Notebook
1. 浏览器打开 [Google Colab](https://colab.research.google.com/) 并登录 Google 账号。
2. 点击 **文件 → 上传笔记本**，选择本机仓库中的 [colab_deploy.ipynb](file://~/github/Edwin/AiEnglishTalk/backend/colab_deploy.ipynb)（或在 Colab GitHub 页签直接加载你的仓库）。

#### 第 2 步：开启免费 T4 GPU
- 顶部菜单选择 **代码执行程序 → 更改运行时类型 → 硬件加速器选择 `T4 GPU` → 保存**。

#### 第 3 步：提供后端代码与密钥（二选一）
- **方式 A（推荐：从私有仓库自动拉取）**：
  1. 点击 Colab 最左侧栏的 **钥匙图标（Secrets）**，新增以下 2 条密钥并开启右侧「笔记本访问权限」开关：
     - `AUTH_SECRET`：自定义你的 App 登录密钥（例如 `MySecretKey2026`；若不配置，Cell 1 会使用默认占位密钥）。
     - `GITHUB_PAT`：填入具备该仓库 `Contents: Read-only` 权限的 Fine-grained PAT（**切勿写入代码或提交到仓库**）。Cell 3 会从 Secrets 安全读取并在内存中完成 `git clone`，随后立即清除认证 URL。
  2. Notebook Cell 1 的 `REPO_URL` 已默认预填为 `https://github.com/Edwin-wen/AiEnglishTalk.git`。
- **方式 B（不拉 GitHub，手动上传试跑）**：
  1. 点击 Colab 左侧 **文件夹图标** → 右键新建目录 `backend` → 将本机 [server.py](file://~/github/Edwin/AiEnglishTalk/backend/server.py) 与 [requirements.txt](file://~/github/Edwin/AiEnglishTalk/backend/requirements.txt) 上传到 `/content/backend/`。
  2. 把 Cell 1 的 `REPO_URL` 清空，第 3 格会自动读取 `/content/backend/server.py`。

#### 第 4 步：点击「全部运行」启动服务
1. 顶部菜单点击 **代码执行程序 → 全部运行**（或依次运行 Cell 1 ~ Cell 4）：
   - **Cell 1**：检查 T4 GPU 与读取配置参数。
   - **Cell 2**：安装并后台启动 Ollama，拉取 `qwen2.5:7b` 并验证 GPU 加载。
   - **Cell 3**：克隆仓库（或读取 `/content/backend/`），安装依赖并启动 `backend/server.py`（监听容器内部 `127.0.0.1:8090`），自动完成鉴权自检。
   - **Cell 4**：启动公网 HTTPS 隧道（首次运行全流程约需 3~5 分钟）。默认先尝试 Cloudflare Quick Tunnel；若遇 Colab 共享 IP 触发 `429` 限流，会自动降级为免账号 `localhost.run`（`https://xxxx.lhr.life`）或 `pinggy.io`（也可在 Secrets 配置 `CF_TUNNEL_TOKEN` 或 `NGROK_AUTHTOKEN` 彻底避免限流），并输出如下连接信息：
     ```text
     公网地址：https://xxxx-yyyy.trycloudflare.com（或 https://xxxx.lhr.life）
     端口：443（App 中可留空或填 443）
     访问密钥：<你的 AUTH_SECRET>
     ```

> **保持运行与回收说明**：只要 Colab 第 4 格保持运行状态，服务就持续在线；关闭页面或长时间闲置后 Colab 会回收容器，下次使用时重新打开 Notebook 点击「全部运行」即可（若在 Cell 1 开启 `USE_GOOGLE_DRIVE = True`，模型文件可缓存在 Google Drive 免重复下载）。

### 3. Android App 连接方式
1. 打开手机上的 **AiEnglishTalk**（在登录页，或已登录后进入 **侧边栏 → 个人配置 → 添加服务**）。
2. 填写：
   - **服务备注名**：`Google Colab T4`
   - **服务端地址**：粘贴 Cell 4 输出的 `https://xxxx-yyyy.trycloudflare.com`
   - **端口**：输入 `https://` 后会自动切为 `443`（也可留空）
   - **访问密钥**：填写你的 `AUTH_SECRET`
3. 点击「连接并登录」即可开始对话。配置页可同时保留「家里局域网服务」与「Google Colab」两套配置，随时切换。

---

## 四、方案二：后续绑定自有域名（腾讯云 `example.com` → `https://ai.example.com`）

当你测试通过、想把临时地址升级为永久固定域名时，按以下步骤操作（**全程 0 费用、无需任何公网服务器/VPS**）。

### 第 1 步：把腾讯云域名的 DNS 托管到 Cloudflare 免费版
> 域名购买和续费仍在腾讯云，只是把“域名解析服务器（NS）”交给 Cloudflare 管理。

1. 登录 [Cloudflare 控制台](https://dash.cloudflare.com/)，点击 **添加站点（Add a site）**，输入 `example.com`。
2. 套餐选择最底部的 **Free（0 元免费版）**。
3. Cloudflare 会扫描原有解析记录并给出 **2 个 Nameserver（名称服务器）**，例如：
   - `alice.ns.cloudflare.com`
   - `bob.ns.cloudflare.com`
4. 登录 **腾讯云控制台 → 域名注册 → 我的域名 → 点击 `example.com` → 修改 DNS 服务器**，改为“自定义 DNS”，填入上述 2 个地址并保存。
5. 等待约 5~30 分钟，Cloudflare 站点状态变为 **有效（Active）** 即可。

> **如果 `example.com` 已有国内备案主站**：在 Cloudflare 的 DNS 列表里，把原本主站记录的“橙色小云朵代理”点击关闭，改为**灰色云朵（仅 DNS）**，即可保持原主站直接走国内源站不受影响，仅让 `ai.example.com` 走 Cloudflare Tunnel。

### 第 2 步：创建 Cloudflare Tunnel 并获取 Tunnel Token
> **常见误区澄清**：**不要**去 Cloudflare 右上角「用户设置 → API 令牌」里创建 API Token，也不需要手动勾选各种 API 权限；Tunnel 专用 Token 是在创建隧道时自动生成的。

1. 登录 [Cloudflare 控制台](https://dash.cloudflare.com/)，在左侧菜单进入 **Networking → Tunnels**
   （直达链接：`https://dash.cloudflare.com/?to=/:account/tunnels`）。
   > 旧版界面在 **Zero Trust → Networks → Tunnels**；新界面已把 Tunnels 从 Zero Trust 挪到 **Networking** 下。
   > 若侧边栏找不到 Tunnels，直接用上面的直达链接。
2. 点击 **Create a tunnel** → 连接器类型选 **Cloudflared** → 输入隧道名称（如 `colab-ai-talk`）→ 保存。
3. 在「Install and run a connector」页面，操作系统任选 **Debian**（或 Linux），下方会出现一行安装命令，类似：
   ```bash
   sudo cloudflared service install eyJhIjoiNGQ5Mjdi...（很长一串 base64 字符）...
   ```
   其中 **`eyJ...` 开头的那一长串就是 `CF_TUNNEL_TOKEN`**，完整复制保存（**不要提交到 GitHub 仓库**）。

> **Token 结构自检**：Token 是 Base64(JSON)，解码后应含三个字段 —— `a`（Account ID）、`t`（Tunnel UUID）、`s`（Tunnel Secret）。
> 最近一次实测的 Token 解码结果（可直接对照你的）：
> ```json
> {"a": "<账户ID>", "t": "<隧道UUID>", "s": "<48字符密钥>"}
> ```
> 由于 `a`、`t`、`s` 齐全，该 Token 本身**是有效格式**。

### 第 3 步：配置公共主机名（新版中文界面叫「已发布的应用程序」）
> ⚠️ **新版界面既没有「Public Hostname」页签，也没有这个名字**，这就是你在 Cloudflare 里找不到它的原因。
> 官方把「Public hostname」重命名为 **Published application（已发布的应用程序）**，位置挪到了隧道的 **Routes（路由）** 页签。
> 参考官方文档：[Tunnel → Concepts → Routing](https://developers.cloudflare.com/tunnel/concepts/routing/)（原文：
> *"A published application is a hostname-to-service mapping… Public hostname — The domain or subdomain that users visit… Service — The local address where the application is running"*）。

#### 先认清 4 个选项，别选错

点击 **添加路由（Add route）** 后弹出的 4 个卡片，含义完全不同：

| 卡片（中文） | 英文 | 用途 | 你该选吗 |
| --- | --- | --- | --- |
| 🌐 **已发布的应用程序** | Published application | 把**公网域名**映射到本地服务，走 Cloudflare 边缘代理 | ✅ **选这个**（这就是老的 Public Hostname） |
| 🔒 私有主机名 | Private hostname | 给内网应用用，访问者必须装 WARP 客户端 | ❌ App 在手机上直连，装了也连不上 |
| 📡 私有 CIDR | Private CIDR | 映射一个内网 IP 网段（如 `10.0.0.0/24`） | ❌ 不是给单个 HTTP 服务用的 |
| ☁️ Workers VPC | Workers VPC | 让 Cloudflare Workers 访问私有服务 | ❌ 跟手机 App 无关 |

#### 具体填写

1. 进入 **Networking → Tunnels**，点进你的隧道（如 `colab-ai-talk`）。
2. 切到 **Routes（路由）** 页签 → 点击 **添加路由** → 选 **已发布的应用程序**。
3. 填写：
   - **子域（Subdomain）**：`ai`
   - **域（Domain）**：下拉选 `example.com`
   - **路径（Path）**：留空
   - **服务类型（Type）**：`HTTP`
   - **URL**：`127.0.0.1:8090`
     （若控件要求完整地址，则填 `http://127.0.0.1:8090` —— 官方要求 HTTP 服务带协议前缀）
4. 点击 **添加路由 / Add route** 保存。

保存后，Cloudflare 会**自动写入一条指向 `<隧道UUID>.cfargotunnel.com` 的 CNAME 解析，并自动签发 HTTPS 证书**
（官方原文：*"When you add a route through the dashboard, Cloudflare automatically creates a DNS record pointing the hostname to your tunnel subdomain (`<UUID>.cfargotunnel.com`)"*）。

> 配置完成后，DNS 里应出现 `ai.example.com → <隧道UUID>.cfargotunnel.com` 的 CNAME。
> 你的隧道 UUID 可在 **Tunnels → 隧道详情 → Overview** 里看到（形如 `c37db122-…`）。

**位置 B（旧版英文界面）**：在隧道详情的 **Public Hostname** 页签点击 **Add a public hostname**，字段同上。

> **怎么判断这一步做没做成功**：配好的话，`ai.example.com` 会有 DNS 解析记录。
> 在任意终端执行：
> ```bash
> dig +short ai.example.com
> ```
> 输出为空 ⇒ 路由未配置（或 DNS 还没生效）；输出 IP / CNAME ⇒ 已配置。

#### 为什么填 `127.0.0.1:8090`？没有公网服务器也能通吗？
可以，完全不需要公网服务器。这里的 `127.0.0.1:8090` 指的是 **Google Colab 容器内部的本地端口**，数据链路如下：

```text
Android 手机
   │  请求 https://ai.example.com（公网 HTTPS）
   ▼
Cloudflare 边缘节点（免费充当公网入口 + 自动签发 HTTPS 证书）
   │  经加密出站长连接转发（无需 Colab 拥有公网 IP）
   ▼
Google Colab 容器内的 cloudflared 进程
   │  转发给容器本机的 http://127.0.0.1:8090
   ▼
Google Colab 容器内的 backend/server.py (:8090) ──► Ollama (:11434)
```

### 第 4 步：在 Colab 中启用固定域名
无需修改任何代码：
1. 在 Colab 左侧 **Secrets（钥匙图标）** 中新增：
   - 名称：`CF_TUNNEL_TOKEN`
   - 值：粘贴第 2 步复制的 `eyJ...` 隧道令牌，开启笔记本访问权限。
2. 重新运行 Notebook Cell 4，Cell 会自动识别 `CF_TUNNEL_TOKEN` 并以 Named Tunnel 模式启动。
3. 在手机 App 中填入 `https://ai.example.com`（端口 `443` 或留空），之后每次 Colab 重启都无需再修改 App 地址。

> ⚠️ **第 2 步与第 3 步是两件事，缺一不可**：
> - 第 2 步的 Token 只负责「Colab 容器 ↔ Cloudflare 边缘」的**出站连接**
> - 第 3 步的 Routes 才负责「`ai.example.com` → 你的隧道」的**入站路由**
>
> 只填了 Token 没配 Routes 时：隧道日志会显示 `Registered tunnel connection`（看着像成功），
> 但访问 `https://ai.example.com` 依然打不开，因为边缘不知道这个域名该送给哪条隧道。

---

## 五、固定域名排障速查（实测流程）

按下面顺序逐条排除，每一步都有明确的「通过 / 不通过」判断依据。

### 检查 1：域名的 NS 是否已在 Cloudflare
```bash
dig +short NS example.com
```
- ✅ 期望输出 `xxx.ns.cloudflare.com.` / `yyy.ns.cloudflare.com.`（说明 NS 已托管成功）
- ❌ 输出还是腾讯云的 NS ⇒ 回第 1 步改 NS，等 5~30 分钟生效

### 检查 2：Token 是否能建立连接
在**任意能联网的机器**上（不必是 Colab）临时跑一下，验证 Token 本身有效：
```bash
cloudflared tunnel --no-autoupdate run --token "eyJhIjoi...你的Token..."
```
- ✅ 通过：日志出现 4 条 `Registered tunnel connection`（connIndex=0~3），随后弹出 `CONNECTIVITY PRE-CHECKS` 表格且 `SUMMARY: Environment is healthy`
- ❌ 不通过：报 `Unauthorized` / `invalid tunnel secret` ⇒ Token 错误或已被轮换，回第 2 步重新复制

### 检查 3：Routes 是否配置（**最容易漏的一步**）
```bash
dig +short ai.example.com
```
- ✅ 有输出 ⇒ 路由已配置（Cloudflare 自动写入的 CNAME 到 `<隧道UUID>.cfargotunnel.com`）
- ❌ 输出为空 ⇒ **Routes 没配**，回第 3 步

> 实测佐证：Token 能连上（检查 2 通过），但 `ai.example.com` 用
> `dig @1.1.1.1` / `dig @8.8.8.8` 均查不到任何记录，且泛解析探测（随机子域）同样为空
> ⇒ 说明该隧道当时**确实没有配置任何 ingress 路由**。

### 检查 4：确认路由是否真的下发到了隧道
配置好 Routes 后，在 cloudflared 日志里应能看到边缘推送配置：
```bash
grep -i "Updated to new configuration" /content/logs/cloudflared.log
```
- ✅ 有匹配行，且内容包含 `ai.example.com` 与 `http://127.0.0.1:8090`
- ❌ 完全没有这行 ⇒ 边缘从未推送过 ingress 配置，即 Routes 仍未生效

### 检查 5：端到端连通性（状态码即结论）
```bash
curl -I https://ai.example.com/health
```

下表的状态码含义均为**实测得到**（在本机用假源站 + 真实隧道分别制造 200 / 502 / 1033 三种场景）：

| 现象 | 含义 | 该做什么 |
| --- | --- | --- |
| `HTTP/2 200` | ✅ 全链路打通（手机 → Cloudflare → 隧道 → Colab:8090） | 无 |
| `HTTP 502` + `error code: 502` | 隧道**在线**，但源站 `127.0.0.1:8090` 没在监听 | 回 Colab 确认第 3 格跑完（`server.py` 起来了） |
| `HTTP 530` + `error code: 1033` | 隧道**没连上**（没有 cloudflared 在跑） | 回 Colab 确认 Cell 4 已运行；若容器被回收需重新「全部运行」 |
| `NXDOMAIN` / 解析为空 | 域名路由没配 | 回检查 3 |
| `HTTP 404` | 请求已到达你的服务，只是路径不对 | 检查 App 里填的地址是否少了 `/api` 之类 |
| `403` 且是 Cloudflare 拦截页 | 触发了 Zero Trust Access 策略 | 检查是否给该主机名加了 Access 应用，或改成 Bypass |

> **502 和 1033 的区别很重要**：前者说明「域名→隧道」这段是通的，问题在 Colab 里；
> 后者说明「域名→隧道」就断了，问题在隧道进程本身。

### 常见坑
| 现象 | 原因 | 处理 |
|---|---|---|
| 侧边栏找不到 Tunnels | 新版已从 Zero Trust 挪到 **Networking → Tunnels** | 用直达链接 `dash.cloudflare.com/?to=/:account/tunnels` |
| 在「添加路由」里选了「私有主机名」 | 私有主机名需要装 WARP 客户端才能访问 | 改选 **已发布的应用程序** |
| 找不到 Public Hostname | 新版改名为 **Routes → 添加路由 → 已发布的应用程序**（英文 Published application） | 见第 3 步 |
| Service URL 存不进去 | 新版要求带协议前缀 | 填 `http://127.0.0.1:8090` 而不是 `127.0.0.1:8090` |
| 隧道显示 Healthy 但域名打不开 | 只配了 Token 没配 Routes | 回第 3 步 |
| 配了 Route 但一重启 Colab 就 502 | Colab 容器被回收，`server.py` 没起 | 重新「全部运行」Notebook；域名不用改 |
| `dig` 查不到，但浏览器能打开 | 本地/运营商 DNS 缓存了旧的「无此记录」 | 换公共 DNS 查证：`dig @1.1.1.1 +short ai.example.com`；本机可 `sudo dscacheutil -flushcache` |
