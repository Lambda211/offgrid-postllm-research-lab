#!/usr/bin/env python3
"""
Zero-dependency loopback HTTP proxy (127.0.0.1:8081 -> llama-server 127.0.0.1:8080).

Capabilities:
  1. Streams live color-coded reasoning_content, tool_calls, and assistant output to stdout.
  2. Deterministic Safe Tool-ID Mode (`NEMOCHONK_TOOL_ID_MODE=strict9`, default):
     - Request-side: normalizes every `tool_calls[].id` and `role="tool"` `tool_call_id` to
       deterministic, unique 9-char `[0-9A-Za-z]` base62 strings (via SHA-256), deduplicates
       collisions, remaps unexpected IDs to pending calls, and converts orphaned tool results
       (e.g. after Kilo Code history compaction) into safe `user` messages so Mistral v15 /
       NemoChonk Jinja templates never fail with `Unexpected tool call id in tool results`.
     - Response-side: normalizes `tool_calls[].id` in both streaming SSE deltas and
       non-streaming JSON responses before returning them to Kilo Code.
     - Set `NEMOCHONK_TOOL_ID_MODE=off` for pure pass-through A/B debugging.
  3. Resilient upstream forwarding with configurable retries/backoff (`TRACE_UPSTREAM_RETRIES`,
     `TRACE_RETRY_BACKOFF_S`) and clean OpenAI-style JSON 502 responses on upstream outage.
  4. Structured JSONL trajectory archiving under `$ARCHIVE_DIR/rollouts/agent_traces_YYYY-MM-DD.jsonl`
     (captures both streaming and non-streaming tool calls, HTTP status, id_fixes, and errors;
     set `TRACE_RECORD_FULL_REQUEST=1` to include the full sanitized `messages` array).
"""
from __future__ import annotations

import hashlib
import http.client
import json
import os
import re
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

LISTEN_HOST = os.environ.get("TRACE_PROXY_HOST", "127.0.0.1")
LISTEN_PORT = int(os.environ.get("TRACE_PROXY_PORT", "8081"))
UPSTREAM_URL = urlparse(os.environ.get("TRACE_UPSTREAM_URL", "http://127.0.0.1:8080"))
ROLLOUT_DIR = Path(os.environ.get("ARCHIVE_DIR", "/mnt/lab-hdd/lab-data/archives")) / "rollouts"

TOOL_ID_MODE = os.environ.get("NEMOCHONK_TOOL_ID_MODE", "strict9").strip().lower()
UPSTREAM_RETRIES = max(1, int(os.environ.get("TRACE_UPSTREAM_RETRIES", "3")))
RETRY_BACKOFF_S = float(os.environ.get("TRACE_RETRY_BACKOFF_S", "1.0"))
UPSTREAM_TIMEOUT_S = int(os.environ.get("TRACE_UPSTREAM_TIMEOUT", "600"))
RECORD_FULL_REQUEST = os.environ.get("TRACE_RECORD_FULL_REQUEST", "0") == "1"

C_RESET = "\033[0m"
C_DIM = "\033[2m"
C_CYAN = "\033[36m"
C_YELLOW = "\033[33m"
C_GREEN = "\033[32m"
C_MAGENTA = "\033[35m"
C_RED = "\033[31m"

_ALNUM = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
_ID9_RE = re.compile(r"^[A-Za-z0-9]{9}$")


def ts() -> str:
    return time.strftime("%H:%M:%S")


def deterministic_id9(raw: str, salt: int = 0) -> str:
    """Pure SHA-256 -> 9-char [0-9A-Za-z] base62 mapping (stable across turns & restarts)."""
    if salt == 0 and _ID9_RE.match(raw):
        return raw
    digest = hashlib.sha256(f"{raw}#{salt}".encode("utf-8")).digest()
    val = int.from_bytes(digest[:8], "big")
    chars = []
    for _ in range(9):
        val, rem = divmod(val, 62)
        chars.append(_ALNUM[rem])
    return "".join(chars)


def _stringify_content(content: Any) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts = []
        for item in content:
            if isinstance(item, dict) and "text" in item:
                parts.append(str(item["text"]))
            else:
                parts.append(json.dumps(item, ensure_ascii=False))
        return "\n".join(parts)
    if content is None:
        return ""
    return json.dumps(content, ensure_ascii=False)


def sanitize_messages_for_nemochonk(messages: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], list[str]]:
    """
    Normalize all tool-call IDs to deterministic, unique 9-char [0-9A-Za-z] strings
    and repair or isolate orphaned/mismatched `role="tool"` turns.
    """
    raw_to_norm: dict[str, str] = {}
    used_norm: set[str] = set()
    fixes: list[str] = []

    def allocate_norm_id(raw: str) -> str:
        if raw in raw_to_norm:
            return raw_to_norm[raw]
        salt = 0
        while True:
            cand = deterministic_id9(raw, salt)
            if cand not in used_norm:
                break
            salt += 1
        raw_to_norm[raw] = cand
        used_norm.add(cand)
        return cand

    out: list[dict[str, Any]] = []
    pending_ids: list[str] = []
    consumed_ids: set[str] = set()

    for i, msg in enumerate(messages):
        if not isinstance(msg, dict):
            out.append(msg)
            continue
        m = dict(msg)
        role = m.get("role")

        if role == "assistant":
            pending_ids = []
            consumed_ids = set()
            tcs = m.get("tool_calls")
            if isinstance(tcs, list) and tcs:
                new_tcs = []
                turn_seen: set[str] = set()
                for j, tc in enumerate(tcs):
                    tc_d = dict(tc) if isinstance(tc, dict) else {"type": "function", "function": {}}
                    raw_id = tc_d.get("id")
                    if not raw_id or not isinstance(raw_id, str):
                        raw_id = f"missing_{i}_{j}"
                        fixes.append(f"msg[{i}].tool_calls[{j}]: minted missing id -> {raw_id}")
                    nid = allocate_norm_id(raw_id)
                    if nid in turn_seen:
                        salt = 1
                        while True:
                            alt = deterministic_id9(f"{raw_id}_dup_{i}_{j}", salt)
                            if alt not in used_norm:
                                used_norm.add(alt)
                                nid = alt
                                break
                            salt += 1
                        fixes.append(f"msg[{i}].tool_calls[{j}]: deduplicated {raw_id!r} -> {nid!r}")
                    elif nid != raw_id:
                        fixes.append(f"msg[{i}].tool_calls[{j}]: normalized {raw_id!r} -> {nid!r}")
                    tc_d["id"] = nid
                    turn_seen.add(nid)
                    pending_ids.append(nid)
                    new_tcs.append(tc_d)
                m["tool_calls"] = new_tcs
            out.append(m)

        elif role == "tool":
            raw_tid = m.get("tool_call_id") or m.get("call_id") or ""
            mapped_tid = raw_to_norm.get(raw_tid) if isinstance(raw_tid, str) else None

            if mapped_tid and mapped_tid in pending_ids and mapped_tid not in consumed_ids:
                m["tool_call_id"] = mapped_tid
                m.pop("call_id", None)
                consumed_ids.add(mapped_tid)
                out.append(m)
            else:
                remaining = [pid for pid in pending_ids if pid not in consumed_ids]
                if remaining:
                    chosen = remaining[0]
                    fixes.append(f"msg[{i}] (tool): remapped unexpected id {raw_tid!r} -> {chosen!r}")
                    m["tool_call_id"] = chosen
                    m.pop("call_id", None)
                    consumed_ids.add(chosen)
                    out.append(m)
                else:
                    fixes.append(f"msg[{i}] (tool): converted orphaned tool result (id={raw_tid!r}) to user msg")
                    tname = m.get("name") or "tool"
                    out.append({
                        "role": "user",
                        "content": f"[Previous {tname} output]:\n{_stringify_content(m.get('content', ''))}",
                    })
        else:
            if role == "user":
                pending_ids = []
                consumed_ids = set()
            out.append(m)

    return out, fixes


def normalize_response_tool_calls(tool_calls: list[dict[str, Any]], seen_ids: set[str]) -> bool:
    """Normalize tool_calls[].id in place for outgoing SSE deltas or non-streaming responses."""
    modified = False
    for idx, tc in enumerate(tool_calls):
        if not isinstance(tc, dict):
            continue
        raw_id = tc.get("id")
        if not isinstance(raw_id, str) or not raw_id:
            continue
        salt = 0
        while True:
            cand = deterministic_id9(raw_id, salt)
            if cand not in seen_ids:
                seen_ids.add(cand)
                break
            salt += 1
        if cand != raw_id:
            tc["id"] = cand
            modified = True
    return modified


def record_rollout(entry: dict[str, Any]) -> None:
    try:
        ROLLOUT_DIR.mkdir(parents=True, exist_ok=True)
        out = ROLLOUT_DIR / f"agent_traces_{time.strftime('%Y-%m-%d')}.jsonl"
        with open(out, "a", encoding="utf-8") as f:
            f.write(json.dumps(entry, ensure_ascii=False) + "\n")
    except Exception as exc:
        sys.stderr.write(f"[{ts()}] [WARN] Failed writing rollout JSONL to {ROLLOUT_DIR}: {exc}\n")
        sys.stderr.flush()


class TraceProxyHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    # Allow tests to override upstream/mode dynamically via class attributes or globals
    upstream_url = None
    tool_id_mode = None

    def log_message(self, format: str, *args: Any) -> None:
        return  # Keep terminal clean for live reasoning stream

    def _active_upstream(self):
        return self.upstream_url or UPSTREAM_URL

    def _active_mode(self) -> str:
        return (self.tool_id_mode if self.tool_id_mode is not None else TOOL_ID_MODE).lower()

    def _send_json_error(self, status: int, message: str) -> None:
        payload = json.dumps({
            "error": {
                "message": message,
                "type": "proxy_upstream_error",
                "code": status,
            }
        }).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(payload)
        self.wfile.flush()

    def _forward(self, method: str) -> None:
        t0 = time.time()
        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length > 0 else b""
        mode_id = self._active_mode()
        req_json = None
        id_fixes: list[str] = []
        last_role = "?"
        last_preview = ""
        msg_count = 0

        if body and "/chat/completions" in self.path:
            try:
                req_json = json.loads(body.decode("utf-8", errors="ignore"))
                msgs = req_json.get("messages") or []
                if mode_id == "strict9" and isinstance(msgs, list):
                    sanitized, id_fixes = sanitize_messages_for_nemochonk(msgs)
                    if id_fixes:
                        req_json["messages"] = sanitized
                        msgs = sanitized
                        body = json.dumps(req_json, ensure_ascii=False).encode("utf-8")
                        print(f"{C_YELLOW}[TOOL-ID FIX]{C_RESET} " + " | ".join(id_fixes), flush=True)
                msg_count = len(msgs)
                last_msg = msgs[-1] if msgs else {}
                last_role = str(last_msg.get("role", "?"))
                last_preview = _stringify_content(last_msg.get("content", ""))[:220].replace("\n", " ")
                n_tools = len(req_json.get("tools") or [])
                print(
                    f"\n{C_CYAN}━━━ [{ts()}] REQUEST {method} {self.path} | model={req_json.get('model')} "
                    f"| msgs={msg_count} | tools={n_tools} | id_mode={mode_id} | last={last_role}: {last_preview}{C_RESET}",
                    flush=True,
                )
            except Exception as exc:
                sys.stderr.write(f"[{ts()}] [WARN] Could not parse request JSON: {exc}\n")
                sys.stderr.flush()

        upstream = self._active_upstream()
        fwd_headers = {
            k: v for k, v in self.headers.items()
            if k.lower() not in {"host", "content-length", "transfer-encoding", "connection"}
        }
        if body:
            fwd_headers["Content-Length"] = str(len(body))

        conn = None
        resp = None
        last_exc: Exception | None = None
        for attempt in range(1, UPSTREAM_RETRIES + 1):
            try:
                conn = http.client.HTTPConnection(
                    upstream.hostname or "127.0.0.1",
                    upstream.port or 8080,
                    timeout=UPSTREAM_TIMEOUT_S,
                )
                conn.request(method, self.path, body=body if body else None, headers=fwd_headers)
                resp = conn.getresponse()
                last_exc = None
                break
            except (OSError, http.client.HTTPException) as exc:
                last_exc = exc
                if conn is not None:
                    try:
                        conn.close()
                    except Exception:
                        pass
                    conn = None
                if attempt < UPSTREAM_RETRIES:
                    wait_s = RETRY_BACKOFF_S * attempt
                    print(
                        f"{C_RED}[PROXY RETRY {attempt}/{UPSTREAM_RETRIES}]{C_RESET} "
                        f"Upstream {upstream.geturl()} error ({exc}); retrying in {wait_s:.1f}s...",
                        flush=True,
                    )
                    time.sleep(wait_s)

        if resp is None or conn is None:
            err_msg = f"Upstream llama-server ({upstream.geturl()}) unreachable after {UPSTREAM_RETRIES} attempt(s): {last_exc}"
            print(f"{C_RED}[PROXY 502]{C_RESET} {err_msg}", flush=True)
            self._send_json_error(502, err_msg)
            if req_json is not None:
                record_rollout({
                    "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S"),
                    "elapsed_s": round(time.time() - t0, 2),
                    "method": method,
                    "path": self.path,
                    "status": 502,
                    "model": req_json.get("model"),
                    "tool_id_mode": mode_id,
                    "id_fixes": id_fixes,
                    "request_msg_count": msg_count,
                    "request_last_role": last_role,
                    "request_last_preview": last_preview,
                    "reasoning": "",
                    "tool_calls": [],
                    "content": "",
                    "error": err_msg,
                })
            return

        is_sse = "text/event-stream" in (resp.getheader("Content-Type") or "").lower()
        reasoning_buf: list[str] = []
        content_buf: list[str] = []
        tool_buf: dict[int, dict[str, str]] = {}
        resp_error = ""

        if is_sse:
            self.send_response(resp.status, resp.reason)
            for k, v in resp.getheaders():
                if k.lower() in {"transfer-encoding", "connection", "content-length"}:
                    continue
                self.send_header(k, v)
            self.send_header("Connection", "close")
            self.end_headers()

            stream_mode = None
            resp_seen_ids: set[str] = set()
            while True:
                line = resp.readline()
                if not line:
                    break
                out_line = line
                if line.startswith(b"data: "):
                    payload = line[6:].strip()
                    if payload != b"[DONE]":
                        try:
                            ev = json.loads(payload.decode("utf-8", errors="ignore"))
                            delta = (ev.get("choices") or [{}])[0].get("delta") or {}
                            if mode_id == "strict9" and isinstance(delta.get("tool_calls"), list):
                                if normalize_response_tool_calls(delta["tool_calls"], resp_seen_ids):
                                    ending = b"\r\n" if line.endswith(b"\r\n") else b"\n"
                                    out_line = b"data: " + json.dumps(ev, ensure_ascii=False).encode("utf-8") + ending

                            rc = delta.get("reasoning_content") or delta.get("reasoning")
                            if rc:
                                if stream_mode != "think":
                                    sys.stdout.write(f"\n{C_YELLOW}[THINK] {C_DIM}")
                                    stream_mode = "think"
                                sys.stdout.write(rc)
                                sys.stdout.flush()
                                reasoning_buf.append(rc)

                            for tc in delta.get("tool_calls") or []:
                                idx = tc.get("index", 0)
                                slot = tool_buf.setdefault(idx, {"id": "", "name": "", "arguments": ""})
                                if tc.get("id"):
                                    slot["id"] = str(tc["id"])
                                fn = tc.get("function") or {}
                                if fn.get("name"):
                                    slot["name"] += fn["name"]
                                if fn.get("arguments"):
                                    slot["arguments"] += fn["arguments"]

                            ct = delta.get("content")
                            if ct:
                                if stream_mode != "answer":
                                    sys.stdout.write(f"{C_RESET}\n{C_GREEN}[ANSWER]{C_RESET} ")
                                    stream_mode = "answer"
                                sys.stdout.write(ct)
                                sys.stdout.flush()
                                content_buf.append(ct)
                        except Exception:
                            pass
                self.wfile.write(out_line)
                self.wfile.flush()

            if tool_buf:
                for idx in sorted(tool_buf):
                    tc = tool_buf[idx]
                    print(
                        f"{C_RESET}\n{C_MAGENTA}[TOOL CALL #{idx} id={tc.get('id','')}] "
                        f"{tc['name']}({tc['arguments'][:300]}){C_RESET}",
                        flush=True,
                    )
            print(f"{C_RESET}\n{C_DIM}--- [{ts()}] Turn finished (HTTP {resp.status}) in {time.time()-t0:.1f}s ---{C_RESET}", flush=True)
        else:
            raw = resp.read()
            out_bytes = raw
            if req_json is not None or (resp.getheader("Content-Type") or "").lower().startswith("application/json"):
                try:
                    obj = json.loads(raw.decode("utf-8", errors="ignore"))
                    if isinstance(obj, dict):
                        if "error" in obj:
                            resp_error = json.dumps(obj["error"], ensure_ascii=False)[:500]
                        choices = obj.get("choices") or []
                        resp_seen_ids: set[str] = set()
                        rewrote = False
                        for ch in choices:
                            msg = (ch or {}).get("message") or {}
                            if mode_id == "strict9" and isinstance(msg.get("tool_calls"), list):
                                if normalize_response_tool_calls(msg["tool_calls"], resp_seen_ids):
                                    rewrote = True
                        if rewrote:
                            out_bytes = json.dumps(obj, ensure_ascii=False).encode("utf-8")

                        msg0 = (choices[0] if choices else {}).get("message") or {}
                        if msg0.get("reasoning_content"):
                            reasoning_buf.append(str(msg0["reasoning_content"]))
                            print(f"{C_YELLOW}[THINK]{C_RESET} {reasoning_buf[0][:600]}", flush=True)
                        for idx, tc in enumerate(msg0.get("tool_calls") or []):
                            fn = tc.get("function") or {}
                            tool_buf[idx] = {
                                "id": str(tc.get("id") or ""),
                                "name": str(fn.get("name") or ""),
                                "arguments": str(fn.get("arguments") or ""),
                            }
                            print(
                                f"{C_MAGENTA}[TOOL CALL #{idx} id={tool_buf[idx]['id']}] "
                                f"{tool_buf[idx]['name']}({tool_buf[idx]['arguments'][:260]}){C_RESET}",
                                flush=True,
                            )
                        if msg0.get("content"):
                            content_buf.append(str(msg0["content"]))
                            print(f"{C_GREEN}[ANSWER]{C_RESET} {content_buf[0][:600]}", flush=True)
                except Exception:
                    pass

            self.send_response(resp.status, resp.reason)
            for k, v in resp.getheaders():
                if k.lower() in {"transfer-encoding", "connection", "content-length"}:
                    continue
                self.send_header(k, v)
            self.send_header("Content-Length", str(len(out_bytes)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(out_bytes)
            self.wfile.flush()

        if req_json is not None:
            entry: dict[str, Any] = {
                "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S"),
                "elapsed_s": round(time.time() - t0, 2),
                "method": method,
                "path": self.path,
                "status": resp.status,
                "model": req_json.get("model"),
                "tool_id_mode": mode_id,
                "id_fixes": id_fixes,
                "request_msg_count": msg_count,
                "request_last_role": last_role,
                "request_last_preview": last_preview,
                "reasoning": "".join(reasoning_buf),
                "tool_calls": [tool_buf[k] for k in sorted(tool_buf)],
                "content": "".join(content_buf),
                "error": resp_error,
            }
            if RECORD_FULL_REQUEST:
                entry["request_messages"] = req_json.get("messages")
            record_rollout(entry)

        conn.close()

    def do_GET(self) -> None:
        self._forward("GET")

    def do_POST(self) -> None:
        self._forward("POST")


if __name__ == "__main__":
    print(
        f"[{ts()}] Off-Grid Agent Live Trace Proxy listening on http://{LISTEN_HOST}:{LISTEN_PORT}/v1 "
        f"-> {UPSTREAM_URL.geturl()} | tool_id_mode={TOOL_ID_MODE} | retries={UPSTREAM_RETRIES}",
        flush=True,
    )
    print(f"[{ts()}] Archiving structured JSONL trajectories -> {ROLLOUT_DIR}", flush=True)
    ThreadingHTTPServer((LISTEN_HOST, LISTEN_PORT), TraceProxyHandler).serve_forever()
