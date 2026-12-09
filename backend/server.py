import asyncio
import base64
import hashlib
import hmac
import io
import json
import os
import re
import secrets
import shutil
import subprocess
import tempfile
import time
import traceback
import urllib.request
from pathlib import Path
from typing import Any, List, Optional

import numpy as np
import soundfile as sf
from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from faster_whisper import WhisperModel
from kokoro_onnx import Kokoro
from pydantic import BaseModel

APP_DIR = Path(__file__).resolve().parent
MODEL_BASE_DIR = Path(os.environ.get("MODEL_BASE_DIR", str(APP_DIR / "models")))
KOKORO_DIR = Path(os.environ.get("KOKORO_DIR", str(MODEL_BASE_DIR / "kokoro")))
WHISPER_MODEL_SPEC = os.environ.get("WHISPER_MODEL", "small").strip() or "small"
WHISPER_DOWNLOAD_ROOT = os.environ.get(
    "WHISPER_DOWNLOAD_ROOT", str(MODEL_BASE_DIR / "whisper")
)
WHISPER_DEVICE = os.environ.get("WHISPER_DEVICE", "cpu").strip() or "cpu"
WHISPER_COMPUTE_TYPE = (
    os.environ.get("WHISPER_COMPUTE_TYPE", "int8").strip() or "int8"
)
WHISPER_CPU_THREADS = int(
    os.environ.get("WHISPER_CPU_THREADS", str(min(8, os.cpu_count() or 4)))
)
AUTO_DOWNLOAD_KOKORO = os.environ.get("AUTO_DOWNLOAD_KOKORO", "1").strip() == "1"

KOKORO_RELEASE_BASE = (
    "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0"
)
AUTH_SECRET_FILE = APP_DIR / ".auth_secret"

LLM_URL = os.environ.get("LLM_URL", "http://127.0.0.1:8080/v1/chat/completions")
LLM_MODEL = os.environ.get("LLM_MODEL", "qwen2.5:7b")
TOKEN_EXPIRE_HOURS = int(os.environ.get("TOKEN_EXPIRE_HOURS", "168"))
SYSTEM_PROMPT = (
    "You are a friendly, natural native English conversation partner. "
    "Respond in clear, idiomatic spoken English. Keep replies concise (usually 1 to 3 sentences) "
    "so the conversation flows naturally. Do not use markdown, bullet points, emojis, or stage directions."
)


def _load_auth_secret() -> str:
    env_secret = os.environ.get("AUTH_SECRET", "").strip()
    if env_secret:
        return env_secret
    if AUTH_SECRET_FILE.exists():
        stored = AUTH_SECRET_FILE.read_text(encoding="utf-8").strip()
        if stored:
            return stored
    generated = secrets.token_hex(24)
    AUTH_SECRET_FILE.write_text(generated + "\n", encoding="utf-8")
    os.chmod(AUTH_SECRET_FILE, 0o600)
    return generated


AUTH_SECRET = _load_auth_secret()


def _ensure_kokoro_files() -> tuple[Path, Path]:
    KOKORO_DIR.mkdir(parents=True, exist_ok=True)
    onnx_path = KOKORO_DIR / "kokoro-v1.0.onnx"
    voices_path = KOKORO_DIR / "voices-v1.0.bin"
    targets = [
        (onnx_path, f"{KOKORO_RELEASE_BASE}/kokoro-v1.0.onnx"),
        (voices_path, f"{KOKORO_RELEASE_BASE}/voices-v1.0.bin"),
    ]
    for path, url in targets:
        if path.exists() and path.stat().st_size > 0:
            continue
        if not AUTO_DOWNLOAD_KOKORO:
            raise FileNotFoundError(f"Missing Kokoro model file: {path}")
        print(f"[VoiceApp] Downloading {path.name} from {url}...", flush=True)
        tmp_path = path.with_suffix(path.suffix + ".tmp")
        urllib.request.urlretrieve(url, tmp_path)
        tmp_path.replace(path)
    return onnx_path, voices_path


def _b64url_encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _b64url_decode(data: str) -> bytes:
    padding = "=" * (-len(data) % 4)
    return base64.urlsafe_b64decode((data + padding).encode("ascii"))


def create_token() -> tuple[str, int]:
    now = int(time.time())
    expires_in = TOKEN_EXPIRE_HOURS * 3600
    exp = now + expires_in
    payload = {"iat": now, "exp": exp, "nonce": secrets.token_hex(8)}
    payload_b64 = _b64url_encode(
        json.dumps(payload, separators=(",", ":")).encode("utf-8")
    )
    sig = hmac.new(
        AUTH_SECRET.encode("utf-8"),
        payload_b64.encode("ascii"),
        hashlib.sha256,
    ).digest()
    return f"{payload_b64}.{_b64url_encode(sig)}", exp


def verify_token(authorization: Optional[str] = Header(None)) -> dict[str, Any]:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Invalid or expired token")
    token = authorization[len("Bearer "):].strip()
    if "." not in token:
        raise HTTPException(status_code=401, detail="Invalid or expired token")
    payload_b64, sig_b64 = token.split(".", 1)
    expected_sig = _b64url_encode(
        hmac.new(
            AUTH_SECRET.encode("utf-8"),
            payload_b64.encode("ascii"),
            hashlib.sha256,
        ).digest()
    )
    if not hmac.compare_digest(sig_b64, expected_sig):
        raise HTTPException(status_code=401, detail="Invalid or expired token")
    try:
        payload = json.loads(_b64url_decode(payload_b64).decode("utf-8"))
    except Exception:
        raise HTTPException(status_code=401, detail="Invalid or expired token")
    exp = payload.get("exp")
    if not isinstance(exp, int) or exp < int(time.time()):
        raise HTTPException(status_code=401, detail="Invalid or expired token")
    return payload


class LoginRequest(BaseModel):
    api_key: str


class ChatRequest(BaseModel):
    message: str
    history: List[dict[str, Any]] = []
    system_prompt: Optional[str] = None
    reasoning_effort: str = "off"


class TranslateRequest(BaseModel):
    text: str
    target_lang: str = "zh-CN"
    source_lang: str = "auto"


app = FastAPI(title="AiEnglishTalk Voice & LLM Gateway")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["Authorization", "Content-Type"],
)

whisper_model: Optional[WhisperModel] = None
kokoro_model: Optional[Kokoro] = None


@app.on_event("startup")
def load_models():
    global whisper_model, kokoro_model
    is_local_dir = Path(WHISPER_MODEL_SPEC).is_dir()
    print(
        f"[VoiceApp] Loading Whisper '{WHISPER_MODEL_SPEC}' "
        f"({WHISPER_DEVICE} {WHISPER_COMPUTE_TYPE})...",
        flush=True,
    )
    whisper_kwargs: dict[str, Any] = {
        "device": WHISPER_DEVICE,
        "compute_type": WHISPER_COMPUTE_TYPE,
        "cpu_threads": WHISPER_CPU_THREADS,
        "local_files_only": is_local_dir,
    }
    if not is_local_dir:
        Path(WHISPER_DOWNLOAD_ROOT).mkdir(parents=True, exist_ok=True)
        whisper_kwargs["download_root"] = WHISPER_DOWNLOAD_ROOT

    whisper_model = WhisperModel(WHISPER_MODEL_SPEC, **whisper_kwargs)

    print("[VoiceApp] Loading Kokoro ONNX...", flush=True)
    onnx_path, voices_path = _ensure_kokoro_files()
    kokoro_model = Kokoro(str(onnx_path), str(voices_path))
    print("[VoiceApp] All voice models ready!", flush=True)


def clean_for_tts(text: str) -> str:
    text = re.sub(r"\*\*|\*|`|#+", "", text)
    text = re.sub(r"\s+", " ", text).strip()
    return text


def call_llm(messages: list, reasoning_effort: str = "off") -> str:
    body: dict[str, Any] = {
        "model": LLM_MODEL,
        "messages": messages,
        "temperature": 0.7,
        "max_tokens": 512,
    }
    if reasoning_effort and ":11434" not in LLM_URL:
        body["reasoning_effort"] = reasoning_effort
    payload = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(
        LLM_URL,
        data=payload,
        headers={"Content-Type": "application/json"},
    )
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with opener.open(req, timeout=120) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    content = (data["choices"][0]["message"].get("content") or "").strip()
    return content


def _build_messages(
    history: list,
    user_content: str,
    system_prompt: Optional[str] = None,
) -> list:
    prompt = (system_prompt or "").strip() or SYSTEM_PROMPT
    messages = [{"role": "system", "content": prompt}]
    for item in history[-12:]:
        if isinstance(item, dict) and item.get("role") in ("user", "assistant"):
            messages.append(
                {"role": item["role"], "content": str(item.get("content", ""))}
            )
    messages.append({"role": "user", "content": user_content})
    return messages


def _server_info() -> dict[str, Any]:
    return {
        "llm_model": LLM_MODEL,
        "stt": whisper_model is not None,
        "tts": kokoro_model is not None,
    }


@app.get("/")
def root():
    return {
        "service": "AiEnglishTalk Gateway",
        "health": "/health",
        **_server_info(),
    }


@app.get("/health")
def health():
    return {
        "status": "ok",
        "stt": whisper_model is not None,
        "tts": kokoro_model is not None,
        "llm_model": LLM_MODEL,
        "auth_required": True,
    }


@app.post("/api/auth/login")
def auth_login(req: LoginRequest):
    if not hmac.compare_digest(req.api_key.strip(), AUTH_SECRET):
        raise HTTPException(status_code=401, detail="Invalid API key")
    token, _ = create_token()
    return {
        "access_token": token,
        "token_type": "bearer",
        "expires_in": TOKEN_EXPIRE_HOURS * 3600,
        "server_info": _server_info(),
    }


@app.get("/api/auth/verify")
def auth_verify(payload: dict[str, Any] = Depends(verify_token)):
    return {
        "valid": True,
        "expires_at": payload["exp"],
        "server_info": _server_info(),
    }


@app.post("/api/chat")
def chat(req: ChatRequest, _: dict[str, Any] = Depends(verify_token)):
    message = req.message.strip()
    if not message:
        raise HTTPException(status_code=400, detail="Message cannot be empty")
    messages = _build_messages(req.history, message, req.system_prompt)
    t0 = time.perf_counter()
    try:
        reply = call_llm(messages, reasoning_effort=req.reasoning_effort)
    except Exception as e:
        traceback.print_exc()
        raise HTTPException(status_code=500, detail=f"LLM error: {e}")
    llm_ms = int((time.perf_counter() - t0) * 1000)
    return {
        "reply": reply,
        "timings": {"llm_ms": llm_ms},
    }


@app.post("/api/translate")
def translate(req: TranslateRequest, _: dict[str, Any] = Depends(verify_token)):
    text = req.text.strip()
    if not text:
        raise HTTPException(status_code=400, detail="Text cannot be empty")
    target = req.target_lang.strip() or "zh-CN"
    source = req.source_lang.strip() or "auto"
    lang_map = {
        "zh-CN": "Simplified Chinese",
        "zh": "Simplified Chinese",
        "en": "English",
        "ja": "Japanese",
        "ko": "Korean",
        "fr": "French",
        "de": "German",
        "es": "Spanish",
    }
    target_name = lang_map.get(target, target)
    source_hint = "" if source == "auto" else f" from {lang_map.get(source, source)}"
    messages = [
        {
            "role": "system",
            "content": (
                f"You are a precise translator. Translate the user's text{source_hint} "
                f"into {target_name}. Output ONLY the translated text without explanations or quotes."
            ),
        },
        {"role": "user", "content": text},
    ]
    t0 = time.perf_counter()
    try:
        translated = call_llm(messages, reasoning_effort="off")
    except Exception as e:
        traceback.print_exc()
        raise HTTPException(status_code=500, detail=f"LLM error: {e}")
    llm_ms = int((time.perf_counter() - t0) * 1000)
    return {
        "source_text": text,
        "target_lang": target,
        "translated_text": translated,
        "timings": {"llm_ms": llm_ms},
    }


def _decode_audio_to_float32(input_path: str) -> np.ndarray:
    with tempfile.NamedTemporaryFile(delete=False, suffix=".wav") as wav_tmp:
        wav_path = wav_tmp.name
    try:
        proc = subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-i",
                input_path,
                "-ar",
                "16000",
                "-ac",
                "1",
                "-f",
                "wav",
                wav_path,
            ],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(f"ffmpeg decode failed: {proc.stderr.strip()[-300:]}")
        audio_data, _ = sf.read(wav_path, dtype="float32")
        if audio_data.ndim > 1:
            audio_data = audio_data.mean(axis=1)
        return np.ascontiguousarray(audio_data, dtype=np.float32)
    finally:
        try:
            os.unlink(wav_path)
        except OSError:
            pass


def _transcribe_file(tmp_path: str, whisper_lang: Optional[str]) -> str:
    audio_input: Any = tmp_path
    if shutil.which("ffmpeg"):
        audio_input = _decode_audio_to_float32(tmp_path)
    segments, _ = whisper_model.transcribe(
        audio_input,
        language=whisper_lang,
        beam_size=1,
        vad_filter=True,
    )
    return " ".join(seg.text.strip() for seg in segments).strip()


def _synthesize_wav(tts_text: str, voice: str, speed: float) -> str:
    lang = "en-gb" if voice.startswith("b") else "en-us"
    samples, sample_rate = kokoro_model.create(
        tts_text, voice=voice, speed=speed, lang=lang
    )
    buf = io.BytesIO()
    sf.write(buf, samples, sample_rate, format="WAV")
    return base64.b64encode(buf.getvalue()).decode("ascii")


@app.post("/api/voice_chat")
async def voice_chat(
    audio: Optional[UploadFile] = File(None),
    text: Optional[str] = Form(None),
    voice: str = Form("af_heart"),
    speed: float = Form(1.0),
    history: str = Form("[]"),
    system_prompt: Optional[str] = Form(None),
    language: str = Form("en"),
    _: dict[str, Any] = Depends(verify_token),
):
    if whisper_model is None or kokoro_model is None:
        raise HTTPException(status_code=503, detail="Voice models are still loading")

    stt_ms = 0
    transcript = (text or "").strip()

    if audio is not None:
        t0 = time.perf_counter()
        raw_bytes = await audio.read()
        print(
            f"[VoiceApp] /api/voice_chat audio={audio.filename} bytes={len(raw_bytes)}",
            flush=True,
        )
        suffix = Path(audio.filename or "audio.webm").suffix or ".webm"
        with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as tmp:
            tmp.write(raw_bytes)
            tmp_path = tmp.name
        try:
            whisper_lang = (
                None if language.strip().lower() in ("", "auto") else language.strip()
            )
            transcript = await asyncio.to_thread(
                _transcribe_file, tmp_path, whisper_lang
            )
        except Exception as e:
            traceback.print_exc()
            raise HTTPException(status_code=500, detail=f"STT error: {e}")
        finally:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
        stt_ms = int((time.perf_counter() - t0) * 1000)

    if not transcript:
        return JSONResponse({
            "transcript": "",
            "reply": "",
            "audio_base64": "",
            "audio_format": "wav",
            "timings": {"stt_ms": stt_ms, "llm_ms": 0, "tts_ms": 0},
        })

    try:
        hist = json.loads(history)
        if not isinstance(hist, list):
            hist = []
    except Exception:
        hist = []

    messages = _build_messages(hist, transcript, system_prompt)

    t1 = time.perf_counter()
    try:
        reply = await asyncio.to_thread(call_llm, messages, "off")
    except Exception as e:
        traceback.print_exc()
        raise HTTPException(status_code=500, detail=f"LLM error: {e}")
    llm_ms = int((time.perf_counter() - t1) * 1000)

    t2 = time.perf_counter()
    tts_text = clean_for_tts(reply) or "Okay."
    try:
        audio_b64 = await asyncio.to_thread(_synthesize_wav, tts_text, voice, speed)
    except Exception as e:
        traceback.print_exc()
        raise HTTPException(status_code=500, detail=f"TTS error: {e}")
    tts_ms = int((time.perf_counter() - t2) * 1000)

    print(
        f"[VoiceApp] done stt={stt_ms}ms llm={llm_ms}ms tts={tts_ms}ms",
        flush=True,
    )

    return JSONResponse({
        "transcript": transcript,
        "reply": reply,
        "audio_base64": audio_b64,
        "audio_format": "wav",
        "timings": {"stt_ms": stt_ms, "llm_ms": llm_ms, "tts_ms": tts_ms},
    })


def main() -> None:
    import socket
    import uvicorn

    host = os.environ.get("VOICE_HOST", "::").strip() or "::"
    port = int(os.environ.get("VOICE_PORT", "8090"))

    if host == "::":
        sock = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        sock.bind(("::", port))
        sock.listen(128)
        sock.setblocking(False)
        config = uvicorn.Config(app, host=host, port=port)
        server = uvicorn.Server(config)
        server.run(sockets=[sock])
    else:
        uvicorn.run(app, host=host, port=port)


if __name__ == "__main__":
    main()
