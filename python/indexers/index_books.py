#!/usr/bin/env python3
"""
Checkpointed, Incremental, Multi-Format Scientific Book Indexer for Qdrant (`scientific_books_library`).
Indexes:
  1. $BOOKS_DIR/open_access/** (source_tier="open_access")
  2. $BOOKS_DIR/personal/**    (source_tier="personal" — YOUR OWN DROP-IN BOOKS!)
  3. $ARXIV_DOMAINS_DIR/living_libraries/lurie_texts/** (source_tier="open_access", domain="lurie_monographs")

Supported formats: .pdf, .epub, .xps, .fb2 (via PyMuPDF page-aware extraction), plus .md, .txt, .tex.
- Tracks every book by (file_path, mtime_ns, size_bytes) in $LIB_ROOT/index_state.sqlite (`books_done`).
- Re-running after dropping new books into /srv/lab/books/personal/ skips all already-indexed books
  in <1s and ONLY embeds the new/modified files (100% offline-safe once bge-m3 is cached!).
"""
import argparse
import gc
import os
import re
import signal
import sqlite3
import time
import uuid
import zipfile
from html import unescape
from pathlib import Path

import fitz  # PyMuPDF (supports PDF, EPUB, XPS, FB2)
import torch
from qdrant_client import QdrantClient, models
from sentence_transformers import SentenceTransformer

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
BOOKS_DIR = Path(os.environ.get("BOOKS_DIR", "/mnt/lab-hdd/lab-data/books"))
ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains"))
QDRANT_URL = os.environ.get("QDRANT_URL", "http://127.0.0.1:6333")
STATE_DB = LIB_ROOT / "index_state.sqlite"
COLLECTION = "scientific_books_library"

SUPPORTED_EXTS = {".pdf", ".epub", ".xps", ".fb2", ".md", ".txt", ".tex"}
SKIP_NAMES = {"README_PUT_YOUR_BOOKS_HERE.txt", "README.md", "LICENSE", "LICENSE.md"}
SKIP_DIRS = {".git", ".lake", "node_modules", "__pycache__", "build"}

_STOP_REQUESTED = False


def _handle_signal(signum, _frame):
    global _STOP_REQUESTED
    _STOP_REQUESTED = True
    print(f"\n[{ts()}] [SIGNAL {signum}] Finishing active book & saving SQLite checkpoint...", flush=True)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def init_state_db() -> sqlite3.Connection:
    STATE_DB.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(STATE_DB), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA busy_timeout=60000;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS books_done (
            file_path TEXT PRIMARY KEY,
            source_tier TEXT NOT NULL,
            domain TEXT NOT NULL,
            book_title TEXT NOT NULL,
            mtime_ns INTEGER NOT NULL,
            size_bytes INTEGER NOT NULL,
            page_count INTEGER NOT NULL,
            chunk_count INTEGER NOT NULL,
            indexed_at REAL NOT NULL
        )
        """
    )
    conn.commit()
    return conn


def ensure_collection(client: QdrantClient, reset: bool) -> None:
    if reset and client.collection_exists(COLLECTION):
        print(f"[{ts()}] --reset requested: clearing '{COLLECTION}'...", flush=True)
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
            for field in ("source_tier", "domain", "book_title"):
                client.create_payload_index(COLLECTION, field, models.PayloadSchemaType.KEYWORD)
        except Exception as exc:
            if not client.collection_exists(COLLECTION):
                raise exc


def clean_title(path: Path) -> str:
    parts = path.parts
    if "06_mit_ocw" in parts:
        idx = parts.index("06_mit_ocw")
        # Layout: .../06_mit_ocw/<dept>/<course_slug>/.../<file>
        if idx + 2 < len(parts):
            course_slug = parts[idx + 2]
            fname = re.sub(r"^[0-9a-f]{24,}_", "", path.stem)
            clean_fname = re.sub(r"[_-]+", " ", fname).strip()
            return f"MIT OCW {course_slug} — {clean_fname}"
    return re.sub(r"[_\-]+", " ", path.stem).strip()


def extract_book_chunks(book_path: Path, chunk_size: int = 1800, overlap: int = 250) -> tuple[int, list[dict]]:
    ext = book_path.suffix.lower()
    chunks: list[dict] = []

    if ext in {".pdf", ".epub", ".xps", ".fb2"}:
        try:
            doc = fitz.open(str(book_path))
            page_count = len(doc)
            buf = ""
            buf_page_start = 1
            for pg_idx in range(page_count):
                pg_num = pg_idx + 1
                pg_txt = doc[pg_idx].get_text() or ""
                if not pg_txt.strip():
                    continue
                if not buf:
                    buf_page_start = pg_num
                buf = (buf + "\n" + pg_txt) if buf else pg_txt
                while len(buf) >= chunk_size:
                    piece = buf[:chunk_size].strip()
                    if len(piece) >= 60:
                        chunks.append({
                            "page_start": buf_page_start,
                            "page_end": pg_num,
                            "text": piece,
                        })
                    buf = buf[chunk_size - overlap :]
                    buf_page_start = pg_num
            if len(buf.strip()) >= 60:
                chunks.append({
                    "page_start": buf_page_start,
                    "page_end": page_count,
                    "text": buf.strip(),
                })
            doc.close()
            return page_count, chunks
        except Exception as exc:
            if ext == ".epub":
                try:
                    texts = []
                    with zipfile.ZipFile(book_path, "r") as zf:
                        for name in sorted(zf.namelist()):
                            if name.lower().endswith((".xhtml", ".html", ".htm")):
                                raw = zf.read(name).decode("utf-8", errors="ignore")
                                stripped = re.sub(r"<[^>]+>", " ", raw)
                                texts.append(re.sub(r"\s+", " ", unescape(stripped)).strip())
                    full_txt = "\n\n".join(t for t in texts if t)
                    i = 0
                    while i < len(full_txt):
                        piece = full_txt[i : i + chunk_size].strip()
                        if len(piece) >= 60:
                            chunks.append({"page_start": 0, "page_end": 0, "text": piece})
                        i += chunk_size - overlap
                    return len(texts), chunks
                except Exception:
                    pass
            print(f"    [WARN] Failed to extract {book_path.name}: {exc}", flush=True)
            return 0, []

    try:
        full_txt = book_path.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return 0, []
    i = 0
    while i < len(full_txt):
        piece = full_txt[i : i + chunk_size].strip()
        if len(piece) >= 60:
            v_page = (i // 3000) + 1
            chunks.append({"page_start": v_page, "page_end": v_page + 1, "text": piece})
        i += chunk_size - overlap
    return max(1, len(full_txt) // 3000), chunks


def discover_books(only_tier: str = "") -> list[tuple[str, str, Path]]:
    roots = [
        ("open_access", BOOKS_DIR / "open_access"),
        ("personal", BOOKS_DIR / "personal"),
        ("open_access", ARXIV_DOMAINS_DIR / "living_libraries/lurie_texts"),
    ]
    found: list[tuple[str, str, Path]] = []
    seen = set()
    for tier, root in roots:
        if only_tier and tier != only_tier:
            continue
        if not root.exists():
            continue
        for p in sorted(root.rglob("*")):
            if not p.is_file():
                continue
            if any(part in SKIP_DIRS for part in p.parts):
                continue
            if p.name in SKIP_NAMES or p.suffix.lower() not in SUPPORTED_EXTS:
                continue
            rp = str(p.resolve())
            if rp in seen:
                continue
            seen.add(rp)
            try:
                rel_parts = p.relative_to(root).parts
                domain = rel_parts[0] if len(rel_parts) > 1 else (root.name if root.name == "lurie_texts" else "general")
            except Exception:
                domain = "general"
            found.append((tier, domain, p))
    return found


def main() -> None:
    signal.signal(signal.SIGINT, _handle_signal)
    signal.signal(signal.SIGTERM, _handle_signal)

    ap = argparse.ArgumentParser(description="Incremental multi-format scientific book Qdrant indexer")
    ap.add_argument("--tier", choices=["", "open_access", "personal"], default="", help="Restrict to one book tier")
    ap.add_argument("--shard", default="0/1", help="Deterministic file shard i/N for dual-GPU workers (e.g. 0/2, 1/2)")
    ap.add_argument("--batch-size", type=int, default=int(os.environ.get("BOOKS_EMBED_BATCH", "96")))
    ap.add_argument("--reset", action="store_true", help="Wipe collection and SQLite checkpoint before re-indexing")
    args = ap.parse_args()

    shard_idx, shard_total = (int(x) for x in args.shard.split("/"))
    assert 0 <= shard_idx < shard_total
    tag = f"[Books Shard {shard_idx+1}/{shard_total}]"

    conn = init_state_db()
    if args.reset and shard_idx == 0:
        conn.execute("DELETE FROM books_done")
        conn.commit()

    client = QdrantClient(url=QDRANT_URL, timeout=120)
    ensure_collection(client, reset=(args.reset and shard_idx == 0))

    done_map = {
        r[0]: (r[1], r[2])
        for r in conn.execute("SELECT file_path, mtime_ns, size_bytes FROM books_done")
    }
    all_books = discover_books(args.tier)
    pending = []
    skipped = 0
    for b_idx, (tier, domain, bpath) in enumerate(all_books):
        if b_idx % shard_total != shard_idx:
            continue
        try:
            st = bpath.stat()
        except OSError:
            continue
        if st.st_size < 128:
            continue
        prev = done_map.get(str(bpath))
        if prev is not None and prev == (st.st_mtime_ns, st.st_size):
            skipped += 1
            continue
        pending.append((tier, domain, bpath, st.st_mtime_ns, st.st_size))

    print(
        f"[{ts()}] Scientific Books: {len(all_books)} discovered | {skipped} ALREADY indexed (skipped) | {len(pending)} pending",
        flush=True,
    )
    if not pending:
        print(f"[{ts()}] All books in '{COLLECTION}' are up to date!", flush=True)
        conn.close()
        return

    model_dir = MODELS_DIR / "embeddings/bge-m3"
    use_bf16 = torch.cuda.is_available()
    model_kwargs = {"torch_dtype": torch.bfloat16} if use_bf16 else {}
    embedder = SentenceTransformer(
        str(model_dir) if model_dir.exists() else "BAAI/bge-m3",
        model_kwargs=model_kwargs,
        local_files_only=model_dir.exists(),
    )
    embedder.max_seq_length = 1024
    print(f"[{ts()}] Loaded bge-m3 on device={embedder.device} (bf16={use_bf16})", flush=True)

    for idx, (tier, domain, bpath, mtime_ns, size_bytes) in enumerate(pending, 1):
        if _STOP_REQUESTED:
            break
        t0 = time.time()
        title = clean_title(bpath)
        page_count, chunks = extract_book_chunks(bpath)
        if not chunks:
            conn.execute(
                "INSERT OR REPLACE INTO books_done VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?)",
                (str(bpath), tier, domain, title, mtime_ns, size_bytes, page_count, time.time()),
            )
            conn.commit()
            continue

        for w_start in range(0, len(chunks), 256):
            window = chunks[w_start : w_start + 256]
            texts = [f"[{title} | pp.{c['page_start']}-{c['page_end']}]\n{c['text']}" for c in window]
            vecs = embedder.encode(
                texts,
                batch_size=args.batch_size,
                normalize_embeddings=True,
                show_progress_bar=False,
            )
            pts = [
                models.PointStruct(
                    id=str(uuid.uuid5(uuid.NAMESPACE_URL, f"book:{bpath}:{w_start + j}")),
                    vector=v.tolist(),
                    payload={
                        "source_tier": tier,
                        "domain": domain,
                        "book_title": title,
                        "file_path": str(bpath),
                        "page_start": c["page_start"],
                        "page_end": c["page_end"],
                        "chunk_idx": w_start + j,
                        "text": c["text"],
                    },
                )
                for j, (c, v) in enumerate(zip(window, vecs))
            ]
            client.upsert(collection_name=COLLECTION, points=pts, wait=False)
            del vecs, pts

        conn.execute(
            "INSERT OR REPLACE INTO books_done VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (str(bpath), tier, domain, title, mtime_ns, size_bytes, page_count, len(chunks), time.time()),
        )
        conn.commit()
        if idx % 10 == 0:
            gc.collect()
            if torch.cuda.is_available():
                torch.cuda.empty_cache()
        print(
            f"[{ts()}] [{idx:3d}/{len(pending):3d}] Indexed [{tier}/{domain}] {title} "
            f"({page_count} pp, {len(chunks)} chunks) in {time.time() - t0:.1f}s",
            flush=True,
        )

    conn.close()
    print(f"[{ts()}] >>> Finished indexing scientific books into Qdrant collection '{COLLECTION}'.", flush=True)


if __name__ == "__main__":
    main()
