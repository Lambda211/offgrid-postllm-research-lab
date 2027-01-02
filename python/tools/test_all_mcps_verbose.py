#!/usr/bin/env python3
"""
Exhaustive, Pedagogical, Verbose MCP Server Test Suite for the Off-Grid Research Lab.
=====================================================================================
Speaks raw JSON-RPC 2.0 over stdio (and Streamable HTTP for remote servers) directly to
every MCP server configured in your Kilo Code files:
  - Global Tier 1   : ~/.config/kilo/kilo.jsonc
  - ML Workspace    : /srv/lab/workspace/.kilo/kilo.jsonc
  - Lean Workspace  : /srv/lab/lean/master-workspace/.kilo/kilo.jsonc
  - GameDev (opt.)  : /srv/lab/gamedev-workspace/.kilo/kilo.jsonc

Zero external Python dependencies (Python 3.10+ stdlib only).

Usage:
  python3 test_all_mcps_verbose.py                         # Test Global + ML + Lean MCPs
  python3 test_all_mcps_verbose.py --server local-research-library --raw
  python3 test_all_mcps_verbose.py --tier global           # Test only Tier-1 global servers
  python3 test_all_mcps_verbose.py --include-gamedev       # Also test Blender & UE5 MCPs
  python3 test_all_mcps_verbose.py --save-report /tmp/mcp_report.md
"""
from __future__ import annotations

import argparse
import json
import os
import re
import select
import shutil
import sqlite3
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

PROTOCOL_VERSION = "2024-11-05"

# ANSI color helpers (disabled automatically if --no-color or non-TTY)
USE_COLOR = sys.stdout.isatty()


def _c(code: str, text: str) -> str:
    return f"\033[{code}m{text}\033[0m" if USE_COLOR else text


def bold(s: str) -> str: return _c("1", s)
def dim(s: str) -> str: return _c("2", s)
def cyan(s: str) -> str: return _c("36", s)
def green(s: str) -> str: return _c("32", s)
def yellow(s: str) -> str: return _c("33", s)
def red(s: str) -> str: return _c("31", s)
def magenta(s: str) -> str: return _c("35", s)


# Pedagogical descriptions shown before each server is tested
SERVER_PEDAGOGY: dict[str, dict[str, str]] = {
    "offgrid-lab-tools": {
        "role": "Custom Python FastMCP server for GPU VRAM/thermals, SSD/HDD disk space, deterministic SymPy CAS math, and standalone Lean 4 type-checking.",
        "protocol": "Local stdio subprocess (/srv/lab/envs/agents/bin/python -> lab_tools_mcp.py). Zero network calls.",
    },
    "serena": {
        "role": "LSP-backed semantic code intelligence server (symbol lookup, references, cross-file refactoring across Python/C++/Rust/Haskell/TS).",
        "protocol": "Local stdio subprocess (/srv/lab/envs/serena-mcp/bin/serena). Connects to language servers in the active workspace.",
    },
    "local-research-library": {
        "role": "Your core offline scientific knowledge engine: Qdrant semantic search + full-text LaTeX/PDF/EPUB reading across 39 LLM/LRM papers, NeurIPS/ICLR (1987-2026), arXiv (1991-2026), 58+ Lean 4 vaults, and MIT OCW/books.",
        "protocol": "Local stdio subprocess (Conda lab-library-mcp -> research_library_mcp.py). BAAI/bge-m3 is lazy-loaded strictly on CPU (0 GB VRAM).",
    },
    "local-docs-mcp": {
        "role": "Offline replacement for online web-search/Context7: queries local Kiwix ZIMs (:8088) and local DevDocs API manuals (:9292).",
        "protocol": "Local stdio subprocess talking over loopback HTTP to Docker containers lab-kiwix and lab-devdocs.",
    },
    "memory": {
        "role": "Persistent knowledge-graph memory across sessions (entities, observations, relations) stored in JSON on disk.",
        "protocol": "Local Node.js stdio subprocess (mcp-server-memory). Writes to MEMORY_FILE_PATH.",
    },
    "sequential-thinking": {
        "role": "Structured multi-step reasoning scratchpad allowing agents to branch, revise, and verify complex hypotheses.",
        "protocol": "Local Node.js stdio subprocess (mcp-server-sequential-thinking). Pure in-memory state.",
    },
    "git-repo": {
        "role": "Structured Git inspection & diff auditing (status, log, diff, branches) for experiment repos and adversarial code reviews.",
        "protocol": "Local Python stdio subprocess (mcp-server-git) scoped to /srv/lab/workspace.",
    },
    "mlflow": {
        "role": "First-party MLflow 3.x MCP server exposing experiment runs, metrics, parameters, and traces from your local SQLite tracking DB.",
        "protocol": "Local Python stdio subprocess (mlflow mcp run) reading sqlite://///srv/lab/workspace/mlflow.db.",
    },
    "duckdb-datasets": {
        "role": "Zero-copy in-memory DuckDB SQL engine for querying multi-TB Parquet/CSV/JSON datasets on /mnt/lab-hdd without loading them into RAM.",
        "protocol": "Local Python stdio subprocess (mcp-server-motherduck in local :memory: mode).",
    },
    "jupyter": {
        "role": "Live Jupyter notebook cell creation, kernel execution, and output inspection (requires local JupyterLab running on 127.0.0.1:8888).",
        "protocol": "Local stdio subprocess bridging to loopback JupyterLab HTTP/WebSocket API.",
    },
    "qdrant-memory": {
        "role": "Long-term semantic engineering memory (qdrant-store / qdrant-find) using FastEmbed (all-MiniLM-L6-v2) + loopback Qdrant.",
        "protocol": "Local stdio subprocess talking to Qdrant (:6333) with local FastEmbed cache on 12 TB HDD.",
    },
    "sqlite-local": {
        "role": "Direct SQLite table/schema inspection against local databases (e.g. mlflow.db or Optuna study DBs).",
        "protocol": "Local Python stdio subprocess (/srv/lab/envs/sqlite-mcp/bin/mcp-server-sqlite).",
    },
    "zotero-local": {
        "role": "Local Zotero library search & citation retrieval (requires Zotero Desktop running with local API enabled).",
        "protocol": "Local Python stdio subprocess (zotero-mcp in ZOTERO_LOCAL=true mode).",
    },
    "lean-lsp": {
        "role": "Interactive Lean 4 Language Server + local Loogle type-pattern search + REPL + diagnostics for machine-checked proofs.",
        "protocol": "Local stdio subprocess (lean-lsp-mcp --loogle-local). CRITICAL AIR-GAP RULE: online tools (lean_leansearch, lean_leanfinder, lean_hammer_premise) MUST be disabled.",
    },
    "lean-explore-local": {
        "role": "Offline natural-language semantic search over Mathlib4 declarations using a pre-fetched local database.",
        "protocol": "Local stdio subprocess (lean-explore mcp serve --backend local).",
    },
    "blender": {
        "role": "Procedural 3D modeling, geometry nodes, materials, and viewport rendering in Blender 5.2 LTS (requires Blender open with MCP addon on 127.0.0.1:9876).",
        "protocol": "Local stdio subprocess bridging to Blender's local TCP socket (:9876).",
    },
    "unreal-mcp-native": {
        "role": "Native Unreal Engine 5.8/5.9 built-in MCP server for scene assembly, Blueprints, and Play-In-Editor automation.",
        "protocol": "Remote Streamable HTTP MCP endpoint at http://127.0.0.1:8090/mcp (requires UE5 Editor open).",
    },
}


@dataclass
class CheckResult:
    name: str
    status: str  # PASS, FAIL, WARN, SKIP
    latency_ms: float
    detail: str


@dataclass
class ServerReport:
    tier: str
    server_name: str
    config_path: str
    status: str = "PASS"
    tools_count: int = 0
    tool_names: list[str] = field(default_factory=list)
    checks: list[CheckResult] = field(default_factory=list)
    stderr_lines: list[str] = field(default_factory=list)
    stdout_pollution: list[str] = field(default_factory=list)


def strip_jsonc_comments(raw: str) -> str:
    """Strip // line comments and /* */ block comments outside JSON strings."""
    out = []
    i, n = 0, len(raw)
    in_str = False
    esc = False
    while i < n:
        ch = raw[i]
        if in_str:
            out.append(ch)
            if esc:
                esc = False
            elif ch == "\\":
                esc = True
            elif ch == '"':
                in_str = False
            i += 1
        else:
            if ch == '"':
                in_str = True
                out.append(ch)
                i += 1
            elif ch == "/" and i + 1 < n and raw[i + 1] == "/":
                while i < n and raw[i] != "\n":
                    i += 1
            elif ch == "/" and i + 1 < n and raw[i + 1] == "*":
                i += 2
                while i + 1 < n and not (raw[i] == "*" and raw[i + 1] == "/"):
                    i += 1
                i += 2
            else:
                out.append(ch)
                i += 1
    # Also remove trailing commas before } or ]
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


def load_kilo_config(path: Path) -> dict[str, Any]:
    if not path.exists():
        return {}
    raw = path.read_text(encoding="utf-8")
    return json.loads(strip_jsonc_comments(raw))


def get_gpu_vram_used_mb() -> int | None:
    """Return total GPU VRAM used across all GPUs in MiB (AMD ROCm or NVIDIA CUDA), or None."""
    if shutil.which("rocm-smi"):
        try:
            out = subprocess.run(
                ["rocm-smi", "--showmeminfo", "vram", "--json"],
                capture_output=True, text=True, timeout=5,
            )
            if out.returncode == 0 and out.stdout.strip().startswith("{"):
                data = json.loads(out.stdout)
                total_bytes = 0
                for v in data.values():
                    if isinstance(v, dict):
                        for k, val in v.items():
                            if "used" in k.lower() and str(val).isdigit():
                                total_bytes += int(val)
                if total_bytes > 0:
                    return total_bytes // (1024 * 1024)
        except Exception:
            pass
    if shutil.which("nvidia-smi"):
        try:
            out = subprocess.run(
                ["nvidia-smi", "--query-gpu=memory.used", "--format=csv,noheader,nounits"],
                capture_output=True, text=True, timeout=5,
            )
            if out.returncode == 0:
                vals = [int(x.strip()) for x in out.stdout.splitlines() if x.strip().isdigit()]
                if vals:
                    return sum(vals)
        except Exception:
            pass
    return None


def preview_str(text: str, max_len: int = 380, raw: bool = False) -> str:
    if raw or len(text) <= max_len:
        return text
    return text[:max_len] + f" ... [+{len(text) - max_len:,d} chars; use --raw to see all]"


def extract_tool_text(result: dict[str, Any]) -> str:
    """Extract readable text from an MCP tools/call result object."""
    if not isinstance(result, dict):
        return str(result)
    content = result.get("content")
    if isinstance(content, list):
        parts = []
        for item in content:
            if isinstance(item, dict):
                if "text" in item:
                    parts.append(str(item["text"]))
                else:
                    parts.append(json.dumps(item, ensure_ascii=False))
            else:
                parts.append(str(item))
        return "\n".join(parts)
    if "structuredContent" in result:
        return json.dumps(result["structuredContent"], ensure_ascii=False)
    return json.dumps(result, ensure_ascii=False)


class StdioMcpSession:
    """
    Raw JSON-RPC 2.0 over stdio client.
    Deliberately transparent so you can inspect every frame sent & received,
    measure exact round-trip latency, and detect stdout framing corruption.
    """

    def __init__(self, command: list[str], env: dict[str, str], cwd: Path, verbose_raw: bool = False):
        self.command = command
        self.env = env
        self.cwd = cwd
        self.verbose_raw = verbose_raw
        self.proc: subprocess.Popen[str] | None = None
        self.stderr_lines: list[str] = []
        self.stdout_pollution: list[str] = []
        self._stderr_thread: threading.Thread | None = None
        self._next_id = 1

    def start(self) -> None:
        self.proc = subprocess.Popen(
            self.command,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
            env=self.env,
            cwd=str(self.cwd) if self.cwd.exists() else None,
        )
        self._stderr_thread = threading.Thread(target=self._drain_stderr, daemon=True)
        self._stderr_thread.start()

    def _drain_stderr(self) -> None:
        assert self.proc and self.proc.stderr
        for line in self.proc.stderr:
            self.stderr_lines.append(line.rstrip("\n"))

    def send_notification(self, method: str, params: dict[str, Any] | None = None) -> None:
        assert self.proc and self.proc.stdin
        msg: dict[str, Any] = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            msg["params"] = params
        wire = json.dumps(msg, ensure_ascii=False)
        print(f"    {cyan('>>> NOTIFY')} {dim(wire)}")
        self.proc.stdin.write(wire + "\n")
        self.proc.stdin.flush()

    def request(self, method: str, params: dict[str, Any] | None = None, timeout_s: float = 25.0) -> tuple[dict[str, Any], float]:
        assert self.proc and self.proc.stdin and self.proc.stdout
        req_id = self._next_id
        self._next_id += 1
        msg: dict[str, Any] = {"jsonrpc": "2.0", "id": req_id, "method": method}
        if params is not None:
            msg["params"] = params
        wire = json.dumps(msg, ensure_ascii=False)
        print(f"    {cyan('>>> SEND  ')} {dim(preview_str(wire, 260, self.verbose_raw))}")

        t0 = time.perf_counter()
        self.proc.stdin.write(wire + "\n")
        self.proc.stdin.flush()

        deadline = time.perf_counter() + timeout_s
        fd = self.proc.stdout.fileno()
        while True:
            rem = deadline - time.perf_counter()
            if rem <= 0:
                raise TimeoutError(f"Timed out after {timeout_s:.1f}s waiting for JSON-RPC id={req_id} ({method})")
            rlist, _, _ = select.select([fd], [], [], min(0.5, rem))
            if not rlist:
                if self.proc.poll() is not None:
                    time.sleep(0.05)
                    raise RuntimeError(
                        f"MCP subprocess exited prematurely with code {self.proc.returncode} (this is what causes Kilo Code 'MCP error -32000: Connection closed')"
                    )
                continue
            line = self.proc.stdout.readline()
            if line == "":
                time.sleep(0.05)
                rc = self.proc.poll()
                raise RuntimeError(
                    f"EOF on stdout (exit code={rc}) — subprocess closed pipe before answering {method} (-32000: Connection closed)"
                )
            stripped = line.strip()
            if not stripped:
                continue
            try:
                obj = json.loads(stripped)
            except json.JSONDecodeError:
                self.stdout_pollution.append(stripped)
                print(f"    {yellow('!!! STDOUT POLLUTION (non-JSON on stdout breaks MCP framing!):')} {stripped[:200]}")
                continue

            # Ignore server-initiated notifications while awaiting our response id
            if isinstance(obj, dict) and obj.get("id") == req_id:
                dt_ms = (time.perf_counter() - t0) * 1000.0
                print(f"    {magenta('<<< RECV  ')} ({dt_ms:.1f} ms) {dim(preview_str(stripped, 260, self.verbose_raw))}")
                return obj, dt_ms
            else:
                print(f"    {dim('<<< EVENT ')} {dim(preview_str(stripped, 200, self.verbose_raw))}")

    def close(self) -> None:
        if not self.proc:
            return
        try:
            if self.proc.stdin:
                self.proc.stdin.close()
        except Exception:
            pass
        try:
            self.proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                self.proc.kill()
        if self._stderr_thread:
            self._stderr_thread.join(timeout=1)


def pick_sample_arxiv_paper() -> tuple[str, str] | None:
    """Look up 1 real arXiv ID with LaTeX & PDF from local Stage 20 SQLite manifest if present."""
    db = Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains")) / "manifest.sqlite"
    if not db.exists():
        return None
    try:
        conn = sqlite3.connect(str(db), timeout=5)
        row = conn.execute(
            "SELECT arxiv_id, pdf_path FROM papers WHERE has_latex = 1 AND pdf_downloaded = 1 LIMIT 1"
        ).fetchone()
        if not row:
            row = conn.execute("SELECT arxiv_id, pdf_path FROM papers LIMIT 1").fetchone()
        conn.close()
        return (str(row[0]), str(row[1] or "")) if row else None
    except Exception:
        return None


def pick_sample_pdf() -> str | None:
    """Find any real local PDF inside /srv/lab/library/pdfs or /mnt/lab-hdd/lab-data/library/pdfs."""
    for base in (
        Path("/srv/lab/library/pdfs"),
        Path("/mnt/lab-hdd/lab-data/library/pdfs"),
        Path("/mnt/lab-hdd/lab-data/conferences/pdfs"),
    ):
        if base.exists():
            for p in base.rglob("*.pdf"):
                if p.stat().st_size > 4096:
                    return str(p)
    return None


def run_tool_check(
    session: StdioMcpSession,
    report: ServerReport,
    check_label: str,
    tool_name: str,
    arguments: dict[str, Any],
    why: str,
    expect_substrings: list[str] | None = None,
    forbid_substrings: list[str] | None = None,
    timeout_s: float = 30.0,
    allow_warn_on_substrings: list[str] | None = None,
) -> str:
    """Execute one tools/call with verbose pedagogical explanation and assertion verification."""
    print(f"\n  {bold('• Test:')} {check_label}")
    print(f"    {dim('Why : ' + why)}")
    print(f"    {dim(f'Call: {tool_name}({json.dumps(arguments, ensure_ascii=False)})')}")
    try:
        resp, dt_ms = session.request(
            "tools/call",
            {"name": tool_name, "arguments": arguments},
            timeout_s=timeout_s,
        )
    except Exception as exc:
        msg = f"{type(exc).__name__}: {exc}"
        print(f"    {red('[FAIL]')} {msg}")
        report.checks.append(CheckResult(check_label, "FAIL", 0.0, msg))
        return ""

    if "error" in resp:
        err = json.dumps(resp["error"], ensure_ascii=False)
        print(f"    {red('[FAIL]')} JSON-RPC error: {err}")
        report.checks.append(CheckResult(check_label, "FAIL", dt_ms, f"JSON-RPC error: {err}"))
        return ""

    res = resp.get("result", {})
    is_err = bool(res.get("isError", False))
    text = extract_tool_text(res)
    print(f"    {dim('Out : ' + preview_str(text.replace(chr(10), ' | '), 320, session.verbose_raw))}")

    if allow_warn_on_substrings and any(s.lower() in text.lower() for s in allow_warn_on_substrings):
        print(f"    {yellow('[WARN]')} Companion service/data not yet populated ({dt_ms:.0f} ms) — MCP tool itself responded cleanly.")
        report.checks.append(CheckResult(check_label, "WARN", dt_ms, preview_str(text, 160)))
        return text

    if is_err:
        print(f"    {red('[FAIL]')} Tool returned isError=true: {preview_str(text, 220)}")
        report.checks.append(CheckResult(check_label, "FAIL", dt_ms, f"isError=true: {preview_str(text, 180)}"))
        return text

    if expect_substrings:
        missing = [s for s in expect_substrings if s.lower() not in text.lower()]
        if missing:
            msg = f"Expected substring(s) {missing} not found in output"
            print(f"    {red('[FAIL]')} {msg}")
            report.checks.append(CheckResult(check_label, "FAIL", dt_ms, msg))
            return text

    if forbid_substrings:
        bad = [s for s in forbid_substrings if s.lower() in text.lower()]
        if bad:
            msg = f"Forbidden substring(s) {bad} appeared in output"
            print(f"    {red('[FAIL]')} {msg}")
            report.checks.append(CheckResult(check_label, "FAIL", dt_ms, msg))
            return text

    print(f"    {green('[PASS]')} Verified in {dt_ms:.1f} ms")
    report.checks.append(CheckResult(check_label, "PASS", dt_ms, f"OK ({len(text)} chars)"))
    return text


def _pick_arg_name(
    schema: dict[str, Any] | None,
    preferred: tuple[str, ...],
    default: str,
) -> str:
    """Resolve the argument key from a tool's JSON inputSchema (handles MCP server version differences)."""
    if not isinstance(schema, dict):
        return default
    props = schema.get("properties")
    req = schema.get("required") or []
    if isinstance(props, dict):
        for cand in preferred:
            if cand in props:
                return cand
        for r in req:
            if isinstance(r, str) and r in props:
                return r
    return default


def run_server_functional_tests(
    server_name: str,
    session: StdioMcpSession,
    tool_names: list[str],
    report: ServerReport,
    allow_writes: bool = False,
    tool_schemas: dict[str, dict[str, Any]] | None = None,
) -> None:
    """Dispatch deep, domain-specific functional tests tailored to each MCP server."""
    tset = set(tool_names)

    if server_name == "offgrid-lab-tools":
        run_tool_check(
            session, report, "GPU telemetry (rocm-smi / nvidia-smi)", "gpu_status", {},
            "Verifies the agent can monitor live GPU VRAM & thermals before launching training runs.",
        )
        run_tool_check(
            session, report, "Dual-drive SSD/HDD headroom", "storage_status", {},
            "Verifies storage_status reports both SSD (/srv/lab) and HDD (/mnt/lab-hdd) free space.",
            expect_substrings=["Filesystem"],
        )
        run_tool_check(
            session, report, "SymPy symbolic differentiation", "sympy_verify",
            {"expression": "sin(x)**2 + cos(x)**2", "operation": "simplify", "var": "x"},
            "Confirms deterministic symbolic algebra works offline (sin^2(x)+cos^2(x) == 1).",
            expect_substrings=["1"],
        )
        run_tool_check(
            session, report, "SymPy calculus derivative", "sympy_verify",
            {"expression": "x**3 * exp(x)", "operation": "diff", "var": "x"},
            "Confirms differentiation returns exact symbolic derivative.",
            expect_substrings=["exp(x)"],
        )
        run_tool_check(
            session, report, "Lean 4 valid theorem check", "run_lean_check",
            {"code": "theorem mcp_smoke (n : Nat) : n + 0 = n := Nat.add_zero n"},
            "Confirms standalone `lean --stdin` type-checks a valid theorem with zero errors.",
            expect_substrings=["OK"],
        )
        run_tool_check(
            session, report, "Lean 4 intentional type error rejection", "run_lean_check",
            {"code": "theorem mcp_bad : (1 : Nat) = 2 := rfl"},
            "Negative test: ensures Lean actually rejects a false proof rather than silently passing.",
            expect_substrings=["error"],
        )

    elif server_name == "local-research-library":
        vram_before = get_gpu_vram_used_mb()
        run_tool_check(
            session, report, "Curated 39-paper catalog listing", "list_library_catalog", {},
            "Checks /srv/lab/library/catalog.json and cloned reproduction repos.",
            allow_warn_on_substrings=["Catalog not found"],
        )
        run_tool_check(
            session, report, "Semantic search: Curated LLM/LRM papers (Qdrant + CPU bge-m3)", "search_papers",
            {"query": "GRPO group relative policy optimization advantage", "top_k": 2},
            "Triggers lazy CPU-only BAAI/bge-m3 load and queries Qdrant collection `llm_lrm_research_library`.",
            timeout_s=60.0,
            allow_warn_on_substrings=["not found at"],
        )
        vram_after = get_gpu_vram_used_mb()
        if vram_before is not None and vram_after is not None:
            delta = vram_after - vram_before
            st = "PASS" if delta <= 256 else "WARN"
            msg = f"VRAM before={vram_before} MiB -> after={vram_after} MiB (delta={delta:+d} MiB; expected ~0 MiB because bge-m3 is pinned to CPU)"
            print(f"\n  {bold('• Test:')} CPU-only VRAM Guard Check")
            print(f"    {green('[PASS]') if st == 'PASS' else yellow('[WARN]')} {msg}")
            report.checks.append(CheckResult("CPU-only bge-m3 VRAM guard (0 GB VRAM)", st, 0.0, msg))

        run_tool_check(
            session, report, "Conference vault SQLite stats (NeurIPS 1987-2026 & ICLR 2013-2026)", "conference_vault_stats", {},
            "Reads /mnt/lab-hdd/lab-data/conferences/manifest.sqlite without hitting the network.",
            allow_warn_on_substrings=["not found"],
        )
        run_tool_check(
            session, report, "Semantic search: Full-history conferences", "search_conferences",
            {"query": "attention mechanism transformer scaling", "year_min": 1987, "top_k": 2},
            "Verifies `year_min=1987` full-history conference search in Qdrant.",
            timeout_s=45.0,
            allow_warn_on_substrings=["not built yet"],
        )
        run_tool_check(
            session, report, "arXiv 43-category SQLite stats", "arxiv_domains_stats", {},
            "Reads /mnt/lab-hdd/lab-data/arxiv_domains/manifest.sqlite.",
            allow_warn_on_substrings=["not found"],
        )
        run_tool_check(
            session, report, "Semantic search: arXiv math/physics vault", "search_arxiv_domains",
            {"query": "symplectic geometry hamiltonian flow", "year_min": 1991, "top_k": 2},
            "Queries INT8-quantized Qdrant collection `arxiv_qft_ag_hott_2012_2026`.",
            timeout_s=45.0,
            allow_warn_on_substrings=["not built yet"],
        )
        sample_ax = pick_sample_arxiv_paper()
        if sample_ax:
            run_tool_check(
                session, report, f"DuckDB raw LaTeX read (arXiv:{sample_ax[0]})", "read_arxiv_latex",
                {"arxiv_id": sample_ax[0], "max_chars": 1200},
                "Verifies Stage-2 full-text LaTeX extraction directly from compressed ZSTD Parquet on 12 TB HDD.",
                timeout_s=45.0,
                allow_warn_on_substrings=["No local LaTeX Parquet", "Manifest DB missing"],
            )
        sample_pdf = pick_sample_pdf()
        if sample_pdf:
            run_tool_check(
                session, report, f"PyMuPDF local PDF page reader ({Path(sample_pdf).name})", "read_paper_pdf",
                {"pdf_path": sample_pdf, "start_page": 1, "end_page": 1, "max_chars": 1000},
                "Verifies PyMuPDF extracts clean page text from local HDD PDFs.",
                expect_substrings=["Page 1"],
            )
        run_tool_check(
            session, report, "Security boundary check: reject /etc/passwd in read_paper_pdf", "read_paper_pdf",
            {"pdf_path": "/etc/passwd", "start_page": 1, "end_page": 1},
            "Security test: confirms `_is_allowed_local_path` blocks reads outside /srv/lab and /mnt/lab-hdd/lab-data.",
            expect_substrings=["Access denied"],
        )
        run_tool_check(
            session, report, "List Tier-1 & Tier-2 Lean 4 vaults", "list_lean_vaults", {},
            "Lists prebuilt SSD vaults and HDD domain vaults.",
            expect_substrings=["TIER 1"],
        )
        run_tool_check(
            session, report, "Semantic search: Lean 4 formal vault", "search_lean_vault",
            {"query": "Cauchy Schwarz inequality inner product", "top_k": 2},
            "Queries Qdrant collection `lean4_formal_vault` for exact .lean file paths and line numbers.",
            timeout_s=45.0,
            allow_warn_on_substrings=["not built yet"],
        )
        run_tool_check(
            session, report, "List indexed scientific books & MIT OCW", "list_books", {},
            "Checks SQLite `books_done` table populated by Stage 24.",
            allow_warn_on_substrings=["not found", "No books indexed"],
        )
        run_tool_check(
            session, report, "Semantic search: Scientific books & MIT OCW", "search_books",
            {"query": "measure theory Lebesgue integration", "top_k": 2},
            "Queries Qdrant collection `scientific_books_library`.",
            timeout_s=45.0,
            allow_warn_on_substrings=["not built yet"],
        )

    elif server_name == "local-docs-mcp":
        run_tool_check(
            session, report, "Kiwix offline encyclopedia search (:8088)", "search_kiwix",
            {"query": "Cauchy-Schwarz", "max_results": 3},
            "Queries loopback Kiwix-Serve container for offline Wikipedia/StackExchange hits.",
            allow_warn_on_substrings=["Kiwix unreachable", "No Kiwix hits"],
        )
        cat_txt = run_tool_check(
            session, report, "DevDocs offline API catalog (:9292)", "list_devdocs_catalog",
            {"filter_term": "python"},
            "Lists offline programming language docs hosted by local lab-devdocs container.",
            allow_warn_on_substrings=["DevDocs unreachable", "No matching"],
        )
        m = re.search(r"-\s+([a-z0-9_~.-]+):", cat_txt)
        if m:
            slug = m.group(1)
            run_tool_check(
                session, report, f"DevDocs symbol index search ({slug})", "search_devdocs_index",
                {"doc_slug": slug, "query": "pathlib", "max_results": 3},
                f"Searches symbols inside local DevDocs docset '{slug}'.",
                allow_warn_on_substrings=["Failed to query", "No matches"],
            )

    elif server_name == "memory":
        probe_ent = "__mcp_pedagogical_probe_entity__"
        if {"create_entities", "search_nodes", "delete_entities"}.issubset(tset):
            run_tool_check(
                session, report, "Create temporary knowledge-graph entity", "create_entities",
                {"entities": [{"name": probe_ent, "entityType": "diagnostic", "observations": ["Verified off-grid MCP memory CRUD"]}]},
                "Tests writing a node to MEMORY_FILE_PATH (/srv/lab/workspace/kilo_memory.json).",
            )
            run_tool_check(
                session, report, "Search back created entity", "search_nodes",
                {"query": probe_ent},
                "Verifies the written entity is immediately searchable.",
                expect_substrings=[probe_ent],
            )
            run_tool_check(
                session, report, "Delete temporary entity (cleanup)", "delete_entities",
                {"entityNames": [probe_ent]},
                "Cleans up the test node so your production memory graph stays spotless.",
            )
        elif "read_graph" in tset:
            run_tool_check(session, report, "Read memory graph", "read_graph", {}, "Reads current knowledge graph.")

    elif server_name == "sequential-thinking":
        if "sequentialthinking" in tset:
            run_tool_check(
                session, report, "Step 1/2 reasoning scratchpad", "sequentialthinking",
                {"thought": "Verify that 2 + 2 = 4 in standard Peano arithmetic.", "thoughtNumber": 1, "totalThoughts": 2, "nextThoughtNeeded": True},
                "Tests starting a multi-step reasoning chain.",
            )
            run_tool_check(
                session, report, "Step 2/2 finalize reasoning chain", "sequentialthinking",
                {"thought": "Confirmed: S(S(0)) + S(S(0)) = S(S(S(S(0)))). Chain complete.", "thoughtNumber": 2, "totalThoughts": 2, "nextThoughtNeeded": False},
                "Tests closing the reasoning chain cleanly.",
            )

    elif server_name == "serena":
        if "list_dir" in tset:
            run_tool_check(
                session, report, "List workspace directory via Serena LSP", "list_dir",
                {"relative_path": ".", "recursive": False},
                "Confirms Serena is attached to the active workspace and can inspect project files.",
                timeout_s=30.0,
            )

    elif server_name == "git-repo":
        if "git_status" in tset:
            run_tool_check(
                session, report, "Git repository status", "git_status",
                {"repo_path": "/srv/lab/workspace"},
                "Verifies structured git inspection inside /srv/lab/workspace.",
                allow_warn_on_substrings=["not a git repository", "Invalid"],
            )

    elif server_name == "mlflow":
        list_tool = next((t for t in tool_names if "experiment" in t.lower() and ("search" in t.lower() or "list" in t.lower())), None)
        if list_tool:
            run_tool_check(
                session, report, f"Query MLflow experiments ({list_tool})", list_tool, {},
                "Verifies MLflow MCP reads your local SQLite tracking store (/srv/lab/workspace/mlflow.db).",
                timeout_s=25.0,
            )

    elif server_name == "duckdb-datasets":
        q_tool = next((t for t in tool_names if t.lower() in {"execute_query", "query", "read_query", "run_query"}), None)
        if q_tool:
            sql_arg = _pick_arg_name(
                (tool_schemas or {}).get(q_tool),
                ("sql", "query", "statement"),
                "sql" if q_tool.lower() == "execute_query" else "query",
            )
            run_tool_check(
                session, report, f"In-memory DuckDB SQL query ({q_tool})", q_tool,
                {sql_arg: "SELECT 40 + 2 AS answer, version() AS duckdb_ver;"},
                "Confirms zero-copy DuckDB SQL engine executes analytical queries offline.",
                expect_substrings=["42"],
            )

    elif server_name == "qdrant-memory":
        find_tool = next((t for t in tool_names if "find" in t.lower() or "search" in t.lower()), None)
        store_tool = next((t for t in tool_names if "store" in t.lower()), None)
        if allow_writes and store_tool:
            run_tool_check(
                session, report, f"Store note in Qdrant engineering memory ({store_tool})", store_tool,
                {"information": "MCP verbose test suite verified qdrant-memory offline with FastEmbed."},
                "Tests embedding + writing a note to Qdrant collection `lab_engineering_memory`.",
                timeout_s=45.0,
            )
        if find_tool:
            run_tool_check(
                session, report, f"Semantic lookup in Qdrant memory ({find_tool})", find_tool,
                {"query": "off-grid research lab architecture"},
                "Tests FastEmbed local ONNX cache + loopback Qdrant (:6333) retrieval.",
                timeout_s=45.0,
                allow_warn_on_substrings=["Not found", "doesn't exist", "No information"],
            )

    elif server_name == "sqlite-local":
        if "list_tables" in tset:
            run_tool_check(
                session, report, "List SQLite tables in mlflow.db", "list_tables", {},
                "Verifies direct SQLite MCP access to /srv/lab/workspace/mlflow.db.",
            )

    elif server_name == "lean-lsp":
        # CRITICAL AIR-GAP ASSERTION: verify online-only Lean tools are disabled!
        forbidden_online = {"lean_leansearch", "lean_leanfinder", "lean_hammer_premise"}
        leaked = sorted(forbidden_online & tset)
        print(f"\n  {bold('• Test:')} Air-Gap Security Guard (remote Lean search tools disabled)")
        if leaked:
            msg = f"Online-only tools were NOT disabled: {leaked}! Check LEAN_MCP_DISABLED_TOOLS."
            print(f"    {red('[FAIL]')} {msg}")
            report.checks.append(CheckResult("Air-gap guard: remote Lean tools disabled", "FAIL", 0.0, msg))
        else:
            msg = "Confirmed lean_leansearch, lean_leanfinder, and lean_hammer_premise are absent from tools/list."
            print(f"    {green('[PASS]')} {msg}")
            report.checks.append(CheckResult("Air-gap guard: remote Lean tools disabled", "PASS", 0.0, msg))

        if "lean_loogle" in tset:
            run_tool_check(
                session, report, "Local Loogle type-pattern search", "lean_loogle",
                {"query": "(?a -> ?b) -> List ?a -> List ?b", "num_results": 3},
                "Verifies local Loogle index (/srv/lab/lean/loogle-cache) answers type queries 100% offline.",
                expect_substrings=["List.map"],
                timeout_s=60.0,
                allow_warn_on_substrings=["not available", "building"],
            )
        if "lean_local_search" in tset:
            run_tool_check(
                session, report, "Local ripgrep Lean declaration search", "lean_local_search",
                {"query": "add_comm", "limit": 3},
                "Verifies fast local declaration search inside /srv/lab/lean/master-workspace.",
                timeout_s=30.0,
            )

    elif server_name == "lean-explore-local":
        search_tool = next((t for t in tool_names if "search" in t.lower()), None)
        if search_tool:
            run_tool_check(
                session, report, f"Local LeanExplore semantic search ({search_tool})", search_tool,
                {"query": "Cauchy Schwarz inequality"},
                "Verifies offline Mathlib4 semantic search via pre-fetched local LeanExplore DB.",
                timeout_s=45.0,
            )


def test_remote_http_mcp(tier: str, name: str, cfg: dict[str, Any], cfg_path: str, verbose_raw: bool) -> ServerReport:
    report = ServerReport(tier=tier, server_name=name, config_path=cfg_path)
    url = str(cfg.get("url", ""))
    print(f"\n{'=' * 84}")
    print(bold(f"[{tier}] MCP SERVER: {name} (remote HTTP -> {url})"))
    info = SERVER_PEDAGOGY.get(name, {})
    if info:
        print(f"  {cyan('Role    :')} {info['role']}")
        print(f"  {cyan('Protocol:')} {info['protocol']}")

    payload = json.dumps({
        "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": {"protocolVersion": PROTOCOL_VERSION, "capabilities": {}, "clientInfo": {"name": "offgrid-mcp-audit", "version": "1.0"}},
    }).encode("utf-8")
    req = urllib.request.Request(url, data=payload, headers={"Content-Type": "application/json", "Accept": "application/json, text/event-stream"})
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            body = resp.read().decode("utf-8", errors="ignore")
            dt = (time.perf_counter() - t0) * 1000.0
            print(f"    {green('[PASS]')} HTTP {resp.status} ({dt:.1f} ms): {preview_str(body, 200, verbose_raw)}")
            report.checks.append(CheckResult("HTTP initialize", "PASS", dt, f"HTTP {resp.status}"))
    except Exception as exc:
        dt = (time.perf_counter() - t0) * 1000.0
        print(f"    {yellow('[SKIP]')} Endpoint unreachable ({exc}) — expected if Unreal Engine 5 Editor is not open.")
        report.status = "SKIP"
        report.checks.append(CheckResult("HTTP initialize", "SKIP", dt, str(exc)))
    return report


def test_stdio_mcp(
    tier: str,
    name: str,
    cfg: dict[str, Any],
    cfg_path: str,
    cwd: Path,
    verbose_raw: bool = False,
    allow_writes: bool = False,
) -> ServerReport:
    report = ServerReport(tier=tier, server_name=name, config_path=cfg_path)
    cmd = cfg.get("command") or []
    env_overrides = cfg.get("environment") or cfg.get("env") or {}
    timeout_s = max(15.0, float(cfg.get("timeout", 30000)) / 1000.0)

    print(f"\n{'=' * 84}")
    print(bold(f"[{tier}] MCP SERVER: {name}"))
    print(f"  {dim('Config  :')} {cfg_path}")
    info = SERVER_PEDAGOGY.get(name, {})
    if info:
        print(f"  {cyan('Role    :')} {info['role']}")
        print(f"  {cyan('Protocol:')} {info['protocol']}")
    print(f"  {dim('Command :')} {cmd}")
    print(f"  {dim('Workdir :')} {cwd}")
    if env_overrides:
        print(f"  {dim('Env     :')} {json.dumps(env_overrides, ensure_ascii=False)}")

    if cfg.get("enabled") is False:
        print(f"  {yellow('[SKIP]')} Disabled in config (`enabled: false`).")
        report.status = "SKIP"
        report.checks.append(CheckResult("Config enabled check", "SKIP", 0.0, "Disabled in kilo.jsonc"))
        return report

    if not cmd:
        report.status = "FAIL"
        report.checks.append(CheckResult("Command check", "FAIL", 0.0, "Empty command array"))
        return report

    exe = cmd[0]
    exe_found = Path(exe).exists() if "/" in exe else (shutil.which(exe) is not None)
    if not exe_found:
        msg = f"Executable not found: {exe}"
        optional_servers = {"sqlite-local", "zotero-local", "jupyter", "blender"}
        st = "SKIP" if name in optional_servers else "FAIL"
        print(f"  {yellow('[SKIP]') if st == 'SKIP' else red('[FAIL]')} {msg}")
        report.status = st
        report.checks.append(CheckResult("Binary exists", st, 0.0, msg))
        return report

    # If a script path is passed as arg 1 (e.g. [python, script.py] or [node, mcp-server-*]), check it too
    if len(cmd) >= 2 and cmd[1].startswith("/") and not Path(cmd[1]).exists():
        msg = f"Target script/binary not found: {cmd[1]}"
        optional_servers = {"sqlite-local", "zotero-local", "jupyter", "blender"}
        st = "SKIP" if name in optional_servers else "FAIL"
        print(f"  {yellow('[SKIP]') if st == 'SKIP' else red('[FAIL]')} {msg}")
        report.status = st
        report.checks.append(CheckResult("Target file exists", st, 0.0, msg))
        return report

    # Build clean child environment (inherit base OS env + apply kilo.jsonc overrides)
    child_env = os.environ.copy()
    child_env.update({str(k): str(v) for k, v in env_overrides.items()})

    session = StdioMcpSession(cmd, child_env, cwd, verbose_raw=verbose_raw)
    try:
        print(f"\n  {bold('Phase 1 — Spawn & MCP Handshake (initialize -> notifications/initialized)')}")
        session.start()
        init_resp, init_ms = session.request(
            "initialize",
            {
                "protocolVersion": PROTOCOL_VERSION,
                "capabilities": {},
                "clientInfo": {"name": "offgrid-mcp-audit", "version": "1.0"},
            },
            timeout_s=min(timeout_s, 45.0),
        )
        if "error" in init_resp:
            raise RuntimeError(f"initialize failed: {init_resp['error']}")

        sinfo = (init_resp.get("result") or {}).get("serverInfo") or {}
        proto = (init_resp.get("result") or {}).get("protocolVersion", "?")
        print(f"    {green('[PASS]')} Handshake OK in {init_ms:.1f} ms | server={sinfo.get('name', '?')} v{sinfo.get('version', '?')} | proto={proto}")
        report.checks.append(CheckResult("MCP initialize handshake", "PASS", init_ms, f"{sinfo.get('name', '?')} ({proto})"))

        session.send_notification("notifications/initialized")

        print(f"\n  {bold('Phase 2 — Tool Discovery (tools/list)')}")
        tools_resp, tools_ms = session.request("tools/list", {}, timeout_s=min(timeout_s, 30.0))
        if "error" in tools_resp:
            raise RuntimeError(f"tools/list failed: {tools_resp['error']}")
        tools = (tools_resp.get("result") or {}).get("tools") or []
        report.tools_count = len(tools)
        report.tool_names = [str(t.get("name", "")) for t in tools]
        tool_schemas = {
            str(t.get("name", "")): (t.get("inputSchema") or {})
            for t in tools
            if isinstance(t, dict)
        }
        print(f"    {green('[PASS]')} Discovered {len(tools)} tool(s) in {tools_ms:.1f} ms:")
        for t in tools[:25]:
            desc = " ".join(str(t.get("description") or "").split())[:90]
            print(f"      - {bold(t.get('name', '?')):30s} {dim(desc)}")
        if len(tools) > 25:
            print(f"      ... (+{len(tools) - 25} more tools)")
        report.checks.append(CheckResult("MCP tools/list discovery", "PASS", tools_ms, f"{len(tools)} tools"))

        print(f"\n  {bold('Phase 3 — Deep Functional & Negative/Security Tool Calls')}")
        run_server_functional_tests(
            name, session, report.tool_names, report,
            allow_writes=allow_writes, tool_schemas=tool_schemas,
        )

    except Exception as exc:
        optional_companion = {"jupyter", "zotero-local", "blender"}
        st = "WARN" if name in optional_companion else "FAIL"
        print(f"    {yellow('[WARN]') if st == 'WARN' else red('[FAIL]')} {type(exc).__name__}: {exc}")
        report.checks.append(CheckResult("Session lifecycle", st, 0.0, f"{type(exc).__name__}: {exc}"))
    finally:
        session.close()
        report.stderr_lines = session.stderr_lines
        report.stdout_pollution = session.stdout_pollution

    if report.stdout_pollution:
        report.checks.append(
            CheckResult("Clean stdout framing", "WARN", 0.0, f"{len(report.stdout_pollution)} non-JSON stdout line(s) detected")
        )
    if report.stderr_lines:
        print(f"\n  {dim('Captured stderr (last 8 lines):')}")
        for sl in report.stderr_lines[-8:]:
            print(f"    {dim('| ' + sl[:160])}")

    # Compute overall server status
    statuses = [c.status for c in report.checks]
    if "FAIL" in statuses:
        report.status = "FAIL"
    elif "WARN" in statuses:
        report.status = "WARN"
    elif all(s == "SKIP" for s in statuses):
        report.status = "SKIP"
    else:
        report.status = "PASS"
    return report


def write_markdown_report(reports: list[ServerReport], out_path: Path) -> None:
    lines = [
        "# Off-Grid Workstation — Exhaustive MCP Verification Report",
        f"- **Generated:** {time.strftime('%Y-%m-%d %H:%M:%S')}",
        "",
        "| Tier | MCP Server | Status | Tools | Passed / Total Checks | Notes |",
        "| :--- | :--- | :--- | ---: | ---: | :--- |",
    ]
    for r in reports:
        p_cnt = sum(1 for c in r.checks if c.status == "PASS")
        notes = "; ".join(f"{c.name}: {c.detail[:80]}" for c in r.checks if c.status in ("FAIL", "WARN", "SKIP")) or "All checks green"
        lines.append(f"| {r.tier} | `{r.server_name}` | **{r.status}** | {r.tools_count} | {p_cnt}/{len(r.checks)} | {notes} |")
    lines.append("")
    for r in reports:
        lines.append(f"## `{r.server_name}` ({r.tier}) — {r.status}")
        lines.append(f"- Config: `{r.config_path}` | Tools ({r.tools_count}): `{', '.join(r.tool_names[:15])}`")
        for c in r.checks:
            lines.append(f"  - [{c.status}] **{c.name}** ({c.latency_ms:.1f} ms): {c.detail}")
        lines.append("")
    out_path.write_text("\n".join(lines), encoding="utf-8")


def main() -> int:
    global USE_COLOR
    ap = argparse.ArgumentParser(description="Exhaustive, pedagogical verbose MCP test suite for all Kilo Code servers")
    ap.add_argument("--tier", choices=["all", "global", "ml", "lean", "gamedev"], default="all")
    ap.add_argument("--server", default="", help="Test only a specific MCP server name (e.g. local-research-library)")
    ap.add_argument("--include-gamedev", action="store_true", help="Include Blender & UE5 GameDev MCP servers")
    ap.add_argument("--raw", action="store_true", help="Print full untruncated JSON-RPC wire frames and tool outputs")
    ap.add_argument("--allow-writes", action="store_true", help="Allow test write in qdrant-memory (memory server always cleans up)")
    ap.add_argument("--no-color", action="store_true", help="Disable ANSI terminal colors")
    ap.add_argument("--save-report", type=Path, default=None, help="Save a Markdown summary report to this path")
    args = ap.parse_args()

    if args.no_color:
        USE_COLOR = False

    ssd_root = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
    tiers = [
        ("global", Path.home() / ".config/kilo/kilo.jsonc", ssd_root / "workspace"),
        ("ml", ssd_root / "workspace/.kilo/kilo.jsonc", ssd_root / "workspace"),
        ("lean", ssd_root / "lean/master-workspace/.kilo/kilo.jsonc", ssd_root / "lean/master-workspace"),
    ]
    if args.include_gamedev or args.tier == "gamedev":
        tiers.append(("gamedev", ssd_root / "gamedev-workspace/.kilo/kilo.jsonc", ssd_root / "gamedev-workspace"))

    print(bold("=" * 84))
    print(bold("  OFF-GRID RESEARCH WORKSTATION — EXHAUSTIVE PEDAGOGICAL MCP TEST SUITE"))
    print(bold("=" * 84))
    print(f"  Protocol : MCP JSON-RPC 2.0 ({PROTOCOL_VERSION}) over raw stdio / Streamable HTTP")
    print(f"  Mode     : tier={args.tier} | server_filter={args.server or '*'} | raw={args.raw}")

    reports: list[ServerReport] = []
    for tier_name, cfg_path, cwd in tiers:
        if args.tier != "all" and args.tier != tier_name:
            continue
        if not cfg_path.exists():
            print(f"\n{yellow(f'[SKIP TIER {tier_name}] Config file not found: {cfg_path}')}")
            continue
        cfg = load_kilo_config(cfg_path)
        mcps = cfg.get("mcp") or {}
        for srv_name, srv_cfg in mcps.items():
            if args.server and args.server.lower() != srv_name.lower():
                continue
            if srv_cfg.get("type") == "remote":
                rep = test_remote_http_mcp(tier_name, srv_name, srv_cfg, str(cfg_path), args.raw)
            else:
                rep = test_stdio_mcp(
                    tier_name, srv_name, srv_cfg, str(cfg_path), cwd,
                    verbose_raw=args.raw, allow_writes=args.allow_writes,
                )
            reports.append(rep)

    print(f"\n{'=' * 84}")
    print(bold("  FINAL MCP AUDIT SUMMARY"))
    print(f"{'=' * 84}")
    print(f"  {'TIER':8s} {'MCP SERVER':26s} {'STATUS':8s} {'TOOLS':6s} {'CHECKS':10s}")
    print(f"  {'-' * 64}")
    fail_cnt = 0
    for r in reports:
        p_cnt = sum(1 for c in r.checks if c.status == "PASS")
        color_fn = {"PASS": green, "WARN": yellow, "SKIP": cyan, "FAIL": red}.get(r.status, str)
        if r.status == "FAIL":
            fail_cnt += 1
        print(f"  {r.tier:8s} {r.server_name:26s} {color_fn(f'{r.status:8s}')} {r.tools_count:<6d} {p_cnt}/{len(r.checks)}")

    if args.save_report:
        write_markdown_report(reports, args.save_report)
        print(f"\n>>> Saved full Markdown report -> {args.save_report}")

    print(f"\n>>> Done: {len(reports)} server(s) audited | {fail_cnt} failure(s).")
    return 1 if fail_cnt > 0 else 0


if __name__ == "__main__":
    raise SystemExit(main())
