#!/usr/bin/env python3
"""
Optional legal Open-Access STEM Monograph Harvester via the official OAPEN / DOAB REST API.
Queries peer-reviewed CC-licensed books in Mathematics, Physics, Machine Learning, and CS,
saving PDFs directly into $BOOKS_OPEN_ACCESS_DIR/05_oapen_doab_stem/.
"""
import argparse
import json
import os
import re
import shutil
import urllib.parse
import urllib.request
from pathlib import Path

BOOKS_DIR = Path(os.environ.get("BOOKS_DIR", "/mnt/lab-hdd/lab-data/books"))
OUT_DIR = BOOKS_DIR / "open_access/05_oapen_doab_stem"

QUERIES = [
    "mathematics",
    "algebraic geometry",
    "quantum mechanics",
    "machine learning",
    "functional analysis",
    "differential geometry",
    "topology",
    "optimization",
]


def safe_name(text: str, max_len: int = 90) -> str:
    clean = re.sub(r"[^A-Za-z0-9._-]+", "_", text).strip("_")
    return clean[:max_len] or "oapen_book"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--max-books", type=int, default=int(os.environ.get("OAPEN_MAX_BOOKS", "150")))
    args = ap.parse_args()

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    per_q = max(10, args.max_books // len(QUERIES))
    downloaded = 0
    seen_handles = set()

    for q in QUERIES:
        if downloaded >= args.max_books:
            break
        api_url = (
            "https://library.oapen.org/rest/search?"
            + urllib.parse.urlencode({"query": f'dc.subject:"{q}" AND dc.language.iso:eng', "expand": "bitstreams", "limit": per_q})
        )
        try:
            req = urllib.request.Request(api_url, headers={"Accept": "application/json", "User-Agent": "OffGridResearchLab/1.0"})
            with urllib.request.urlopen(req, timeout=30) as resp:
                items = json.loads(resp.read().decode("utf-8", errors="ignore"))
        except Exception as exc:
            print(f"    [WARN] OAPEN query '{q}' skipped: {exc}", flush=True)
            continue

        for item in items:
            if downloaded >= args.max_books:
                break
            handle = str(item.get("handle") or item.get("uuid") or "")
            if not handle or handle in seen_handles:
                continue
            seen_handles.add(handle)
            title = str(item.get("name") or handle)
            pdf_bs = None
            for bs in item.get("bitstreams") or []:
                if str(bs.get("mimeType", "")).lower() == "application/pdf" and str(bs.get("bundleName", "")).upper() == "ORIGINAL":
                    pdf_bs = bs
                    break
            if not pdf_bs or not pdf_bs.get("retrieveLink"):
                continue
            dest = OUT_DIR / f"{safe_name(title)}.pdf"
            if dest.exists() and dest.stat().st_size > 32768:
                downloaded += 1
                continue
            dl_url = "https://library.oapen.org" + str(pdf_bs["retrieveLink"])
            tmp = dest.with_suffix(".pdf.part")
            try:
                req = urllib.request.Request(dl_url, headers={"User-Agent": "OffGridResearchLab/1.0"})
                with urllib.request.urlopen(req, timeout=90) as r, open(tmp, "wb") as f:
                    shutil.copyfileobj(r, f)
                if tmp.stat().st_size > 32768:
                    tmp.replace(dest)
                    downloaded += 1
                    print(f"    [{downloaded}/{args.max_books}] Saved OAPEN OA book: {dest.name}", flush=True)
                else:
                    tmp.unlink(missing_ok=True)
            except Exception:
                tmp.unlink(missing_ok=True)

    print(f">>> OAPEN/DOAB STEM OA harvest complete: {downloaded} books in {OUT_DIR}", flush=True)


if __name__ == "__main__":
    main()
