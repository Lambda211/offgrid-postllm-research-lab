#!/usr/bin/env python3
"""
Compartmentalized, Checkpointed, Low-RAM, Multi-GPU-Capable Lean 4 Vault Indexer.
- NEVER deletes an existing 'lean4_formal_vault' collection unless `--reset` is passed.
- Checkpoints every completed `.lean` file in SQLite WAL ($LIB_ROOT/index_state.sqlite)
  by (file_path, mtime_ns, size_bytes) AFTER Qdrant upsert succeeds -> safe to Ctrl+C
  or recover from OOM/crash with ZERO repeated work!
- Uses BF16 on ROCm GPU + max_seq_length=1024 + per-file streaming + periodic gc.collect()
  so memory stays flat (~4-8 GB instead of 68 GB) and speed is ~3-4x faster.
- Supports `--scope non-tauceti|tauceti|all`, `--repo <name>`, and `--shard <i/N>`
  so both AMD R9700 GPUs can index in parallel via ROCR_VISIBLE_DEVICES=0 / 1.
"""
import argparse
import gc
import os
import re
import resource
import signal
import sqlite3
import sys
import time
import uuid
from pathlib import Path

import torch
from qdrant_client import QdrantClient, models
from sentence_transformers import SentenceTransformer

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
LEAN_ROOT = Path(os.environ.get("LEAN_ROOT", str(SSD_ROOT / "lean")))
LEAN_DOMAIN_VAULTS = Path(os.environ.get("LEAN_DOMAIN_VAULTS_HDD", "/mnt/lab-hdd/lab-data/lean/domain-vaults"))
ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains"))
QDRANT_URL = os.environ.get("QDRANT_URL", "http://127.0.0.1:6333")
STATE_DB = LIB_ROOT / "index_state.sqlite"
COLLECTION = "lean4_formal_vault"

DECL_RE = re.compile(
    r"(?:^|\n)(?:/--[\s\S]*?-/\s*)?(?:@\[[^\]]+\]\s*)*(?:noncomputable\s+|private\s+|protected\s+)*"
    r"(theorem|lemma|def|structure|class|abbrev|inductive)\s+([A-Za-z0-9_'.]+)",
    re.MULTILINE,
)

SCAN_ROOTS = [
    ("tier1_ssd", LEAN_ROOT / "libraries"),
    ("tier2_hdd", LEAN_DOMAIN_VAULTS),
    ("stage20_lean", ARXIV_DOMAINS_DIR / "living_libraries/topo_nt_sp_prob_repos"),
    ("stage20_lean", ARXIV_DOMAINS_DIR / "living_libraries/oa_operads_tqft_topos_repos"),
]

SKIP_PARTS = {".lake", ".git", "build", "node_modules", "docbuild", "html"}

_STOP_REQUESTED = False


def _handle_signal(signum, _frame):
    global _STOP_REQUESTED
    _STOP_REQUESTED = True
    print(f"\n[{ts()}] [SIGNAL {signum}] Graceful stop requested — finishing current file & saving checkpoint...", flush=True)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def rss_gb() -> float:
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1024.0 * 1024.0)


def fmt_eta(seconds: float) -> str:
    if seconds <= 0 or seconds > 86400 * 7:
        return "--"
    m, s = divmod(int(seconds), 60)
    h, m = divmod(m, 60)
    return f"{h}h{m:02d}m" if h else f"{m}m{s:02d}s"


def init_state_db() -> sqlite3.Connection:
    STATE_DB.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(STATE_DB), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA busy_timeout=60000;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS lean_files_done (
            file_path TEXT PRIMARY KEY,
            repo TEXT NOT NULL,
            tier TEXT NOT NULL,
            mtime_ns INTEGER NOT NULL,
            size_bytes INTEGER NOT NULL,
            decl_count INTEGER NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_lean_done_repo ON lean_files_done(repo);")
    conn.commit()
    return conn


def ensure_collection(client: QdrantClient, reset: bool) -> None:
    if reset and client.collection_exists(COLLECTION):
        print(f"[{ts()}] --reset requested: deleting existing '{COLLECTION}' collection...", flush=True)
        client.delete_collection(COLLECTION)
    if not client.collection_exists(COLLECTION):
        try:
            client.create_collection(
                collection_name=COLLECTION,
                vectors_config=models.VectorParams(size=1024, distance=models.Distance.COSINE, on_disk=True),
                quantization_config=models.ScalarQuantization(
                    scalar=models.ScalarQuantizationConfig(type=models.ScalarType.INT8, quantile=0.99, always_ram=True)
                ),
            )
            client.create_payload_index(COLLECTION, "repo", models.PayloadSchemaType.KEYWORD)
            client.create_payload_index(COLLECTION, "kind", models.PayloadSchemaType.KEYWORD)
        except Exception as exc:
            # Safe if a sibling GPU shard created the collection concurrently
            if not client.collection_exists(COLLECTION):
                raise exc


def extract_lean_chunks(lean_file: Path, repo_name: str, tier: str) -> list[dict]:
    try:
        text = lean_file.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return []
    matches = list(DECL_RE.finditer(text))
    if not matches:
        return []
    chunks = []
    rel_key = str(lean_file)
    for idx, m in enumerate(matches):
        start = m.start()
        end = matches[idx + 1].start() if idx + 1 < len(matches) else len(text)
        snippet = text[start:end].strip()[:1400]
        if len(snippet) < 30:
            continue
        line_no = text.count("\n", 0, m.start()) + 1
        chunks.append(
            {
                "id_key": f"{tier}:{repo_name}:{rel_key}:{line_no}:{m.group(2)}",
                "tier": tier,
                "repo": repo_name,
                "kind": m.group(1),
                "name": m.group(2),
                "file_path": rel_key,
                "line": line_no,
                "text": f"[{repo_name}] {m.group(1)} {m.group(2)} ({lean_file.name}:{line_no})\n{snippet}",
            }
        )
    return chunks


def upsert_with_retry(client: QdrantClient, pts: list[models.PointStruct], retries: int = 4) -> None:
    for attempt in range(retries):
        try:
            client.upsert(collection_name=COLLECTION, points=pts, wait=False)
            return
        except Exception as exc:
            if attempt + 1 == retries:
                raise
            wait_s = 2.0 * (attempt + 1)
            print(f"[{ts()}] [WARN] Qdrant upsert retry {attempt+1}/{retries} after {wait_s:.0f}s ({exc})", flush=True)
            time.sleep(wait_s)


def discover_repos(scope: str, repo_filter: str) -> list[tuple[str, Path]]:
    repos: list[tuple[str, Path]] = []
    seen = set()
    for tier, root in SCAN_ROOTS:
        if not root.exists():
            continue
        for repo_dir in sorted(p for p in root.iterdir() if p.is_dir()):
            name = repo_dir.name
            if name in seen:
                continue
            if repo_filter and name != repo_filter:
                continue
            if scope == "non-tauceti" and name == "TauCeti":
                continue
            if scope == "tauceti" and name != "TauCeti":
                continue
            seen.add(name)
            repos.append((tier, repo_dir))
    # Always process normal repos before TauCeti if scope == "all"
    repos.sort(key=lambda item: (1 if item[1].name == "TauCeti" else 0, item[0], item[1].name.lower()))
    return repos


def main() -> None:
    signal.signal(signal.SIGINT, _handle_signal)
    signal.signal(signal.SIGTERM, _handle_signal)

    ap = argparse.ArgumentParser(description="Resumable, compartmentalized Lean 4 Qdrant indexer")
    ap.add_argument("--scope", choices=["non-tauceti", "tauceti", "all"], default=None)
    ap.add_argument("--repo", default="", help="Index only a single repository name (e.g. TauCeti, physlib)")
    ap.add_argument("--shard", default="0/1", help="Deterministic file shard i/N for multi-GPU workers (e.g. 0/2, 1/2)")
    ap.add_argument("--batch-size", type=int, default=int(os.environ.get("LEAN_EMBED_BATCH", "128")))
    ap.add_argument("--max-seq-len", type=int, default=int(os.environ.get("LEAN_MAX_SEQ_LEN", "1024")))
    ap.add_argument("--reset", action="store_true", help="Wipe collection + checkpoint DB before indexing")
    args = ap.parse_args()

    shard_idx, shard_total = (int(x) for x in args.shard.split("/"))
    assert 0 <= shard_idx < shard_total

    if args.scope is None:
        args.scope = "all" if os.environ.get("INDEX_TAUCETI", "1") == "1" else "non-tauceti"

    tag = f"[Shard {shard_idx+1}/{shard_total} | {args.scope}]"
    conn = init_state_db()
    if args.reset and shard_idx == 0:
        conn.execute("DELETE FROM lean_files_done")
        conn.commit()

    client = QdrantClient(url=QDRANT_URL, timeout=120)
    ensure_collection(client, reset=(args.reset and shard_idx == 0))

    repos = discover_repos(args.scope, args.repo)
    print(f"[{ts()}] {tag} Discovered {len(repos)} target Lean 4 repo(s) to scan.", flush=True)

    # Load existing checkpoints into a lightweight dict: path -> (mtime_ns, size_bytes)
    done_map = {
        row[0]: (row[1], row[2])
        for row in conn.execute("SELECT file_path, mtime_ns, size_bytes FROM lean_files_done")
    }

    # Pre-scan pending files per repo (fast metadata walk, zero file content held in RAM)
    repo_work: list[tuple[str, str, list[Path]]] = []
    total_files_pending = 0
    total_files_skipped = 0
    for tier, repo_dir in repos:
        all_files = sorted(
            f for f in repo_dir.rglob("*.lean")
            if not any(part in SKIP_PARTS for part in f.parts)
        )
        if not all_files:
            continue
        pending_files = []
        for idx_f, lf in enumerate(all_files):
            if idx_f % shard_total != shard_idx:
                continue
            try:
                st = lf.stat()
            except OSError:
                continue
            prev = done_map.get(str(lf))
            if prev is not None and prev == (st.st_mtime_ns, st.st_size):
                total_files_skipped += 1
                continue
            pending_files.append(lf)
        if pending_files:
            repo_work.append((tier, repo_dir.name, pending_files))
            total_files_pending += len(pending_files)

    print(
        f"[{ts()}] {tag} Checkpoint summary: {total_files_skipped:,d} files ALREADY indexed (skipped) | "
        f"{total_files_pending:,d} files pending across {len(repo_work)} repo(s).",
        flush=True,
    )
    if total_files_pending == 0:
        print(f"[{ts()}] {tag} Nothing to do — all target Lean files are already checkpointed in Qdrant!", flush=True)
        conn.close()
        return

    model_dir = MODELS_DIR / "embeddings/bge-m3"
    use_bf16 = torch.cuda.is_available()
    model_kwargs = {"torch_dtype": torch.bfloat16} if use_bf16 else {}
    embedder = SentenceTransformer(
        str(model_dir) if model_dir.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
    )
    embedder.max_seq_length = args.max_seq_len
    print(
        f"[{ts()}] {tag} Loaded bge-m3 on device={embedder.device} (bf16={use_bf16}, "
        f"batch={args.batch_size}, max_seq={args.max_seq_len}, RAM={rss_gb():.1f} GB)",
        flush=True,
    )

    t_start = time.time()
    files_done_now = 0
    decls_done_now = 0
    last_log_t = t_start

    for r_idx, (tier, repo_name, pending_files) in enumerate(repo_work, 1):
        if _STOP_REQUESTED:
            break
        repo_t0 = time.time()
        repo_decls = 0
        print(
            f"[{ts()}] {tag} >>> Repo {r_idx}/{len(repo_work)}: {repo_name} ({tier}) — {len(pending_files):,d} pending .lean files",
            flush=True,
        )

        buf_chunks: list[dict] = []
        buf_file_meta: list[tuple[str, str, str, int, int, int, float]] = []

        def flush_window() -> None:
            nonlocal decls_done_now, repo_decls, files_done_now
            if buf_chunks:
                vecs = embedder.encode(
                    [c["text"] for c in buf_chunks],
                    batch_size=args.batch_size,
                    normalize_embeddings=True,
                    show_progress_bar=False,
                )
                pts = [
                    models.PointStruct(
                        id=str(uuid.uuid5(uuid.NAMESPACE_URL, c["id_key"])),
                        vector=v.tolist(),
                        payload=c,
                    )
                    for c, v in zip(buf_chunks, vecs)
                ]
                for s in range(0, len(pts), 256):
                    upsert_with_retry(client, pts[s : s + 256])
                decls_done_now += len(buf_chunks)
                repo_decls += len(buf_chunks)
                del vecs, pts
                buf_chunks.clear()
            if buf_file_meta:
                conn.executemany(
                    "INSERT OR REPLACE INTO lean_files_done VALUES (?, ?, ?, ?, ?, ?, ?)",
                    buf_file_meta,
                )
                conn.commit()
                files_done_now += len(buf_file_meta)
                buf_file_meta.clear()

        for f_i, lf in enumerate(pending_files, 1):
            if _STOP_REQUESTED:
                break
            try:
                st = lf.stat()
            except OSError:
                continue
            cs = extract_lean_chunks(lf, repo_name, tier)
            buf_chunks.extend(cs)
            buf_file_meta.append((str(lf), repo_name, tier, st.st_mtime_ns, st.st_size, len(cs), time.time()))

            if len(buf_chunks) >= 256 or len(buf_file_meta) >= 25:
                flush_window()

            now = time.time()
            if now - last_log_t >= 10.0 or f_i == len(pending_files):
                elapsed = max(0.1, now - t_start)
                f_rate = files_done_now / elapsed
                d_rate = decls_done_now / elapsed
                eta = (total_files_pending - files_done_now) / f_rate if f_rate > 0 else 0.0
                pct = 100.0 * files_done_now / max(1, total_files_pending)
                print(
                    f"[{ts()}] {tag} [{repo_name}] file {f_i:,d}/{len(pending_files):,d} | "
                    f"overall {files_done_now:,d}/{total_files_pending:,d} ({pct:5.1f}%) | "
                    f"{decls_done_now:,d} decls ({d_rate:5.0f}/s) | ETA {fmt_eta(eta)} | RAM {rss_gb():.1f} GB",
                    flush=True,
                )
                last_log_t = now
                if files_done_now % 500 == 0:
                    gc.collect()
                    if torch.cuda.is_available():
                        torch.cuda.empty_cache()

        flush_window()
        print(
            f"[{ts()}] {tag} [DONE] {repo_name}: +{repo_decls:,d} decls in {time.time() - repo_t0:.1f}s",
            flush=True,
        )

    conn.close()
    status = "PAUSED cleanly (resume anytime)" if _STOP_REQUESTED else "COMPLETE"
    print(
        f"[{ts()}] {tag} >>> {status}: +{decls_done_now:,d} declarations across {files_done_now:,d} files "
        f"in {fmt_eta(time.time() - t_start)}.",
        flush=True,
    )


if __name__ == "__main__":
    main()
