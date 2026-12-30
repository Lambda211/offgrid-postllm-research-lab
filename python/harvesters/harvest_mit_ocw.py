#!/usr/bin/env python3
"""
Resumable, Polite MIT OpenCourseWare (MIT OCW) Full-Catalog Archiver (No Video).
- Default (MIT_OCW_DEPTS=""): Option 2 — harvests ALL ~2,588+ MIT OCW courses (CC BY-NC-SA 4.0)
  with ZERO video/audio files (~65-85 GB extracted on 12 TB HDD).
- Optional filter: pass --depts "18 8 6 3 15" (or set MIT_OCW_DEPTS) to restrict to specific departments.
- Discovery:
    1. Official MIT Learn Catalog API (`https://api.learn.mit.edu/api/v1/courses/?platform=ocw&limit=100`)
    2. Automatic fallback to `https://ocw.mit.edu/sitemap.xml` if API schema/reachability changes.
- Download & Extraction:
    - Resolves exact course `.zip` URL from `<course_url>download/` HTML (falls back to `<course_url><slug>.zip`).
    - Strictly skips any audio/video extensions (`.mp4`, `.mov`, `.mkv`, `.avi`, `.webm`, `.mp3`, `.wav`, `.m4a`).
    - Extracts directly into `$BOOKS_OPEN_ACCESS_DIR/06_mit_ocw/<dept>/<course_slug>/` so `index_books.py`
      automatically indexes every lecture note PDF, open textbook, problem set, exam solution & `.tex` file!
    - Tracks every course in SQLite WAL (`$BOOKS_OPEN_ACCESS_DIR/06_mit_ocw/manifest.sqlite`) for 100% resumability.
"""
import argparse
import concurrent.futures
import json
import os
import re
import shutil
import signal
import sqlite3
import time
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

BOOKS_DIR = Path(os.environ.get("BOOKS_DIR", "/mnt/lab-hdd/lab-data/books"))
OCW_ROOT = BOOKS_DIR / "open_access/06_mit_ocw"
DB_PATH = OCW_ROOT / "manifest.sqlite"
TMP_DIR = OCW_ROOT / "_tmp_zips"

DEFAULT_DEPTS = os.environ.get("MIT_OCW_DEPTS", "").strip()
DEFAULT_WORKERS = int(os.environ.get("MIT_OCW_WORKERS", "4"))
DEFAULT_DELAY = float(os.environ.get("MIT_OCW_DELAY", "0.4"))
KEEP_ZIPS = os.environ.get("MIT_OCW_KEEP_ZIPS", "0") == "1"

UA = "OffGridResearchLab/1.0 (Personal Academic Archive; CC-BY-NC-SA)"
VIDEO_AUDIO_EXTS = {".mp4", ".mov", ".avi", ".mkv", ".webm", ".wmv", ".flv", ".m4v", ".mp3", ".wav", ".m4a", ".ogg", ".flac"}
COURSE_SLUG_RE = re.compile(r"/courses/([A-Za-z0-9._-]+)/?")
ZIP_HREF_RE = re.compile(r'href="([^"]+\.zip)"', re.IGNORECASE)

_STOP = False


def _on_signal(signum, _frame):
    global _STOP
    _STOP = True
    print(f"\n[{ts()}] [SIGNAL {signum}] Graceful stop requested — finishing in-flight courses & committing SQLite...", flush=True)


def ts() -> str:
    return time.strftime("%H:%M:%S")


def infer_dept(course_slug: str, api_depts: list | None = None) -> str:
    """Derive clean department code (e.g. '18', '8', '6', '21M', 'RES', 'STS') from API or slug."""
    if api_depts:
        first = api_depts[0]
        if isinstance(first, dict):
            code = str(first.get("department_id") or first.get("id") or first.get("name") or "").strip()
        else:
            code = str(first).strip()
        if code:
            clean = re.sub(r"[^A-Za-z0-9._-]+", "_", code).strip("_")
            if clean:
                return clean
    head = course_slug.split("-", 1)[0].upper()
    if head in {"RES", "ES", "EC", "HST", "MAS", "IDS", "STS", "ESD", "CMS", "WGS", "SCM", "SP", "AS", "MS", "NS"}:
        return head
    m = re.match(r"^(\d+[A-Z]?)$", head)
    if m:
        return m.group(1)
    return "misc"


def parse_zip_url_from_download_html(html: str, course_url: str, slug: str) -> str:
    """Extract the official 'Download Course' package ZIP URL from a course's `/download/` HTML page."""
    base = course_url.rstrip("/") + "/"
    candidates = ZIP_HREF_RE.findall(html)
    # 1. Prefer an exact `<slug>.zip` link (the main full-course package, not small homework attachment zips)
    for href in candidates:
        if f"{slug}.zip" in href.lower():
            return urllib.parse.urljoin(base, href)
    # 2. Prefer a link near `download-course` or `/courses/<slug>/` root (not `/static_resources/`)
    for href in candidates:
        low = href.lower()
        if "/static_resources/" not in low and "/ans7870/" not in low and low.endswith(".zip"):
            return urllib.parse.urljoin(base, href)
    # 3. Deterministic fallback for MIT OCW Hugo static site convention
    return f"https://ocw.mit.edu/courses/{slug}/{slug}.zip"


def init_db() -> sqlite3.Connection:
    OCW_ROOT.mkdir(parents=True, exist_ok=True)
    TMP_DIR.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(DB_PATH), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS ocw_courses (
            slug TEXT PRIMARY KEY,
            dept TEXT NOT NULL,
            course_number TEXT,
            title TEXT,
            course_url TEXT NOT NULL,
            zip_url TEXT,
            local_dir TEXT,
            files_extracted INTEGER DEFAULT 0,
            bytes_extracted INTEGER DEFAULT 0,
            status TEXT DEFAULT 'pending',
            error_msg TEXT,
            updated_at REAL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_ocw_status ON ocw_courses(status);")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_ocw_dept ON ocw_courses(dept);")
    conn.commit()
    return conn


def _http_get_bytes(url: str, timeout: int = 30) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json,text/html,application/xml,*/*"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def discover_via_learn_api(conn: sqlite3.Connection) -> int:
    """Paginate the official MIT Learn API for all platform=ocw courses."""
    next_url = "https://api.learn.mit.edu/api/v1/courses/?platform=ocw&limit=100"
    total_seen = 0
    page = 0
    while next_url and not _STOP:
        page += 1
        try:
            raw = _http_get_bytes(next_url, timeout=30)
            data = json.loads(raw.decode("utf-8", errors="ignore"))
        except Exception as exc:
            print(f"[{ts()}] [WARN] MIT Learn API page {page} failed ({exc}); stopping API scan.", flush=True)
            break

        results = data.get("results") or []
        if not results:
            break
        batch = []
        for item in results:
            url = str(item.get("url") or "").strip()
            if not url:
                continue
            m = COURSE_SLUG_RE.search(url)
            if not m:
                continue
            slug = m.group(1).strip("/")
            dept = infer_dept(slug, item.get("departments"))
            cnum = str(item.get("readable_id") or "").strip()
            title = " ".join(str(item.get("title") or slug).split())
            course_url = url if url.startswith("http") else f"https://ocw.mit.edu{url}"
            if not course_url.endswith("/"):
                course_url += "/"
            local_dir = str(OCW_ROOT / dept / slug)
            batch.append((slug, dept, cnum, title, course_url, local_dir, time.time()))
        if batch:
            conn.executemany(
                """
                INSERT OR IGNORE INTO ocw_courses
                (slug, dept, course_number, title, course_url, local_dir, status, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)
                """,
                batch,
            )
            conn.commit()
            total_seen += len(batch)
        if page % 5 == 0 or not data.get("next"):
            print(f"[{ts()}] [Catalog API] Page {page}: discovered {total_seen:,d} MIT OCW courses so far...", flush=True)
        next_url = data.get("next")
        time.sleep(0.15)
    return total_seen


def discover_via_sitemap(conn: sqlite3.Connection) -> int:
    """Fallback catalog discovery via official https://ocw.mit.edu/sitemap.xml."""
    print(f"[{ts()}] [Sitemap Fallback] Reading https://ocw.mit.edu/sitemap.xml ...", flush=True)
    added = 0
    try:
        xml_bytes = _http_get_bytes("https://ocw.mit.edu/sitemap.xml", timeout=45)
        root = ET.fromstring(xml_bytes)
        locs = [el.text.strip() for el in root.iter() if el.tag.endswith("loc") and el.text]
        slugs = set()
        for loc in locs:
            m = COURSE_SLUG_RE.search(loc)
            if m:
                slugs.add(m.group(1).strip("/"))
        batch = []
        for slug in sorted(slugs):
            dept = infer_dept(slug)
            course_url = f"https://ocw.mit.edu/courses/{slug}/"
            batch.append((slug, dept, "", slug.replace("-", " "), course_url, str(OCW_ROOT / dept / slug), time.time()))
        if batch:
            conn.executemany(
                """
                INSERT OR IGNORE INTO ocw_courses
                (slug, dept, course_number, title, course_url, local_dir, status, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)
                """,
                batch,
            )
            conn.commit()
            added = len(batch)
        print(f"[{ts()}] [Sitemap Fallback] Recorded {added:,d} unique MIT OCW course slugs.", flush=True)
    except Exception as exc:
        print(f"[{ts()}] [WARN] Sitemap fallback failed: {exc}", flush=True)
    return added


def _safe_extract_no_video(zip_path: Path, dest_dir: Path) -> tuple[int, int]:
    """Extract course ZIP safely (zip-slip protected) while strictly omitting any video/audio files."""
    dest_dir.mkdir(parents=True, exist_ok=True)
    dest_resolved = dest_dir.resolve()
    files_ok = 0
    bytes_ok = 0
    with zipfile.ZipFile(zip_path, "r") as zf:
        for info in zf.infolist():
            if info.is_dir():
                continue
            ext = Path(info.filename).suffix.lower()
            if ext in VIDEO_AUDIO_EXTS:
                continue
            target = (dest_dir / info.filename).resolve()
            if dest_resolved not in target.parents and target != dest_resolved:
                continue  # Zip-slip guard
            target.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(info, "r") as src_f, open(target, "wb") as dst_f:
                shutil.copyfileobj(src_f, dst_f)
            files_ok += 1
            bytes_ok += info.file_size
    return files_ok, bytes_ok


def _download_one_course(row: tuple[str, str, str, float]) -> tuple[str, str, str, int, int, str]:
    slug, course_url, local_dir_str, delay_s = row
    if _STOP:
        return (slug, "", "pending", 0, 0, "")
    dest_dir = Path(local_dir_str)
    marker = dest_dir / ".ocw_extracted_ok"
    if marker.exists():
        return (slug, "", "done", 0, 0, "")

    dl_page_url = course_url.rstrip("/") + "/download/"
    zip_candidates = []
    try:
        html = _http_get_bytes(dl_page_url, timeout=30).decode("utf-8", errors="ignore")
        zip_candidates.append(parse_zip_url_from_download_html(html, course_url, slug))
    except Exception:
        pass
    fallback_zip = f"https://ocw.mit.edu/courses/{slug}/{slug}.zip"
    if fallback_zip not in zip_candidates:
        zip_candidates.append(fallback_zip)

    tmp_zip = TMP_DIR / f"{slug}.zip.part"
    final_zip = TMP_DIR / f"{slug}.zip"
    last_err = ""

    for zurl in zip_candidates:
        for attempt in range(2):
            if _STOP:
                tmp_zip.unlink(missing_ok=True)
                return (slug, zurl, "pending", 0, 0, "")
            try:
                req = urllib.request.Request(zurl, headers={"User-Agent": UA})
                with urllib.request.urlopen(req, timeout=180) as resp, open(tmp_zip, "wb") as out_f:
                    shutil.copyfileobj(resp, out_f)
                if tmp_zip.stat().st_size > 2048 and zipfile.is_zipfile(tmp_zip):
                    tmp_zip.replace(final_zip)
                    files_ok, bytes_ok = _safe_extract_no_video(final_zip, dest_dir)
                    marker.write_text(f"{zurl}\nfiles={files_ok}\nbytes={bytes_ok}\n", encoding="utf-8")
                    if not KEEP_ZIPS:
                        final_zip.unlink(missing_ok=True)
                    if delay_s > 0:
                        time.sleep(delay_s)
                    return (slug, zurl, "done", files_ok, bytes_ok, "")
                last_err = f"Invalid or tiny zip ({tmp_zip.stat().st_size} B)"
            except Exception as exc:
                last_err = str(exc)[:220]
                time.sleep(1.5 * (attempt + 1))
            finally:
                tmp_zip.unlink(missing_ok=True)

    return (slug, zip_candidates[0] if zip_candidates else "", "failed", 0, 0, last_err)


def main() -> None:
    signal.signal(signal.SIGINT, _on_signal)
    signal.signal(signal.SIGTERM, _on_signal)

    ap = argparse.ArgumentParser(description="Polite, resumable MIT OpenCourseWare full-catalog downloader (no video)")
    ap.add_argument("--catalog-only", action="store_true", help="Only build/refresh SQLite course catalog")
    ap.add_argument("--retry-failed", action="store_true", help="Reset previously failed courses back to pending")
    ap.add_argument("--depts", default=DEFAULT_DEPTS, help="Space-separated dept filter (empty = ALL MIT OCW courses)")
    ap.add_argument("--workers", type=int, default=DEFAULT_WORKERS)
    ap.add_argument("--delay", type=float, default=DEFAULT_DELAY)
    ap.add_argument("--max-courses", type=int, default=0, help="Optional cap for testing (0 = unlimited)")
    args = ap.parse_args()

    conn = init_db()
    existing_cnt = conn.execute("SELECT COUNT(*) FROM ocw_courses").fetchone()[0]
    if existing_cnt < 100 or args.catalog_only:
        seen = discover_via_learn_api(conn)
        if seen < 100:
            discover_via_sitemap(conn)

    if args.retry_failed:
        conn.execute("UPDATE ocw_courses SET status = 'pending', error_msg = '' WHERE status = 'failed'")
        conn.commit()

    total_cat = conn.execute("SELECT COUNT(*) FROM ocw_courses").fetchone()[0]
    done_cat = conn.execute("SELECT COUNT(*) FROM ocw_courses WHERE status = 'done'").fetchone()[0]
    print(f"[{ts()}] MIT OCW Catalog: {total_cat:,d} total courses | {done_cat:,d} already downloaded & extracted", flush=True)

    if args.catalog_only:
        conn.close()
        return

    dept_list = [d.strip().upper() for d in args.depts.split() if d.strip()]
    if dept_list:
        placeholders = ",".join("?" for _ in dept_list)
        pending = conn.execute(
            f"SELECT slug, course_url, local_dir FROM ocw_courses WHERE status = 'pending' AND UPPER(dept) IN ({placeholders}) ORDER BY dept, slug",
            dept_list,
        ).fetchall()
        print(f"[{ts()}] Department filter active ({dept_list}): {len(pending):,d} pending courses.", flush=True)
    else:
        pending = conn.execute(
            "SELECT slug, course_url, local_dir FROM ocw_courses WHERE status = 'pending' ORDER BY dept, slug"
        ).fetchall()
        print(f"[{ts()}] Full MIT OCW Catalog (Option 2 — ALL courses, NO video): {len(pending):,d} pending courses.", flush=True)

    if args.max_courses > 0:
        pending = pending[: args.max_courses]
    if not pending:
        print(f"[{ts()}] All requested MIT OCW courses are already archived in {OCW_ROOT}!", flush=True)
        conn.close()
        return

    work = [(slug, url, ldir, args.delay) for slug, url, ldir in pending]
    t0 = time.time()
    ok_now = 0
    fail_now = 0
    bytes_now = 0
    batch = []

    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.workers)) as ex:
        for idx, (slug, zurl, status, f_cnt, b_cnt, err) in enumerate(ex.map(_download_one_course, work), 1):
            if status == "done":
                ok_now += 1
                bytes_now += b_cnt
            elif status == "failed":
                fail_now += 1
            batch.append((zurl, f_cnt, b_cnt, status, err, time.time(), slug))
            if len(batch) >= 20:
                conn.executemany(
                    "UPDATE ocw_courses SET zip_url=?, files_extracted=?, bytes_extracted=?, status=?, error_msg=?, updated_at=? WHERE slug=?",
                    batch,
                )
                conn.commit()
                batch.clear()
            if idx % 25 == 0 or idx == len(work):
                gb = bytes_now / (1024 ** 3)
                elapsed_m = (time.time() - t0) / 60.0
                print(
                    f"[{ts()}] MIT OCW progress: {idx:,d}/{len(work):,d} | ok={ok_now:,d} | failed={fail_now:,d} | "
                    f"extracted={gb:.2f} GB | elapsed={elapsed_m:.1f} min",
                    flush=True,
                )
    if batch:
        conn.executemany(
            "UPDATE ocw_courses SET zip_url=?, files_extracted=?, bytes_extracted=?, status=?, error_msg=?, updated_at=? WHERE slug=?",
            batch,
        )
        conn.commit()

    conn.close()
    print(
        f"[{ts()}] >>> MIT OCW harvest finished: +{ok_now:,d} courses extracted ({bytes_now / (1024**3):.2f} GB, 0 video files) -> {OCW_ROOT}",
        flush=True,
    )


if __name__ == "__main__":
    main()
