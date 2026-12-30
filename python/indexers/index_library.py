#!/usr/bin/env python3
"""
Resumable, checkpointed, verbose Qdrant indexer for the 39 curated LLM/LRM papers.
- Never deletes an existing collection unless `--reset` is passed.
- Tracks completed papers in SQLite WAL state DB ($LIB_ROOT/index_state.sqlite).
- Uses deterministic UUIDv5 IDs and BF16 on ROCm GPU for fast, idempotent upserts.
"""
import argparse
import json
import os
import sqlite3
import time
import uuid
from pathlib import Path

import fitz  # PyMuPDF
import torch
from qdrant_client import QdrantClient
from qdrant_client.models import Distance, PointStruct, VectorParams
from sentence_transformers import SentenceTransformer

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
MODEL_DIR = MODELS_DIR / "embeddings/bge-m3"
STATE_DB = LIB_ROOT / "index_state.sqlite"
COLLECTION = "llm_lrm_research_library"


def ts() -> str:
    return time.strftime("%H:%M:%S")


def init_state_db() -> sqlite3.Connection:
    conn = sqlite3.connect(str(STATE_DB), timeout=60)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS curated_papers_done (
            arxiv_id TEXT PRIMARY KEY,
            chunk_count INTEGER NOT NULL,
            source_fmt TEXT NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.commit()
    return conn


def chunk_text(text: str, size: int = 1800, overlap: int = 250) -> list[str]:
    chunks, i = [], 0
    while i < len(text):
        chunks.append(text[i : i + size])
        i += size - overlap
    return chunks


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--reset", action="store_true", help="Wipe collection and SQLite checkpoint before indexing")
    ap.add_argument("--batch-size", type=int, default=32)
    args = ap.parse_args()

    conn = init_state_db()
    client = QdrantClient(url=os.environ.get("QDRANT_URL", "http://127.0.0.1:6333"), timeout=120)

    if args.reset:
        print(f"[{ts()}] --reset requested: clearing '{COLLECTION}' and paper checkpoints...", flush=True)
        if client.collection_exists(COLLECTION):
            client.delete_collection(COLLECTION)
        conn.execute("DELETE FROM curated_papers_done")
        conn.commit()

    if not client.collection_exists(COLLECTION):
        client.create_collection(
            collection_name=COLLECTION,
            vectors_config=VectorParams(size=1024, distance=Distance.COSINE),
        )

    done_ids = {r[0] for r in conn.execute("SELECT arxiv_id FROM curated_papers_done")}
    catalog = json.loads((LIB_ROOT / "catalog.json").read_text())
    pending = [p for p in catalog if p["arxiv_id"] not in done_ids]

    print(
        f"[{ts()}] Curated papers: {len(catalog)} total | {len(done_ids)} already checkpointed | {len(pending)} remaining",
        flush=True,
    )
    if not pending:
        print(f"[{ts()}] All curated papers already indexed in '{COLLECTION}'. Nothing to redo.", flush=True)
        conn.close()
        return

    model_kwargs = {"torch_dtype": torch.bfloat16} if torch.cuda.is_available() else {}
    embedder = SentenceTransformer(
        str(MODEL_DIR) if MODEL_DIR.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
    )
    embedder.max_seq_length = 2048
    print(f"[{ts()}] Loaded bge-m3 on device={embedder.device} (bf16={torch.cuda.is_available()})", flush=True)

    for idx_p, paper in enumerate(pending, 1):
        t0 = time.time()
        aid = paper["arxiv_id"]
        latex_dir = Path(paper["latex_dir"])
        tex_files = list(latex_dir.rglob("*.tex"))
        if tex_files:
            full_text = "\n\n".join(f.read_text(errors="ignore") for f in tex_files)
            source_fmt = "latex"
        else:
            doc = fitz.open(paper["pdf_path"])
            full_text = "\n".join(page.get_text() for page in doc)
            doc.close()
            source_fmt = "pdf"

        chunks = chunk_text(full_text)
        if not chunks:
            conn.execute(
                "INSERT OR REPLACE INTO curated_papers_done VALUES (?, 0, ?, ?)",
                (aid, source_fmt, time.time()),
            )
            conn.commit()
            continue

        vectors = embedder.encode(
            chunks,
            batch_size=args.batch_size,
            normalize_embeddings=True,
            show_progress_bar=False,
        )
        pts = [
            PointStruct(
                id=str(uuid.uuid5(uuid.NAMESPACE_URL, f"paper:{aid}:{i}")),
                vector=vec.tolist(),
                payload={
                    "arxiv_id": aid,
                    "slug": paper["slug"],
                    "title": paper["title"],
                    "published": paper["published"],
                    "source_fmt": source_fmt,
                    "chunk_idx": i,
                    "text": chunk,
                },
            )
            for i, (chunk, vec) in enumerate(zip(chunks, vectors))
        ]
        for s in range(0, len(pts), 256):
            client.upsert(collection_name=COLLECTION, points=pts[s : s + 256])

        conn.execute(
            "INSERT OR REPLACE INTO curated_papers_done VALUES (?, ?, ?, ?)",
            (aid, len(pts), source_fmt, time.time()),
        )
        conn.commit()
        dt = time.time() - t0
        print(
            f"[{ts()}] [{idx_p:2d}/{len(pending):2d}] Indexed arXiv:{aid} ({paper['slug']}) | "
            f"{len(pts):4d} chunks ({source_fmt}) in {dt:.1f}s",
            flush=True,
        )

    conn.close()
    print(f"[{ts()}] >>> Finished indexing curated papers into '{COLLECTION}'.", flush=True)


if __name__ == "__main__":
    main()
