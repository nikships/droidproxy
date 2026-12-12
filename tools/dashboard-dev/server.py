#!/usr/bin/env python3
"""
Local development server for the DroidProxy Usage Dashboard.

Mirrors ThinkingProxy's /droidproxy/dashboard/ contract:
  - GET  /droidproxy/dashboard/             -> src/Sources/Resources/dashboard/index.html
  - GET  /droidproxy/dashboard/<file>       -> static asset from Resources/dashboard/
  - ANY  /droidproxy/dashboard/api/<rest>   -> proxies to OMC with server-side omc_session cookie
  - GET  /droidproxy/dashboard/context.json -> sample DroidProxy context + /droidproxy/usage shape
  - GET  /droidproxy/dashboard/console      -> 302 redirect to OMC console with omc_session cookie

Dev-only simulation modes (via --state or GET /__dev/state?mode=...):
  - normal        : normal live OMC data + realistic quota windows (incl. Mistral PAYG + unavailable)
  - not_installed : context.omc.installed=false, API returns 503 reason="not_installed"
  - starting      : context.omc.installed=true, running=false, API returns 503 reason="starting"
  - failed        : context.omc.installed=true, running=false, API returns 503 reason="failed"
  - not_recording : context.omc.recording=false, history still readable
  - empty         : fresh install (0 requests, coverage.has_usage=false)
  - range_empty   : 0 requests in current window, coverage.has_usage=true
  - error         : API returns 500

Usage:
  python3 tools/dashboard-dev/server.py --port 8399 --omc-port 18420
  # or with password auth (non-demo OMC):
  python3 tools/dashboard-dev/server.py --port 8399 --omc-port 18420 --password dev-secret
"""

from __future__ import annotations

import argparse
import http.client
import http.cookiejar
import json
import mimetypes
import os
import posixpath
import sys
import threading
import time
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
DASHBOARD_DIR = REPO_ROOT / "src" / "Sources" / "Resources" / "dashboard"

VALID_MODES = (
    "normal",
    "not_installed",
    "starting",
    "failed",
    "not_recording",
    "empty",
    "range_empty",
    "error",
)

CONTENT_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".woff2": "font/woff2",
    ".json": "application/json; charset=utf-8",
}

CATALOG_MODELS = [
    {"id": "claude-fable-5-2", "name": "Fable 5.2", "provider": "claude"},
    {"id": "claude-fable-5.2", "name": "Fable 5.2", "provider": "claude"},
    {"id": "claude-opus-5-5", "name": "Opus 5.5", "provider": "claude"},
    {"id": "claude-opus-5.5", "name": "Opus 5.5", "provider": "claude"},
    {"id": "claude-sonnet-5-5", "name": "Sonnet 5.5", "provider": "claude"},
    {"id": "claude-sonnet-5.5", "name": "Sonnet 5.5", "provider": "claude"},
    {"id": "claude-haiku-5-5", "name": "Haiku 5.5", "provider": "claude"},
    {"id": "gpt-6.3-astra", "name": "GPT 6.3 Astra", "provider": "codex"},
    {"id": "gpt-6.2-sol", "name": "GPT 6.2 Sol", "provider": "codex"},
    {"id": "gpt-6.1-terra", "name": "GPT 6.1 Terra", "provider": "codex"},
    {"id": "gpt-6-luna", "name": "GPT 6 Luna", "provider": "codex"},
    {"id": "gemini-3.8-flash-high", "name": "Gemini 3.8 Flash (High)", "provider": "antigravity"},
    {"id": "gemini-4-argon-high", "name": "Gemini 4 Argon", "provider": "antigravity"},
    {"id": "gemini-4-carbon-high", "name": "Gemini 4 Carbon", "provider": "antigravity"},
    {"id": "gemini-4-hydrogen-xhigh", "name": "Gemini 4 Hydrogen", "provider": "antigravity"},
    {"id": "gemini-4-hydrogen", "name": "Gemini 4 Hydrogen", "provider": "antigravity"},
    {"id": "gemini-4-neon-xhigh", "name": "Gemini 4 Neon", "provider": "antigravity"},
    {"id": "ag-c55s-high", "name": "Claude Sonnet 5.5 (High)", "provider": "antigravity"},
    {"id": "ag-c55o-high", "name": "Claude Opus 5.5 (High)", "provider": "antigravity"},
    {"id": "grok-4.7", "name": "Grok 4.7", "provider": "grok"},
    {"id": "grok-4.7-build-fast", "name": "Grok 4.7 Fast", "provider": "grok"},
    {"id": "mistral-large-4", "name": "Mistral Large 4", "provider": "mistral"},
    {"id": "mistral-medium-3-5", "name": "Mistral Medium 3.5", "provider": "mistral"},
    {"id": "zai-glm-5-3", "name": "GLM 5.3 (Mistral)", "provider": "mistral"},
    {"id": "zai-glm-5-3-flash", "name": "GLM 5.3 Flash (Mistral)", "provider": "mistral"},
    {"id": "glm-5.3-flash", "name": "GLM 5.3 Flash (Mistral)", "provider": "mistral"},
]

SAMPLE_ACCOUNTS = [
    {
        "provider": "claude",
        "id": "claude-work.json",
        "label": "ops@acme-labs.example",
        "email": "ops@acme-labs.example",
        "disabled": False,
        "expired": False,
    },
    {
        "provider": "codex",
        "id": "codex-team-primary.json",
        "label": "ops@acme-labs.example",
        "email": "ops@acme-labs.example",
        "disabled": False,
        "expired": False,
    },
    {
        "provider": "codex",
        "id": "codex-team-secondary.json",
        "label": "eng@acme-labs.example",
        "email": "eng@acme-labs.example",
        "disabled": False,
        "expired": False,
    },
    {
        "provider": "codex",
        "id": "codex-standby.json",
        "label": "backup@acme-labs.example",
        "email": "backup@acme-labs.example",
        "disabled": True,
        "expired": False,
    },
    {
        "provider": "antigravity",
        "id": "antigravity-studio.json",
        "label": "Antigravity Ultra",
        "email": None,
        "disabled": False,
        "expired": False,
    },
    {
        "provider": "grok",
        "id": "xai-grok.json",
        "label": "research@acme-labs.example",
        "email": "research@acme-labs.example",
        "disabled": False,
        "expired": False,
    },
    {
        "provider": "mistral",
        "id": "mistral-org-primary",
        "label": "Mistral Vibe (acme)",
        "email": "ops@acme-labs.example",
        "disabled": False,
        "expired": False,
    },
]


def iso_utc(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def build_context(mode: str, payg_used: float = 108.4) -> dict:
    now = datetime.now(timezone.utc)

    def win(name: str, used: float, delta_seconds: int, overage_billed: bool = False) -> dict:
        reset_dt = now + timedelta(seconds=delta_seconds)
        obj = {
            "name": name,
            "used_percent": round(used, 1),
            "remaining_percent": round(max(0.0, 100.0 - used), 1),
            "resets_at": iso_utc(reset_dt),
            "resets_in_seconds": delta_seconds,
        }
        if overage_billed:
            obj["overage_billed"] = True
        return obj

    usage = {
        "generated_at": iso_utc(now),
        "accounts": [
            {
                "provider": "claude",
                "account": "ops@acme-labs.example",
                "id": "claude-work.json",
                "windows": [
                    win("5-Hour", 62.4, 2 * 3600 + 18 * 60),
                    win("Weekly", 41.0, 3 * 86400 + 11 * 3600),
                    win("Weekly (Opus)", 86.5, 3 * 86400 + 11 * 3600),
                ],
                "error": None,
                "as_of": iso_utc(now - timedelta(seconds=42)),
            },
            {
                "provider": "codex",
                "account": "ops@acme-labs.example",
                "id": "codex-team-primary.json",
                "windows": [
                    win("5-Hour", 28.0, 3 * 3600 + 44 * 60),
                    win("Weekly", 34.5, 4 * 86400 + 6 * 3600),
                ],
                "error": None,
                "as_of": iso_utc(now - timedelta(seconds=14)),
            },
            {
                "provider": "codex",
                "account": "eng@acme-labs.example",
                "id": "codex-team-secondary.json",
                "windows": [
                    win("5-Hour", 100.0, 47 * 60),
                    win("Weekly", 71.2, 2 * 86400 + 19 * 3600),
                ],
                "error": None,
                "as_of": iso_utc(now - timedelta(seconds=14)),
            },
            {
                "provider": "mistral",
                "account": "ops@acme-labs.example",
                "id": "mistral-org-primary",
                "windows": [
                    # Pay-as-you-go overage past 100%: must NOT look blocked (S7)
                    win("Monthly (Vibe)", payg_used, 18 * 86400, overage_billed=True),
                    win("Monthly (API)", 14.2, 18 * 86400, overage_billed=True),
                ],
                "error": None,
                "as_of": iso_utc(now - timedelta(seconds=95)),
            },
            {
                "provider": "grok",
                "account": "research@acme-labs.example",
                "id": "xai-grok.json",
                "windows": [],
                "error": "Could not refresh SuperGrok billing window",
                "as_of": iso_utc(now - timedelta(seconds=19)),
            },
        ],
    }

    installed = mode != "not_installed"
    running = mode not in ("not_installed", "starting", "failed")
    recording = False if mode == "not_recording" else True

    return {
        "version": "1.8.242",
        "omc": {
            "installed": installed,
            "running": running,
            "recording": recording,
            "version": "0.4.25" if installed else None,
            "consoleURL": "/droidproxy/dashboard/console",
        },
        "models": CATALOG_MODELS,
        "accounts": SAMPLE_ACCOUNTS,
        "usage": usage,
    }


def empty_omc_response(path: str, query: str, has_usage: bool) -> dict | None:
    now_ms = int(time.time() * 1000)
    qs = urllib.parse.parse_qs(query)
    preset = (qs.get("preset") or ["7d"])[0]
    dur = {"24h": 86400, "7d": 7 * 86400, "30d": 30 * 86400}.get(preset, 7 * 86400)
    window = {
        "preset": preset,
        "from": now_ms - dur * 1000,
        "to": now_ms,
        "bucket_ms": 21600000,
        "minutes": dur // 60,
        "complete": True,
        "open_end": False,
    }
    if path in ("/api/v1/management/dashboard", "/api/v1/management/dashboard/tail"):
        return {
            "window": window,
            "requests": {"total": 0, "success": 0, "failed": 0, "success_rate": 0, "series": []},
            "tokens": {"total": 0, "input": 0, "output": 0, "reasoning": 0, "cached": 0, "cache_read": 0, "cache_creation": 0, "series": []},
            "metrics": {"rpm": 0, "tpm": 0, "cache_rate": 0, "cost": 0, "cost_nanos": 0, "costed_requests": 0, "cost_source": "estimated", "cost_note": "", "avg_latency_ms": 0, "avg_ttft_ms": 0},
            "comparison": {"requests": 0, "tokens": 0, "cost_nanos": 0},
            "coverage": {"rollup_requests": 0, "detail_requests": 0, "pending_inbox": 0, "has_usage": has_usage},
            "partial_errors": [],
        }
    if path == "/api/v1/management/insights/cube":
        return {
            "window": window,
            "bucket_starts": [],
            "dims": {"keys": [], "call_points": [], "models": [], "providers": [], "credentials": []},
            "columns": ["bucket", "key", "call_point", "model", "provider", "credential", "requests", "failures", "input_tokens", "output_tokens", "reasoning_tokens", "cached_tokens", "cache_read_tokens", "cache_creation_tokens", "total_tokens", "latency_sum_ms", "ttft_sum_ms", "ttft_count", "cost_nanos", "priced_requests", "costed_requests", "net_tokens", "peak_tps_milli"],
            "rows": [],
            "previous_rows": [],
            "coverage": {"rollup_requests": 0, "detail_requests": 0},
        }
    if path == "/api/v1/management/trends/telemetry":
        return {
            "window": window,
            "group_by": "model",
            "summary": {"total_requests": 0, "success_requests": 0, "failed_requests": 0, "rate_limited_429": 0, "upstream_5xx": 0, "stream_truncated": 0, "other_failures": 0},
            "buckets": [],
            "groups": [],
            "series": [],
            "failure_groups": [],
        }
    if path == "/api/v1/usage/events":
        return {"window": window, "items": [], "next_cursor": "", "has_more": False, "limit": 15, "arrived_count": 0}
    if path == "/api/v1/management/identity-directory":
        return {"providers": [], "credentials": [], "archived_credentials": []}
    return None


class OMCSessionManager:
    def __init__(self, omc_host: str, omc_port: int, password: str | None = None):
        self.omc_host = omc_host
        self.omc_port = omc_port
        self.password = password
        self._lock = threading.Lock()
        self._cookie: str | None = None

    def get_cookie(self, force_refresh: bool = False) -> str:
        with self._lock:
            if self._cookie and not force_refresh:
                return self._cookie
            self._cookie = self._acquire_cookie()
            return self._cookie

    def _acquire_cookie(self) -> str:
        base = f"http://{self.omc_host}:{self.omc_port}"
        cj = http.cookiejar.CookieJar()
        opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cj))
        if self.password:
            payload = json.dumps({"password": self.password, "remember": True}).encode()
            req = urllib.request.Request(
                f"{base}/api/auth/login",
                data=payload,
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with opener.open(req, timeout=5) as r:
                r.read()
        else:
            with opener.open(f"{base}/api/auth/session", timeout=5) as r:
                r.read()
        for c in cj:
            if c.name == "omc_session":
                return c.value
        raise RuntimeError("OMC did not return an omc_session cookie")


class DevServerState:
    def __init__(self, omc_host: str, omc_port: int, password: str | None, mode: str):
        self.omc_host = omc_host
        self.omc_port = omc_port
        self.session = OMCSessionManager(omc_host, omc_port, password)
        self.mode = mode
        self.context_delay_ms = 0
        self.api_delay_ms = 0
        self.events_delay_ms = 0
        self.payg_used = 108.4
        self.mock_sse = False
        self._sse_cond = threading.Condition()
        self._sse_seq = 0

    def emit_usage(self) -> int:
        with self._sse_cond:
            self._sse_seq += 1
            self._sse_cond.notify_all()
            return self._sse_seq

    def wait_for_usage(self, last_seq: int, timeout: float = 15.0) -> int:
        with self._sse_cond:
            if self._sse_seq <= last_seq:
                self._sse_cond.wait(timeout=timeout)
            return self._sse_seq


def make_handler(state: DevServerState):
    class DashboardHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt: str, *args):
            sys.stderr.write(f"[dev] {self.command} {self.path} -> " + (fmt % args) + "\n")

        def send_json(self, status: int, obj: dict):
            body = json.dumps(obj).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            self._dispatch()

        def do_POST(self):
            self._dispatch()

        def do_PUT(self):
            self._dispatch()

        def do_PATCH(self):
            self._dispatch()

        def do_DELETE(self):
            self._dispatch()

        def _dispatch(self):
            parsed = urllib.parse.urlsplit(self.path)
            path = parsed.path

            if path == "/__dev/state":
                qs = urllib.parse.parse_qs(parsed.query)
                if "mode" in qs and qs["mode"][0] in VALID_MODES:
                    state.mode = qs["mode"][0]
                if "context_delay_ms" in qs:
                    state.context_delay_ms = max(0, int(qs["context_delay_ms"][0]))
                if "api_delay_ms" in qs:
                    state.api_delay_ms = max(0, int(qs["api_delay_ms"][0]))
                if "events_delay_ms" in qs:
                    state.events_delay_ms = max(0, int(qs["events_delay_ms"][0]))
                if "payg_used" in qs:
                    state.payg_used = float(qs["payg_used"][0])
                if "mock_sse" in qs:
                    state.mock_sse = qs["mock_sse"][0] in ("1", "true", "yes")
                    state.emit_usage()
                self.send_json(200, {
                    "mode": state.mode,
                    "context_delay_ms": state.context_delay_ms,
                    "api_delay_ms": state.api_delay_ms,
                    "events_delay_ms": state.events_delay_ms,
                    "payg_used": state.payg_used,
                    "mock_sse": state.mock_sse,
                })
                return

            if path == "/__dev/emit-usage":
                seq = state.emit_usage()
                self.send_json(200, {"emitted": seq})
                return

            if path in ("/", "/droidproxy/dashboard"):
                self.send_response(302)
                self.send_header("Location", "/droidproxy/dashboard/")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return

            if path == "/droidproxy/dashboard/context.json":
                if state.context_delay_ms > 0:
                    time.sleep(state.context_delay_ms / 1000.0)
                self.send_json(200, build_context(state.mode, payg_used=state.payg_used))
                return

            if path == "/droidproxy/dashboard/console":
                if state.mode in ("not_installed", "starting"):
                    self.send_json(503, {"error": "Oh My CPA isn't ready to open its console. Try again shortly."})
                    return
                try:
                    cookie = state.session.get_cookie()
                except Exception as exc:
                    self.send_json(503, {"error": f"Oh My CPA is unavailable: {exc}"})
                    return
                self.send_response(302)
                self.send_header("Location", f"http://{state.omc_host}:{state.omc_port}/")
                self.send_header("Set-Cookie", f"omc_session={cookie}; Path=/; HttpOnly; SameSite=Lax")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return

            if path.startswith("/droidproxy/dashboard/api/"):
                rest = path[len("/droidproxy/dashboard/api/"):]
                self._proxy_api("/api/" + rest, parsed.query)
                return

            if path.startswith("/droidproxy/dashboard/"):
                rel = path[len("/droidproxy/dashboard/"):] or "index.html"
                self._serve_static(rel)
                return

            self.send_json(404, {"error": "Not found"})

        def _serve_static(self, rel: str):
            norm = posixpath.normpath("/" + rel).lstrip("/")
            if not norm or norm.startswith("..") or "/.." in norm:
                self.send_json(403, {"error": "Invalid path"})
                return
            target = (DASHBOARD_DIR / norm).resolve()
            root = DASHBOARD_DIR.resolve()
            if not str(target).startswith(str(root) + os.sep) and target != root:
                self.send_json(403, {"error": "Invalid path"})
                return
            if not target.is_file():
                self.send_json(404, {"error": f"Missing asset: {norm}"})
                return
            data = target.read_bytes()
            ctype = CONTENT_TYPES.get(target.suffix.lower()) or mimetypes.guess_type(str(target))[0] or "application/octet-stream"
            self.send_response(200)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def _serve_mock_sse(self):
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream; charset=utf-8")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "close")
            self.end_headers()
            try:
                self.wfile.write(b": connected\n\n")
                self.wfile.flush()
                last_seq = state._sse_seq
                while state.mock_sse:
                    new_seq = state.wait_for_usage(last_seq, timeout=10.0)
                    if not state.mock_sse:
                        break
                    if new_seq > last_seq:
                        last_seq = new_seq
                        frame = f"event: usage\ndata: {{\"seq\":{new_seq}}}\n\n".encode("utf-8")
                        self.wfile.write(frame)
                        self.wfile.flush()
                    else:
                        self.wfile.write(b": keepalive\n\n")
                        self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError):
                return

        def _proxy_api(self, upstream_path: str, query: str):
            if state.api_delay_ms > 0:
                time.sleep(state.api_delay_ms / 1000.0)
            if state.mode == "not_installed":
                self.send_json(503, {"error": "Install the usage dashboard in DroidProxy Settings.", "reason": "not_installed"})
                return
            if state.mode == "starting":
                self.send_json(503, {"error": "Oh My CPA is starting. Try again shortly.", "reason": "starting"})
                return
            if state.mode == "failed":
                self.send_json(503, {"error": "Oh My CPA is unavailable. Check the usage dashboard button in DroidProxy Settings.", "reason": "failed"})
                return
            if state.mode == "error":
                self.send_json(500, {"error": "Simulated database query error (dev mode)."})
                return
            if upstream_path == "/api/v1/usage/live" and state.mock_sse:
                self._serve_mock_sse()
                return
            if state.mode in ("empty", "range_empty"):
                if upstream_path == "/api/v1/usage/live":
                    self.send_response(204)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                payload = empty_omc_response(upstream_path, query, has_usage=(state.mode == "range_empty"))
                if payload is not None:
                    self.send_json(200, payload)
                    return
            if upstream_path == "/api/v1/usage/events" and state.events_delay_ms > 0:
                qs = urllib.parse.parse_qs(query)
                if qs.get("cursor"):
                    time.sleep(state.events_delay_ms / 1000.0)

            length = int(self.headers.get("Content-Length") or "0")
            body = self.rfile.read(length) if length > 0 else None
            full_path = upstream_path + (f"?{query}" if query else "")

            for attempt in range(2):
                try:
                    cookie = state.session.get_cookie(force_refresh=(attempt == 1))
                except Exception as exc:
                    self.send_json(503, {"error": f"Oh My CPA is starting or unreachable: {exc}"})
                    return

                conn = http.client.HTTPConnection(state.omc_host, state.omc_port, timeout=30)
                try:
                    fwd_headers = {"Cookie": f"omc_session={cookie}"}
                    for hdr in ("Accept", "Content-Type", "If-None-Match", "Last-Event-ID"):
                        val = self.headers.get(hdr)
                        if val:
                            fwd_headers[hdr] = val
                    conn.request(self.command, full_path, body=body, headers=fwd_headers)
                    resp = conn.getresponse()
                    if resp.status == 401 and attempt == 0:
                        resp.read()
                        conn.close()
                        continue

                    self.send_response(resp.status, resp.reason)
                    is_sse = "text/event-stream" in (resp.getheader("Content-Type") or "")
                    hop_by_hop = {
                        "connection", "keep-alive", "proxy-authenticate",
                        "proxy-authorization", "te", "trailers",
                        "transfer-encoding", "upgrade", "set-cookie",
                    }
                    if is_sse:
                        hop_by_hop.add("content-length")
                    for k, v in resp.getheaders():
                        if k.lower() not in hop_by_hop:
                            self.send_header(k, v)
                    if is_sse:
                        self.send_header("Cache-Control", "no-cache")
                        self.send_header("Connection", "close")
                        self.end_headers()
                        while True:
                            chunk = resp.read(1024)
                            if not chunk:
                                break
                            self.wfile.write(chunk)
                            self.wfile.flush()
                    else:
                        data = resp.read()
                        if resp.getheader("Content-Length") is None:
                            self.send_header("Content-Length", str(len(data)))
                        self.end_headers()
                        if data:
                            self.wfile.write(data)
                    return
                except (BrokenPipeError, ConnectionResetError):
                    return
                except Exception as exc:
                    self.send_json(503, {"error": f"Oh My CPA connection failed: {exc}"})
                    return
                finally:
                    try:
                        conn.close()
                    except Exception:
                        pass

    return DashboardHandler


def main():
    parser = argparse.ArgumentParser(description="DroidProxy Dashboard local dev server")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8399)
    parser.add_argument("--omc-host", default="127.0.0.1")
    parser.add_argument("--omc-port", type=int, default=18420)
    parser.add_argument("--password", default=None, help="OMC management key (omit for demo mode)")
    parser.add_argument("--state", default="normal", choices=VALID_MODES)
    args = parser.parse_args()

    state = DevServerState(args.omc_host, args.omc_port, args.password, args.state)
    server = ThreadingHTTPServer((args.host, args.port), make_handler(state))
    print(f"DroidProxy Dashboard dev server -> http://{args.host}:{args.port}/droidproxy/dashboard/", flush=True)
    print(f"Proxying /api/* -> http://{args.omc_host}:{args.omc_port}/api/* (mode={args.state})", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
