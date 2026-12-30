#!/usr/bin/env python3
"""
Checkpointed, Incremental, BF16 Qdrant Indexer for the Full-History NeurIPS (1987-2026)
& ICLR (2013-2026) Archive (~56.5K papers).
- NEVER deletes an existing 'iclr_neurips_2022_2026' collection unless `--reset` is passed.
- Tracks every indexed `forum_id` in SQLite WAL ($LIB_ROOT/index_state.sqlite, table `conf_papers_done`)
  so backfilling 1987-2021 embeds ONLY the newly added historical papers!
"""
import argparse
import os
import json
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
CONFERENCES_DIR = Path(os.environ.get("CONFERENCES_DIR", "/mnt/lab-hdd/lab-data/conferences"))
DB_PATH = CONFERENCES_DIR / "manifest.sqlite"
STATE_DB = LIB_ROOT / "index_state.sqlite"
COLLECTION = "iclr_neurips_2022_2026"  # Kept stable for backward compatibility (now holds 1987-2026 full history)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def init_state_db() -> sqlite3.Connection:
    STATE_DB.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(STATE_DB), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS conf_papers_done (
            forum_id TEXT PRIMARY KEY,
            venue TEXT NOT NULL,
            year INTEGER NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.commit()
    return conn


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--reset", action="store_true", help="Wipe collection and SQLite checkpoints before indexing")
    ap.add_argument("--batch-size", type=int, default=128)
    args = ap.parse_args()

    if not DB_PATH.exists():
        raise SystemExit(f"Conference manifest DB missing: {DB_PATH}")

    state_conn = init_state_db()
    client = QdrantClient(url=os.environ.get("QDRANT_URL", "http://127.0.0.1:6333"), timeout=120)

    if args.reset:
        print(f"[{ts()}] --reset requested: clearing '{COLLECTION}' and checkpoints...", flush=True)
        if client.collection_exists(COLLECTION):
            client.delete_collection(COLLECTION)
        state_conn.execute("DELETE FROM conf_papers_done")
        state_conn.commit()

    if not client.collection_exists(COLLECTION):
        client.create_collection(
            collection_name=COLLECTION,
            vectors_config=models.VectorParams(size=1024, distance=models.Distance.COSINE, on_disk=True),
            quantization_config=models.ScalarQuantization(
                scalar=models.ScalarQuantizationConfig(type=models.ScalarType.INT8, quantile=0.99, always_ram=True)
            ),
        )
        client.create_payload_index(COLLECTION, "venue", models.PayloadSchemaType.KEYWORD)
        client.create_payload_index(COLLECTION, "year", models.PayloadSchemaType.INTEGER)

    # Seed checkpoints from existing Qdrant points if upgrading from v31-v37 (avoids re-embedding 40K 2022-2026 papers!)
    done_ids = {r[0] for r in state_conn.execute("SELECT forum_id FROM conf_papers_done")}
    if not done_ids and client.collection_exists(COLLECTION):
        info = client.get_collection(COLLECTION)
        if (info.points_count or 0) > 0:
            print(f"[{ts()}] Upgrading from pre-v38 index ({info.points_count:,d} existing points): syncing checkpoint table...", flush=True)
            offset = None
            synced = []
            while True:
                pts, offset = client.scroll(
                    collection_name=COLLECTION,
                    limit=2048,
                    offset=offset,
                    with_payload=["forum_id", "venue", "year"],
                    with_vectors=False,
                )
                for pt in pts:
                    p = pt.payload or {}
                    fid = p.get("forum_id")
                    if fid:
                        done_ids.add(fid)
                        synced.append((fid, str(p.get("venue", "")), int(p.get("year", 0)), time.time()))
                if offset is None or not pts:
                    break
            if synced:
                state_conn.executemany("INSERT OR IGNORE INTO conf_papers_done VALUES (?, ?, ?, ?)", synced)
                state_conn.commit()
            print(f"[{ts()}] Synced {len(done_ids):,d} already-indexed conference papers (will skip them!).", flush=True)

    conn = sqlite3.connect(str(DB_PATH), timeout=120)
    cloned_map = {
        slug: local_path
        for slug, local_path in conn.execute("SELECT repo_slug, local_path FROM repos WHERE status = 'cloned'")
    }
    all_rows = conn.execute(
        """
        SELECT forum_id, venue, year, decision, title, abstract, tldr, reviews_summary, pdf_path, github_urls_json
        FROM papers ORDER BY year DESC
        """
    ).fetchall()
    conn.close()

    pending = [r for r in all_rows if r[0] not in done_ids]
    print(
        f"[{ts()}] Conference Index: {len(all_rows):,d} total papers | {len(all_rows) - len(pending):,d} already indexed | {len(pending):,d} pending",
        flush=True,
    )
    if not pending:
        print(f"[{ts()}] Collection '{COLLECTION}' is 100% up to date!", flush=True)
        state_conn.close()
        return

    model_path = MODELS_DIR / "embeddings/bge-m3"
    use_bf16 = torch.cuda.is_available()
    model_kwargs = {"torch_dtype": torch.bfloat16} if use_bf16 else {}
    embedder = SentenceTransformer(
        str(model_path) if model_path.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
    )
    embedder.max_seq_length = 1024
    print(f"[{ts()}] Loaded bge-m3 on device={embedder.device} (bf16={use_bf16})", flush=True)

    WINDOW = 256
    t0 = time.time()
    for i in range(0, len(pending), WINDOW):
        slice_rows = pending[i : i + WINDOW]
        texts, payloads, ckpts = [], [], []
        for forum_id, venue, year, decision, title, abstract, tldr, rev, pdf_path, gh_json in slice_rows:
            gh_slugs = json.loads(gh_json or "[]")
            local_repos = [cloned_map[s] for s in gh_slugs if s in cloned_map]
            doc_text = f"{title}\nTLDR: {tldr}\nAbstract: {abstract}\nReviews: {(rev or '')[:900]}"
            texts.append(doc_text)
            payloads.append(
                {
                    "forum_id": forum_id,
                    "venue": venue,
                    "year": int(year),
                    "decision": decision,
                    "title": title,
                    "pdf_path": pdf_path,
                    "local_repos": local_repos,
                    "text": doc_text[:2000],
                }
            )
            ckpts.append((forum_id, venue, int(year), time.time()))
        vecs = embedder.encode(texts, batch_size=args.batch_size, normalize_embeddings=True, show_progress_bar=False)
        pts = [
            models.PointStruct(id=str(uuid.uuid5(uuid.NAMESPACE_URL, p["forum_id"])), vector=v.tolist(), payload=p)
            for p, v in zip(payloads, vecs)
        ]
        client.upsert(collection_name=COLLECTION, points=pts, wait=False)
        state_conn.executemany("INSERT OR REPLACE INTO conf_papers_done VALUES (?, ?, ?, ?)", ckpts)
        state_conn.commit()
        done_now = min(i + WINDOW, len(pending))
        if done_now % 2048 == 0 or done_now == len(pending):
            print(f"[{ts()}] Indexed {done_now:,d}/{len(pending):,d} new conference papers ({time.time() - t0:.1f}s)...", flush=True)

    state_conn.close()
    print(f"[{ts()}] >>> Finished indexing +{len(pending):,d} conference papers into Qdrant '{COLLECTION}'.", flush=True)


if __name__ == "__main__":
    main()
