#!/usr/bin/env python3
"""
Resumable Full-History (1991-2026) arXiv Domain Harvester across 36 Core + 7 Extended Categories.
Supports BOTH:
  - Modern arXiv IDs (Apr 2007 - 2026): e.g. `2401.12345`, `0704.0001`
  - Legacy pre-Apr 2007 IDs (1991 - Mar 2007): e.g. `hep-th/9901001`, `math/0304123`,
    `alg-geom/9601002`, `solv-int/9701005`, `cond-mat/0203123`
  - Legacy arXiv category aliases (`alg-geom` -> `math.AG`, `dg-ga` -> `math.DG`,
    `funct-an` -> `math.FA`, `q-alg` -> `math.QA`, `solv-int` -> `nlin.SI`, etc.)

1. Filters secemp9/arxiv-complete metadata Parquet (via DuckDB) strictly to target
   categories & years >= ARXIV_YEAR_MIN (default 1991), updating a WAL-mode SQLite manifest.
2. Streams scholarweave/arxiv-latex Parquet shards one-by-one from Hugging Face,
   automatically re-filtering shards whenever the manifest grows (e.g. 2012->1991 backfill
   or adding extended categories), and deleting each upstream shard immediately.
3. Downloads ALL matching camera-ready PDFs in parallel from Google Cloud Storage's
   public `arxiv-dataset` bucket using exact modern AND legacy archive GCS URL paths.
"""
import argparse
import concurrent.futures
import os
import re
import shutil
import sqlite3
import tempfile
import time
import urllib.request
from pathlib import Path

import duckdb
from huggingface_hub import HfApi, hf_hub_download

ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains"))
DB_PATH = ARXIV_DOMAINS_DIR / "manifest.sqlite"
META_DIR = ARXIV_DOMAINS_DIR / "metadata/secemp9-arxiv-complete/metadata"
LATEX_DIR = ARXIV_DOMAINS_DIR / "latex_parquet"
PDF_DIR = ARXIV_DOMAINS_DIR / "pdfs"
SRC_DIR = ARXIV_DOMAINS_DIR / "src_tarballs"
BULK_TMPDIR = Path(os.environ.get("BULK_TMPDIR", str(ARXIV_DOMAINS_DIR / "tmp")))

YEAR_MIN = int(os.environ.get("ARXIV_YEAR_MIN", "1991"))
TARGET_CATS = set(os.environ.get(
    "ARXIV_CATEGORIES",
    "hep-th quant-ph math-ph math.AG math.AT math.CT math.KT math.LO cs.LO hep-lat math.QA math.SG math.DG math.OC math.CV math.DS nlin.SI math.ST cs.IT cond-mat.mtrl-sci math.CA math.FA math.NA math.AP math.SP math.GT math.GN math.NT eess.SP math.PR stat.ME stat.CO math.OA math.RA math.RT math.MG gr-qc hep-ph math.CO math.AC math.GR cs.LG stat.ML",
).split())
PDF_WORKERS = int(os.environ.get("ARXIV_PDF_WORKERS", "16"))

# Modern IDs (Apr 2007+): YYMM.NNNN[N]
MODERN_ID_RE = re.compile(r"^(\d{2})(\d{2})\.\d+$")
# Old-style IDs (1991 - Mar 2007): archive[.subject]/YYMMNNN
LEGACY_ID_RE = re.compile(r"^([A-Za-z-]+(?:\.[A-Za-z-]+)?)/(\d{2})(\d{2})(\d{3})$")
VERSION_SUFFIX_RE = re.compile(r"v\d+$")

# Official Cornell arXiv legacy-to-modern category canonicalization map
LEGACY_CAT_ALIASES = {
    "alg-geom": "math.AG",
    "dg-ga": "math.DG",
    "funct-an": "math.FA",
    "q-alg": "math.QA",
    "solv-int": "nlin.SI",
    "mtrl-th": "cond-mat.mtrl-sci",
    "math.MP": "math-ph",
    "cs.NA": "math.NA",
    "math.IT": "cs.IT",
    "stat.TH": "math.ST",
    "bayes-an": "stat.ME",
    "cmp-lg": "cs.CL",
    "adap-org": "nlin.AO",
    "chao-dyn": "nlin.CD",
    "patt-sol": "nlin.PS",
    "comp-gas": "nlin.CG",
    "supr-con": "cond-mat.supr-con",
}

# Pre-1998 math sub-archives folded into `math` in GCS bucket
LEGACY_MATH_ARCHIVES = {"alg-geom", "dg-ga", "funct-an", "q-alg"}


def strip_version(raw_id: str) -> str:
    return VERSION_SUFFIX_RE.sub("", raw_id.strip())


def parse_arxiv_id(raw_id: str) -> tuple[str, int, str, str, str]:
    """
    Parse modern OR legacy arXiv identifier.
    Returns (clean_id, year, yymm, gcs_archive, gcs_num).
      - Modern `2401.12345`     -> ("2401.12345", 2024, "2401", "arxiv", "2401.12345")
      - Legacy `hep-th/9901001` -> ("hep-th/9901001", 1999, "9901", "hep-th", "9901001")
      - Legacy `math/0304123`   -> ("math/0304123", 2003, "0304", "math", "0304123")
    Returns ("", 0, "", "", "") if unparseable.
    """
    clean = strip_version(raw_id)
    m = MODERN_ID_RE.match(clean)
    if m:
        yy, mm = int(m.group(1)), m.group(2)
        year = 2000 + yy if yy < 90 else 1900 + yy
        return (clean, year, f"{m.group(1)}{mm}", "arxiv", clean)

    m_old = LEGACY_ID_RE.match(clean)
    if m_old:
        arch_full, yy_s, mm_s, seq = m_old.group(1), m_old.group(2), m_old.group(3), m_old.group(4)
        yy = int(yy_s)
        year = 2000 + yy if yy < 90 else 1900 + yy
        # GCS top-level folder uses the archive before any dot (e.g. `math.AG/0304123` -> `math`)
        gcs_arch = arch_full.split(".")[0]
        return (clean, year, f"{yy_s}{mm_s}", gcs_arch, f"{yy_s}{mm_s}{seq}")

    return ("", 0, "", "", "")


def canonicalize_category(cat: str) -> str:
    return LEGACY_CAT_ALIASES.get(cat, cat)


def init_db() -> sqlite3.Connection:
    for d in (ARXIV_DOMAINS_DIR, LATEX_DIR, PDF_DIR, SRC_DIR, BULK_TMPDIR):
        d.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(DB_PATH))
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS papers (
            arxiv_id TEXT PRIMARY KEY,
            primary_category TEXT NOT NULL,
            categories TEXT,
            year INTEGER NOT NULL,
            yymm TEXT NOT NULL,
            latest_version TEXT DEFAULT 'v1',
            title TEXT,
            authors TEXT,
            abstract TEXT,
            pdf_path TEXT,
            pdf_downloaded INTEGER DEFAULT 0,
            has_latex INTEGER DEFAULT 0,
            latex_parquet TEXT,
            src_downloaded INTEGER DEFAULT 0
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS latex_shard_state (
            shard_name TEXT PRIMARY KEY,
            target_count INTEGER NOT NULL,
            matched_count INTEGER NOT NULL,
            updated_at REAL NOT NULL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_papers_cat_yr ON papers(primary_category, year);")
    conn.commit()
    return conn


def build_manifest(conn: sqlite3.Connection) -> None:
    parquets = sorted(META_DIR.glob("*.parquet"))
    if not parquets:
        print(f"!!! No metadata Parquet files found in {META_DIR}. Ensure Stage 20C downloaded secemp9/arxiv-complete.")
        return

    print(
        f"==> [Manifest] Filtering {len(parquets)} metadata Parquet shard(s) for "
        f"{len(TARGET_CATS)} categories (year >= {YEAR_MIN}, modern + pre-2007 old-style IDs)...",
        flush=True,
    )
    dcon = duckdb.connect()
    glob_pat = str(META_DIR / "*.parquet")
    cols = [r[0] for r in dcon.execute(f"DESCRIBE SELECT * FROM read_parquet('{glob_pat}')").fetchall()]
    col_set = {c.lower(): c for c in cols}

    id_col = col_set.get("id") or col_set.get("paper_id") or col_set.get("arxiv_id")
    cat_col = col_set.get("categories") or col_set.get("category")
    title_col = col_set.get("title")
    auth_col = col_set.get("authors")
    abs_col = col_set.get("abstract")
    ver_col = col_set.get("versions") or col_set.get("latest_version") or col_set.get("version")

    if not id_col or not cat_col:
        raise RuntimeError(f"Unexpected metadata columns in {glob_pat}: {cols}")

    sel_parts = [
        f'"{id_col}" AS arxiv_id',
        f'"{cat_col}" AS categories',
        f'"{title_col}" AS title' if title_col else "'' AS title",
        f'"{auth_col}" AS authors' if auth_col else "'' AS authors",
        f'"{abs_col}" AS abstract' if abs_col else "'' AS abstract",
        f'"{ver_col}" AS ver_info' if ver_col else "'v1' AS ver_info",
    ]
    query = f"SELECT {', '.join(sel_parts)} FROM read_parquet('{glob_pat}')"
    cur = dcon.execute(query)

    before_total = conn.execute("SELECT COUNT(*) FROM papers").fetchone()[0]
    processed = 0
    batch = []
    while True:
        rows = cur.fetchmany(20000)
        if not rows:
            break
        for arxiv_id, categories, title, authors, abstract, ver_info in rows:
            if not arxiv_id or not categories:
                continue
            aid, year, yymm, _, _ = parse_arxiv_id(str(arxiv_id))
            if year < YEAR_MIN or not yymm:
                continue
            cat_str = " ".join(categories) if isinstance(categories, list) else str(categories)
            cat_tokens = cat_str.split()
            if not cat_tokens:
                continue
            primary = canonicalize_category(cat_tokens[0])
            if primary not in TARGET_CATS:
                continue

            # Resolve latest version tag (e.g. v1, v2, ...)
            latest_ver = "v1"
            if isinstance(ver_info, list) and ver_info:
                last = ver_info[-1]
                if isinstance(last, dict) and "version" in last:
                    latest_ver = str(last["version"])
                elif isinstance(last, str) and last.startswith("v"):
                    latest_ver = last
            elif isinstance(ver_info, str):
                m_v = re.findall(r"v\d+", ver_info)
                if m_v:
                    latest_ver = m_v[-1]

            # Safe filename replaces '/' -> '_' for legacy pre-2007 IDs (e.g. hep-th_9901001v1.pdf)
            safe_aid = aid.replace("/", "_")
            pdf_path = PDF_DIR / primary / yymm / f"{safe_aid}{latest_ver}.pdf"
            auth_str = ", ".join(authors) if isinstance(authors, list) else str(authors or "")
            batch.append(
                (
                    aid,
                    primary,
                    cat_str,
                    year,
                    yymm,
                    latest_ver,
                    " ".join(str(title or "").split()),
                    auth_str[:1500],
                    " ".join(str(abstract or "").split()),
                    str(pdf_path),
                )
            )
            if len(batch) >= 5000:
                conn.executemany(
                    """
                    INSERT OR IGNORE INTO papers
                    (arxiv_id, primary_category, categories, year, yymm, latest_version, title, authors, abstract, pdf_path)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    batch,
                )
                conn.commit()
                processed += len(batch)
                batch.clear()
    if batch:
        conn.executemany(
            """
            INSERT OR IGNORE INTO papers
            (arxiv_id, primary_category, categories, year, yymm, latest_version, title, authors, abstract, pdf_path)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            batch,
        )
        conn.commit()
        processed += len(batch)

    after_total = conn.execute("SELECT COUNT(*) FROM papers").fetchone()[0]
    pre2012_total = conn.execute("SELECT COUNT(*) FROM papers WHERE year < 2012").fetchone()[0]
    print(
        f"    -> Manifest ready at {DB_PATH}: {after_total:,d} total papers "
        f"(+{after_total - before_total:,d} newly added | {pre2012_total:,d} pre-2012 | {processed:,d} matched rows).",
        flush=True,
    )


def harvest_latex_parquet(conn: sqlite3.Connection, force_rescan: bool = False) -> None:
    target_ids = {r[0] for r in conn.execute("SELECT arxiv_id FROM papers")}
    if not target_ids:
        print("!!! Manifest is empty; run --manifest first.")
        return

    target_cnt = len(target_ids)
    done_shards = {
        r[0]: r[1]
        for r in conn.execute("SELECT shard_name, target_count FROM latex_shard_state")
    }
    print(
        f"==> [LaTeX Parquet] Streaming & filtering scholarweave/arxiv-latex for {target_cnt:,d} target IDs "
        f"(force_rescan={force_rescan})...",
        flush=True,
    )
    api = HfApi()
    try:
        repo_files = [f for f in api.list_repo_files("scholarweave/arxiv-latex", repo_type="dataset") if f.endswith(".parquet")]
    except Exception as exc:
        print(f"    [WARN] Could not list scholarweave/arxiv-latex: {exc}")
        return

    # Save target IDs once into a DuckDB-readable temp parquet for fast inner-joins
    dcon = duckdb.connect()
    ids_parquet = BULK_TMPDIR / "target_arxiv_ids.parquet"
    conn.execute("PRAGMA temp_store = FILE;")
    id_list = [(aid,) for aid in target_ids]
    dcon.execute("CREATE TABLE target_ids (clean_id VARCHAR)")
    dcon.executemany("INSERT INTO target_ids VALUES (?)", id_list)
    dcon.execute(f"COPY target_ids TO '{ids_parquet}' (FORMAT PARQUET)")

    for idx, rf in enumerate(sorted(repo_files), 1):
        out_shard = LATEX_DIR / f"domain_{Path(rf).name}"
        prev_cnt = done_shards.get(rf)
        # Skip ONLY if this exact manifest size was already filtered through this shard (handles 2012->1991 backfill cleanly!)
        if not force_rescan and prev_cnt == target_cnt and (out_shard.exists() or prev_cnt is not None):
            continue
        tmp_dl_dir = Path(tempfile.mkdtemp(prefix="arxiv_tex_", dir=str(BULK_TMPDIR)))
        tmp_out = out_shard.with_suffix(".parquet.part")
        try:
            local_shard = hf_hub_download(
                repo_id="scholarweave/arxiv-latex",
                filename=rf,
                repo_type="dataset",
                local_dir=str(tmp_dl_dir),
            )
            cols = [r[0] for r in dcon.execute(f"DESCRIBE SELECT * FROM read_parquet('{local_shard}')").fetchall()]
            col_map = {c.lower(): c for c in cols}
            id_c = col_map.get("arxiv_id") or col_map.get("id") or col_map.get("paper_id")
            if not id_c:
                continue
            # Normalize both modern (`2401.12345v2`) and legacy (`hep-th_9901001` or `hep-th/9901001`) IDs
            dcon.execute(
                f"""
                COPY (
                    SELECT s.*
                    FROM read_parquet('{local_shard}') s
                    INNER JOIN read_parquet('{ids_parquet}') t
                      ON replace(regexp_replace(CAST(s."{id_c}" AS VARCHAR), 'v[0-9]+$', ''), '_', '/') = t.clean_id
                ) TO '{tmp_out}' (FORMAT PARQUET, COMPRESSION ZSTD)
                """
            )
            matched_ids = dcon.execute(
                f"SELECT replace(regexp_replace(CAST(\"{id_c}\" AS VARCHAR), 'v[0-9]+$', ''), '_', '/') FROM read_parquet('{tmp_out}')"
            ).fetchall()
            if matched_ids:
                tmp_out.replace(out_shard)
                conn.executemany(
                    "UPDATE papers SET has_latex = 1, latex_parquet = ? WHERE arxiv_id = ?",
                    [(str(out_shard), m[0]) for m in matched_ids],
                )
            else:
                tmp_out.unlink(missing_ok=True)
            conn.execute(
                "INSERT OR REPLACE INTO latex_shard_state VALUES (?, ?, ?, ?)",
                (rf, target_cnt, len(matched_ids), time.time()),
            )
            conn.commit()
            print(f"    [{idx}/{len(repo_files)}] {rf} -> {len(matched_ids):,d} domain papers saved.", flush=True)
        except Exception as exc:
            tmp_out.unlink(missing_ok=True)
            print(f"    [WARN] Shard {rf} skipped: {exc}", flush=True)
        finally:
            shutil.rmtree(tmp_dl_dir, ignore_errors=True)


def build_gcs_pdf_urls(aid: str, yymm: str, ver: str) -> list[str]:
    """Return ordered list of public GCS HTTPS PDF URLs for modern AND legacy pre-2007 arXiv IDs."""
    _, _, parsed_yymm, gcs_arch, gcs_num = parse_arxiv_id(aid)
    ym = parsed_yymm or yymm
    if gcs_arch == "arxiv" or "/" not in aid:
        return [
            f"https://storage.googleapis.com/arxiv-dataset/arxiv/arxiv/pdf/{ym}/{aid}{ver}.pdf",
            f"https://storage.googleapis.com/arxiv-dataset/arxiv/arxiv/pdf/{ym}/{aid}v1.pdf",
        ]
    urls = [
        f"https://storage.googleapis.com/arxiv-dataset/arxiv/{gcs_arch}/pdf/{ym}/{gcs_num}{ver}.pdf",
        f"https://storage.googleapis.com/arxiv-dataset/arxiv/{gcs_arch}/pdf/{ym}/{gcs_num}v1.pdf",
    ]
    if gcs_arch in LEGACY_MATH_ARCHIVES:
        urls.extend([
            f"https://storage.googleapis.com/arxiv-dataset/arxiv/math/pdf/{ym}/{gcs_num}{ver}.pdf",
            f"https://storage.googleapis.com/arxiv-dataset/arxiv/math/pdf/{ym}/{gcs_num}v1.pdf",
        ])
    return urls


def _download_gcs_pdf(row: tuple[str, str, str, str]) -> tuple[str, int]:
    aid, yymm, ver, dest_str = row
    dest = Path(dest_str)
    if dest.exists() and dest.stat().st_size > 4096:
        return (aid, 1)
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(".pdf.part")

    urls = build_gcs_pdf_urls(aid, yymm, ver)
    for url in urls:
        req = urllib.request.Request(url, headers={"User-Agent": "OffGridResearchLab/1.0"})
        for attempt in range(2):
            try:
                with urllib.request.urlopen(req, timeout=45) as resp, open(tmp, "wb") as f:
                    shutil.copyfileobj(resp, f)
                if tmp.stat().st_size > 4096:
                    tmp.replace(dest)
                    return (aid, 1)
            except Exception:
                time.sleep(0.6 * (attempt + 1))
    tmp.unlink(missing_ok=True)
    return (aid, 0)


def download_pdfs(conn: sqlite3.Connection) -> None:
    pending = conn.execute(
        "SELECT arxiv_id, yymm, latest_version, pdf_path FROM papers WHERE pdf_downloaded = 0 ORDER BY year DESC"
    ).fetchall()
    print(f"==> [PDFs] Downloading {len(pending):,d} pending camera-ready PDFs from public GCS arxiv-dataset ({PDF_WORKERS} workers)...", flush=True)
    if not pending:
        return
    done = 0
    ok_batch = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=PDF_WORKERS) as ex:
        for aid, ok in ex.map(_download_gcs_pdf, pending):
            if ok:
                ok_batch.append((aid,))
            done += 1
            if len(ok_batch) >= 250:
                conn.executemany("UPDATE papers SET pdf_downloaded = 1 WHERE arxiv_id = ?", ok_batch)
                conn.commit()
                ok_batch.clear()
            if done % 2500 == 0 or done == len(pending):
                print(f"    PDF progress: {done:,d}/{len(pending):,d}", flush=True)
    if ok_batch:
        conn.executemany("UPDATE papers SET pdf_downloaded = 1 WHERE arxiv_id = ?", ok_batch)
        conn.commit()


def harvest_source_tarballs(conn: sqlite3.Connection) -> None:
    """Optional Bundle 3: Download raw arXiv e-print source tarballs w/ figures (rate-limited)."""
    pending = conn.execute(
        "SELECT arxiv_id, primary_category, yymm FROM papers WHERE src_downloaded = 0 ORDER BY year DESC"
    ).fetchall()
    print(f"==> [Raw Source Tarballs] Fetching {len(pending):,d} e-print tarballs (respects 3.1s arXiv rate limit)...", flush=True)
    for idx, (aid, pcat, yymm) in enumerate(pending, 1):
        safe_aid = aid.replace("/", "_")
        dest = SRC_DIR / pcat / yymm / f"{safe_aid}.tar.gz"
        if dest.exists() and dest.stat().st_size > 512:
            conn.execute("UPDATE papers SET src_downloaded = 1 WHERE arxiv_id = ?", (aid,))
            continue
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp = dest.with_suffix(".part")
        req = urllib.request.Request(
            f"https://export.arxiv.org/e-print/{aid}",
            headers={"User-Agent": "OffGridResearchLab/1.0 (local-academic-archive)"},
        )
        try:
            with urllib.request.urlopen(req, timeout=60) as resp, open(tmp, "wb") as f:
                shutil.copyfileobj(resp, f)
            if tmp.stat().st_size > 256:
                tmp.replace(dest)
                conn.execute("UPDATE papers SET src_downloaded = 1 WHERE arxiv_id = ?", (aid,))
        except Exception:
            tmp.unlink(missing_ok=True)
        if idx % 100 == 0:
            conn.commit()
            print(f"    Source tarball progress: {idx:,d}/{len(pending):,d}", flush=True)
        time.sleep(3.1)
    conn.commit()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", action="store_true")
    parser.add_argument("--latex", action="store_true")
    parser.add_argument("--rescan-latex", action="store_true", help="Force re-filtering all LaTeX shards")
    parser.add_argument("--pdfs", action="store_true")
    parser.add_argument("--src", action="store_true")
    args = parser.parse_args()

    conn = init_db()
    if args.manifest:
        build_manifest(conn)
    if args.latex or args.rescan_latex:
        harvest_latex_parquet(conn, force_rescan=args.rescan_latex)
    if args.pdfs:
        download_pdfs(conn)
    if args.src:
        harvest_source_tarballs(conn)
    conn.close()


if __name__ == "__main__":
    main()
