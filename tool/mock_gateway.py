#!/usr/bin/env python3
"""Minimal mock of the AiEnglishTalk gateway, for on-device smoke tests.

It implements only the wire contract the app actually exercises — login, token
verify, text chat, translate, voice chat — with canned responses. That is enough
to prove the client's HTTP stack works on a real device (cleartext policy,
permissions, IPv4 handling) without needing `llama-server`, `faster-whisper` or
`kokoro-onnx`.

Standard library only; no third-party deps.

    python3 tool/mock_gateway.py --port 8090 --secret devsecret
"""

from __future__ import annotations

import argparse
import base64
import json
import struct
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = "mock-token-0123456789"


def _wav_bytes(seconds: float = 0.6, rate: int = 24000) -> bytes:
    """A silent 24 kHz 16-bit mono WAV, matching what the real TTS returns."""
    frames = int(rate * seconds)
    data = b"\x00\x00" * frames
    header = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVE"
    header += b"fmt " + struct.pack("<IHHIIHH", 16, 1, 1, rate, rate * 2, 2, 16)
    header += b"data" + struct.pack("<I", len(data))
    return header + data


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    secret = "devsecret"

    def log_message(self, fmt: str, *args) -> None:  # quieter test output
        print(f"[mock] {self.command} {self.path} -> {args[1] if len(args) > 1 else ''}")

    # -- helpers ------------------------------------------------------------
    def _send(self, status: int, payload: dict) -> None:
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _authorized(self) -> bool:
        return self.headers.get("Authorization", "") == f"Bearer {TOKEN}"

    def _read_json(self) -> dict:
        length = int(self.headers.get("Content-Length") or 0)
        if not length:
            return {}
        return json.loads(self.rfile.read(length) or b"{}")

    # -- routes -------------------------------------------------------------
    def do_GET(self) -> None:
        if self.path in ("/health", "/"):
            self._send(200, {"status": "ok", "mock": True})
        elif self.path == "/api/auth/verify":
            if not self._authorized():
                self._send(401, {"detail": "unauthorized"})
            else:
                self._send(200, {"valid": True, "server_info": self._info()})
        else:
            self._send(404, {"detail": "not found"})

    def do_POST(self) -> None:
        if self.path == "/api/auth/login":
            data = self._read_json()
            if data.get("api_key") != self.secret:
                self._send(401, {"detail": "invalid api key"})
                return
            self._send(
                200,
                {
                    "access_token": TOKEN,
                    "expires_in": 604800,
                    "server_info": self._info(),
                },
            )
        elif self.path == "/api/chat":
            if not self._authorized():
                self._send(401, {"detail": "unauthorized"})
                return
            data = self._read_json()
            self._send(200, {"reply": f"Mock reply to: {data.get('message', '')}"})
        elif self.path == "/api/translate":
            if not self._authorized():
                self._send(401, {"detail": "unauthorized"})
                return
            data = self._read_json()
            self._send(200, {"translated_text": f"译文：{data.get('text', '')}"})
        elif self.path == "/api/voice_chat":
            if not self._authorized():
                self._send(401, {"detail": "unauthorized"})
                return
            self._consume_multipart()
            audio = base64.b64encode(_wav_bytes()).decode()
            self._send(
                200,
                {
                    "transcript": "Hello from the mock gateway",
                    "reply": "This is a mock spoken reply.",
                    "audio_base64": audio,
                    "timings": {"stt_ms": 1, "llm_ms": 1, "tts_ms": 1},
                },
            )
        else:
            self._send(404, {"detail": "not found"})

    def _consume_multipart(self) -> None:
        """Drain a multipart upload so keep-alive stays in sync."""
        length = int(self.headers.get("Content-Length") or 0)
        if length:
            remaining = length
            while remaining > 0:
                chunk = self.rfile.read(min(65536, remaining))
                if not chunk:
                    break
                remaining -= len(chunk)

    @staticmethod
    def _info() -> dict:
        return {"llm_model": "mock-model", "stt": True, "tts": True}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8090)
    parser.add_argument("--secret", default="devsecret")
    args = parser.parse_args()

    Handler.secret = args.secret
    server = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"mock gateway on http://{args.host}:{args.port} (secret={args.secret})")
    server.serve_forever()


if __name__ == "__main__":
    main()
