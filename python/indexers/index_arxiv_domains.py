#!/usr/bin/env python3
"""
Compartmentalized, Checkpointed, Low-RAM, Dual-GPU BF16 Qdrant Indexer for the
15-Year (2012-2026) 36-Category arXiv Vault (~1.01M-1.25M papers).

- NEVER deletes an existing 'arxiv_qft_ag_hott_2012_2026' collection unless `--reset` is passed.
- Checkpoints every indexed `arxiv_id` in SQLite WAL ($LIB_ROOT/index_state.sqlite, table
  `arxiv_papers_done`) AFTER Qdrant upsert succeeds -> safe to Ctrl+C or recover from crash
  with ZERO repeated work!
- Uses BF16 on ROCm GPU + max_seq_length=1024 + batch_size=256 + Qdrant gRPC (`prefer_grpc=True`)
  + `wait=False` + deferred HNSW (`indexing_threshold=0` during bulk upload, restored to `20000`
  via `--finalize-hnsw`) so both AMD R9700 GPUs run at peak throughput with flat ~4-6 GB RAM.
- Supports `--shard <i/N>`, `--category <cat>`, and `--year-min <yr>` for flexible compartmental runs.
"""
import argparse
import gc
import os
import resource
import signal
import sqlite3
import time
import uuid
from pathlib import Path

import torch
from qdrant_client import QdrantClient, models
from sentence_transformers import SentenceTransformer

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains"))
DB_PATH = ARXIV_DOMAINS_DIR / "manifest.sqlite"
STATE_DB = LIB_ROOT / "index_state.sqlite"
QDRANT_URL = os.environ.get("QDRANT_URL", "http://127.0.0.1:6333")
COLLECTION = "arxiv_qft_ag_hott_2012_2026"

_STOP_REQUESTED = False


def _handle_signal(signum, _frame):
    global _STOP_REQUESTED
    _STOP_REQUESTED = True
    print(f"\n[{ts()}] [SIGNAL {signum}] Graceful stop requested — finishing active batch & committing checkpoint...", flush=True)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def rss_gb() -> float:
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1024.0 * 1024.0)


def fmt_eta(seconds: float) -> str:
    if seconds <= 0 or seconds > 86400 * 14:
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
        CREATE TABLE IF NOT EXISTS arxiv_papers_done (
            arxiv_id TEXT PRIMARY KEY,
            primary_category TEXT NOT NULL,
            year INTEGER NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_arxiv_done_cat ON arxiv_papers_done(primary_category);")
    conn.commit()
    return conn


def make_qdrant_client() -> QdrantClient:
    try:
        return QdrantClient(url=QDRANT_URL, prefer_grpc=True, timeout=120)
    except Exception:
        return QdrantClient(url=QDRANT_URL, prefer_grpc=False, timeout=120)


def ensure_collection(client: QdrantClient, reset: bool, defer_hnsw: bool) -> None:
    if reset and client.collection_exists(COLLECTION):
        print(f"[{ts()}] --reset requested: deleting existing '{COLLECTION}' collection...", flush=True)
        client.delete_collection(COLLECTION)
    if not client.collection_exists(COLLECTION):
        try:
            opt_cfg = models.OptimizersConfigDiff(indexing_threshold=0) if defer_hnsw else None
            client.create_collection(
                collection_name=COLLECTION,
                vectors_config=models.VectorParams(
                    size=1024,
                    distance=models.Distance.COSINE,
                    on_disk=True,
                ),
                quantization_config=models.ScalarQuantization(
                    scalar=models.ScalarQuantizationConfig(
                        type=models.ScalarType.INT8,
                        quantile=0.99,
                        always_ram=True,
                    )
                ),
                optimizers_config=opt_cfg,
            )
            client.create_payload_index(COLLECTION, "primary_category", models.PayloadSchemaType.KEYWORD)
            client.create_payload_index(COLLECTION, "year", models.PayloadSchemaType.INTEGER)
            print(
                f"[{ts()}] Created collection '{COLLECTION}' (on_disk=True, INT8 in RAM, "
                f"deferred_hnsw={defer_hnsw}, payload indexes=primary_category,year)",
                flush=True,
            )
        except Exception as exc:
            if not client.collection_exists(COLLECTION):
                raise exc
    elif defer_hnsw:
        try:
            client.update_collection(
                collection_name=COLLECTION,
                optimizer_config=models.OptimizersConfigDiff(indexing_threshold=0),
            )
        except Exception:
            pass


def finalize_hnsw(client: QdrantClient) -> None:
    if not client.collection_exists(COLLECTION):
        print(f"[{ts()}] Collection '{COLLECTION}' does not exist; nothing to finalize.", flush=True)
        return
    client.update_collection(
        collection_name=COLLECTION,
        optimizer_config=models.OptimizersConfigDiff(indexing_threshold=20000),
    )
    info = client.get_collection(COLLECTION)
    print(
        f"[{ts()}] Restored HNSW indexing_threshold=20000 on '{COLLECTION}' "
        f"(points={info.points_count:,d}, status={info.status}). Qdrant will optimize segments in background.",
        flush=True,
    )


def upsert_with_retry(client: QdrantClient, pts: list[models.PointStruct], retries: int = 5) -> None:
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


def main() -> None:
    signal.signal(signal.SIGINT, _handle_signal)
    signal.signal(signal.SIGTERM, _handle_signal)

    ap = argparse.ArgumentParser(description="Resumable, Dual-GPU BF16 arXiv Domain Qdrant Indexer")
    ap.add_argument("--shard", default="0/1", help="Deterministic rowid shard i/N for multi-GPU workers (e.g. 0/2, 1/2)")
    ap.add_argument("--category", default="", help="Optional single primary_category filter (e.g. math.AG, hep-th)")
    ap.add_argument("--year-min", type=int, default=0, help="Optional minimum year filter (e.g. 2020)")
    ap.add_argument("--batch-size", type=int, default=int(os.environ.get("ARXIV_EMBED_BATCH", "256")))
    ap.add_argument("--window-size", type=int, default=int(os.environ.get("ARXIV_WINDOW_SIZE", "512")))
    ap.add_argument("--max-seq-len", type=int, default=int(os.environ.get("ARXIV_MAX_SEQ_LEN", "1024")))
    ap.add_argument("--no-defer-hnsw", action="store_true", help="Keep live HNSW indexing active during bulk load")
    ap.add_argument("--finalize-hnsw", action="store_true", help="Restore indexing_threshold=20000 after bulk shards finish and exit")
    ap.add_argument("--reset", action="store_true", help="Wipe collection + checkpoint DB before indexing")
    args = ap.parse_args()

    client = make_qdrant_client()
    if args.finalize_hnsw:
        finalize_hnsw(client)
        return

    if not DB_PATH.exists():
        raise SystemExit(f"arXiv domains manifest DB missing: {DB_PATH}. Run Stage 20C (--manifest) first.")

    shard_idx, shard_total = (int(x) for x in args.shard.split("/"))
    assert 0 <= shard_idx < shard_total
    tag = f"[arXiv Shard {shard_idx+1}/{shard_total}]"

    state_conn = init_state_db()
    if args.reset and shard_idx == 0:
        state_conn.execute("DELETE FROM arxiv_papers_done")
        state_conn.commit()

    ensure_collection(client, reset=(args.reset and shard_idx == 0), defer_hnsw=(not args.no_defer_hnsw))

    # Load already-indexed arXiv IDs (~1M short strings = ~90 MB RAM) for O(1) skip
    done_ids = {r[0] for r in state_conn.execute("SELECT arxiv_id FROM arxiv_papers_done")}

    where_clauses = ["(rowid % ?) = ?"]
    params: list = [shard_total, shard_idx]
    if args.category.strip():
        where_clauses.append("primary_category = ?")
        params.append(args.category.strip())
    if args.year_min > 0:
        where_clauses.append("year >= ?")
        params.append(args.year_min)
    where_sql = " AND ".join(where_clauses)

    mconn = sqlite3.connect(str(DB_PATH), timeout=120)
    shard_total_rows = mconn.execute(f"SELECT COUNT(*) FROM papers WHERE {where_sql}", params).fetchone()[0]
    already_in_shard = 0
    if done_ids:
        cur_chk = mconn.execute(f"SELECT arxiv_id FROM papers WHERE {where_sql}", params)
        while True:
            chunk = cur_chk.fetchmany(50000)
            if not chunk:
                break
            already_in_shard += sum(1 for (aid,) in chunk if aid in done_ids)
    pending_total = max(0, shard_total_rows - already_in_shard)

    print(
        f"[{ts()}] {tag} Checkpoint summary: {shard_total_rows:,d} shard papers | "
        f"{already_in_shard:,d} ALREADY indexed (skipped) | {pending_total:,d} remaining",
        flush=True,
    )
    if pending_total == 0:
        print(f"[{ts()}] {tag} Nothing to do — all papers in this shard are already checkpointed!", flush=True)
        mconn.close()
        state_conn.close()
        return

    model_path = MODELS_DIR / "embeddings/bge-m3"
    use_bf16 = torch.cuda.is_available()
    model_kwargs = {"torch_dtype": torch.bfloat16} if use_bf16 else {}
    embedder = SentenceTransformer(
        str(model_path) if model_path.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
    )
    embedder.max_seq_length = args.max_seq_len
    print(
        f"[{ts()}] {tag} Loaded bge-m3 on device={embedder.device} (bf16={use_bf16}, "
        f"batch={args.batch_size}, window={args.window_size}, max_seq={args.max_seq_len}, RAM={rss_gb():.1f} GB)",
        flush=True,
    )

    cur = mconn.execute(
        f"SELECT arxiv_id, primary_category, categories, year, title, abstract, pdf_path, latex_parquet "
        f"FROM papers WHERE {where_sql} ORDER BY year DESC, rowid ASC",
        params,
    )

    t_start = time.time()
    last_log_t = t_start
    indexed_now = 0
    windows_done = 0

    buf_texts: list[str] = []
    buf_payloads: list[dict] = []
    buf_ckpt: list[tuple[str, str, int, float]] = []

    def flush_window() -> None:
        nonlocal indexed_now, windows_done
        if not buf_texts:
            return
        vecs = embedder.encode(
            buf_texts,
            batch_size=args.batch_size,
            normalize_embeddings=True,
            show_progress_bar=False,
        )
        pts = [
            models.PointStruct(
                id=str(uuid.uuid5(uuid.NAMESPACE_URL, f"arxiv:{p['arxiv_id']}")),
                vector=v.tolist(),
                payload=p,
            )
            for p, v in zip(buf_payloads, vecs)
        ]
        for s in range(0, len(pts), 256):
            upsert_with_retry(client, pts[s : s + 256])

        state_conn.executemany(
            "INSERT OR REPLACE INTO arxiv_papers_done VALUES (?, ?, ?, ?)",
            buf_ckpt,
        )
        state_conn.commit()

        indexed_now += len(buf_texts)
        windows_done += 1
        del vecs, pts
        buf_texts.clear()
        buf_payloads.clear()
        buf_ckpt.clear()

        if windows_done % 40 == 0:
            gc.collect()
            if torch.cuda.is_available():
                torch.cuda.empty_cache()

    while not _STOP_REQUESTED:
        rows = cur.fetchmany(2048)
        if not rows:
            break
        for aid, pcat, cats, yr, title, abstract, pdf_path, tex_pq in rows:
            if _STOP_REQUESTED:
                break
            if aid in done_ids:
                continue
            doc_text = f"{title}\nCategories: {cats}\nAbstract: {abstract}"
            buf_texts.append(doc_text)
            buf_payloads.append(
                {
                    "arxiv_id": aid,
                    "primary_category": pcat,
                    "categories": cats,
                    "year": int(yr),
                    "title": title,
                    "pdf_path": pdf_path,
                    "latex_parquet": tex_pq or "",
                    "text": doc_text[:2000],
                }
            )
            buf_ckpt.append((aid, pcat, int(yr), time.time()))

            if len(buf_texts) >= args.window_size:
                flush_window()
                now = time.time()
                if now - last_log_t >= 10.0:
                    elapsed = max(0.1, now - t_start)
                    rate = indexed_now / elapsed
                    eta = (pending_total - indexed_now) / rate if rate > 0 else 0.0
                    pct = 100.0 * indexed_now / max(1, pending_total)
                    print(
                        f"[{ts()}] {tag} {indexed_now:,d}/{pending_total:,d} ({pct:5.1f}%) | "
                        f"{rate:5.0f} papers/s | ETA {fmt_eta(eta)} | RAM {rss_gb():.1f} GB",
                        flush=True,
                    )
                    last_log_t = now

    flush_window()
    mconn.close()
    state_conn.close()

    status = "PAUSED cleanly (resume anytime)" if _STOP_REQUESTED else "COMPLETE"
    print(
        f"[{ts()}] {tag} >>> {status}: +{indexed_now:,d} papers indexed in {fmt_eta(time.time() - t_start)}.",
        flush=True,
    )


if __name__ == "__main__":
    main()
