#!/usr/bin/env python3
"""
Resumable Full-History NeurIPS (1987-2026) & ICLR (2013-2026) Offline Conference Harvester.
Stores SQLite WAL manifest, peer reviews, camera-ready PDFs, and capped shallow GitHub clones on 12 TB HDD.

Sources:
  1. OpenReview API v1 & v2: ICLR 2017-2026 + NeurIPS 2021-2026 (+ best-effort ICLR 2013-2014).
  2. Official NeurIPS Proceedings (https://proceedings.neurips.cc): NeurIPS 1987-2020 (34 volumes, ~11,578 papers).
  3. Official DBLP ICLR Proceedings API/XML + arXiv PDF/abstract bridge: ICLR 2013-2016 (fills OpenReview's 2015-2016 gap).
"""
import argparse
import concurrent.futures
import json
import os
import re
import shutil
import sqlite3
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from html import unescape
from pathlib import Path

import openreview

CONFERENCES_DIR = Path(os.environ.get("CONFERENCES_DIR", "/mnt/lab-hdd/lab-data/conferences"))
DB_PATH = CONFERENCES_DIR / "manifest.sqlite"
PDF_ROOT = CONFERENCES_DIR / "pdfs"
REPO_ROOT = CONFERENCES_DIR / "repos"
META_ROOT = CONFERENCES_DIR / "metadata"

FULL_HISTORY = os.environ.get("CONF_FULL_HISTORY", "1") == "1"
GITHUB_TOKEN = os.environ.get("GITHUB_TOKEN", "").strip()
MAX_REPO_MB = int(os.environ.get("CONF_MAX_REPO_MB", "250"))
PDF_WORKERS = int(os.environ.get("CONF_PDF_WORKERS", "10"))
META_WORKERS = int(os.environ.get("CONF_META_WORKERS", "10"))
CLONE_WORKERS = int(os.environ.get("CONF_CLONE_WORKERS", "6"))
UA = "OffGridResearchLab/1.0 (Personal Academic Archive)"

# OpenReview Venues: (api_version, venue_label, year, openreview_group_id, historical_flag)
OPENREVIEW_VENUES = [
    # --- Historical OpenReview Venues (pre-2022) ---
    ("v1", "ICLR", 2013, "ICLR.cc/2013/conference", True),
    ("v1", "ICLR", 2014, "ICLR.cc/2014/conference", True),
    ("v1", "ICLR", 2017, "ICLR.cc/2017/conference", True),
    ("v1", "ICLR", 2018, "ICLR.cc/2018/Conference", True),
    ("v1", "ICLR", 2019, "ICLR.cc/2019/Conference", True),
    ("v1", "ICLR", 2020, "ICLR.cc/2020/Conference", True),
    ("v1", "ICLR", 2021, "ICLR.cc/2021/Conference", True),
    ("v1", "NeurIPS", 2021, "NeurIPS.cc/2021/Conference", True),
    ("v1", "NeurIPS-DB", 2021, "NeurIPS.cc/2021/Track/Datasets_and_Benchmarks", True),
    # --- Modern 5-Year Core (2022-2026) ---
    ("v1", "ICLR", 2022, "ICLR.cc/2022/Conference", False),
    ("v1", "ICLR", 2023, "ICLR.cc/2023/Conference", False),
    ("v2", "ICLR", 2024, "ICLR.cc/2024/Conference", False),
    ("v2", "ICLR", 2025, "ICLR.cc/2025/Conference", False),
    ("v2", "ICLR", 2026, "ICLR.cc/2026/Conference", False),
    ("v1", "NeurIPS", 2022, "NeurIPS.cc/2022/Conference", False),
    ("v2", "NeurIPS", 2023, "NeurIPS.cc/2023/Conference", False),
    ("v2", "NeurIPS", 2024, "NeurIPS.cc/2024/Conference", False),
    ("v2", "NeurIPS", 2025, "NeurIPS.cc/2025/Conference", False),
    ("v2", "NeurIPS", 2026, "NeurIPS.cc/2026/Conference", False),
    ("v1", "NeurIPS-DB", 2022, "NeurIPS.cc/2022/Track/Datasets_and_Benchmarks", False),
    ("v2", "NeurIPS-DB", 2023, "NeurIPS.cc/2023/Track/Datasets_and_Benchmarks", False),
    ("v2", "NeurIPS-DB", 2024, "NeurIPS.cc/2024/Datasets_and_Benchmarks_Track", False),
    ("v2", "NeurIPS-DB", 2025, "NeurIPS.cc/2025/Datasets_and_Benchmarks_Track", False),
    ("v2", "NeurIPS-ED", 2026, "NeurIPS.cc/2026/Evaluations_and_Datasets_Track", False),
    ("v2", "NeurIPS-DB", 2026, "NeurIPS.cc/2026/Datasets_and_Benchmarks_Track", False),
    ("v2", "NeurIPS-Pos", 2025, "NeurIPS.cc/2025/Position_Paper_Track", False),
    ("v2", "NeurIPS-Pos", 2026, "NeurIPS.cc/2026/Position_Paper_Track", False),
]

GH_RE = re.compile(r"https?://(?:www\.)?github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)")
HF_RE = re.compile(r"https?://(?:www\.)?huggingface\.co/(?:datasets/)?([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)")
NEURIPS_HASH_RE = re.compile(r'href="(/paper(?:_files/paper)?/(\d{4})/hash/([0-9a-f]{16,64})-Abstract\.html)"')
ARXIV_ID_RE = re.compile(r"arxiv\.org/(?:abs|pdf)/([A-Za-z0-9._/-]+?)(?:\.pdf)?(?:[#?].*)?$", re.IGNORECASE)


def init_db() -> sqlite3.Connection:
    for d in (CONFERENCES_DIR, PDF_ROOT, REPO_ROOT, META_ROOT):
        d.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(DB_PATH), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS papers (
            forum_id TEXT PRIMARY KEY,
            venue TEXT NOT NULL,
            year INTEGER NOT NULL,
            group_id TEXT NOT NULL,
            decision TEXT,
            title TEXT,
            authors_json TEXT,
            abstract TEXT,
            tldr TEXT,
            keywords_json TEXT,
            reviews_summary TEXT,
            pdf_url TEXT,
            pdf_path TEXT,
            pdf_downloaded INTEGER DEFAULT 0,
            github_urls_json TEXT,
            hf_urls_json TEXT
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS repos (
            repo_slug TEXT PRIMARY KEY,
            clone_url TEXT NOT NULL,
            local_path TEXT,
            size_kb INTEGER,
            status TEXT DEFAULT 'pending',
            error_msg TEXT
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_papers_venue_yr ON papers(venue, year);")
    conn.commit()
    return conn


def _strip_tags(html_frag: str) -> str:
    txt = re.sub(r"<(script|style)[^>]*>.*?</\1>", " ", html_frag, flags=re.S | re.I)
    txt = re.sub(r"<[^>]+>", " ", txt)
    return " ".join(unescape(txt).split())


def _http_get(url: str, timeout: int = 40) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read().decode("utf-8", errors="ignore")


def get_val(content: dict, key: str, default=""):
    val = content.get(key, default)
    if isinstance(val, dict) and "value" in val:
        return val["value"]
    return val if val is not None else default


def is_accepted(venue_str: str, decision_str: str) -> bool:
    combined = f"{venue_str} {decision_str}".lower()
    if any(bad in combined for bad in ("submitted to", "withdrawn", "desk reject", "reject", "invite to workshop")):
        return False
    return any(ok in combined for ok in ("accept", "oral", "spotlight", "poster", "notable", "iclr ", "neurips ", "conference track"))


def clean_github_slug(owner: str, repo: str) -> str | None:
    repo = re.sub(r"(\.git|[.,;:)\]}\"']+$)", "", repo)
    if owner.lower() in {"sponsors", "features", "topics", "orgs", "settings", "about"}:
        return None
    if not owner or not repo or len(repo) < 2:
        return None
    return f"{owner}/{repo}"


def extract_urls(blob: str) -> tuple[list[str], list[str]]:
    gh_slugs = []
    for owner, repo in GH_RE.findall(blob):
        slug = clean_github_slug(owner, repo)
        if slug and slug not in gh_slugs:
            gh_slugs.append(slug)
    hf_urls = sorted(set(HF_RE.findall(blob)))
    return gh_slugs, hf_urls


def normalize_title(t: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", (t or "").lower())


def parse_neurips_abstract_html(html: str, year: int, paper_hash: str) -> dict:
    """Parse title, authors, abstract, pdf_url, and GitHub/HF links from proceedings.neurips.cc Abstract HTML."""
    # Prefer standard <meta name="citation_*"> tags (present across all 1987-2020 NeurIPS volumes!)
    m_title = re.search(r'<meta\s+name="citation_title"\s+content="([^"]+)"', html, re.I)
    if m_title:
        title = " ".join(unescape(m_title.group(1)).split())
    else:
        m_h4 = re.search(r"<h4[^>]*>(.*?)</h4>", html, re.S | re.I)
        title = _strip_tags(m_h4.group(1)) if m_h4 else f"NeurIPS {year} Paper {paper_hash[:10]}"

    authors = [
        " ".join(unescape(a).split())
        for a in re.findall(r'<meta\s+name="citation_author"\s+content="([^"]+)"', html, re.I)
    ]

    # Abstract usually follows <h4>Abstract</h4><p>...</p>
    abstract = ""
    m_abs = re.search(r"<h4[^>]*>\s*Abstract\s*</h4>\s*(?:<p[^>]*>)?(.*?)(?:</p>|</div>|<h4|</body>|$)", html, re.S | re.I)
    if m_abs:
        abstract = _strip_tags(m_abs.group(1))

    m_pdf = re.search(r'<meta\s+name="citation_pdf_url"\s+content="([^"]+)"', html, re.I)
    if m_pdf:
        pdf_url = unescape(m_pdf.group(1)).strip()
    else:
        pdf_url = f"https://proceedings.neurips.cc/paper_files/paper/{year}/file/{paper_hash}-Paper.pdf"

    gh_slugs, hf_urls = extract_urls(abstract + "\n" + html)
    return {
        "forum_id": f"neurips_{year}_{paper_hash}",
        "title": title,
        "authors": authors,
        "abstract": abstract,
        "pdf_url": pdf_url,
        "github_urls": gh_slugs,
        "hf_urls": hf_urls,
    }


def harvest_neurips_proceedings_1987_2020(conn: sqlite3.Connection, year_start: int = 1987, year_end: int = 2020) -> None:
    """Harvest ALL official NeurIPS proceedings from 1987 to 2020 (~11,578 papers) via proceedings.neurips.cc."""
    print(f"==> [Historical NeurIPS] Harvesting proceedings.neurips.cc ({year_start}-{year_end}, {META_WORKERS} metadata workers)...", flush=True)
    existing_ids = {r[0] for r in conn.execute("SELECT forum_id FROM papers WHERE venue = 'NeurIPS'")}

    for year in range(year_start, year_end + 1):
        toc_html = ""
        for toc_url in (
            f"https://proceedings.neurips.cc/paper_files/paper/{year}",
            f"https://proceedings.neurips.cc/paper/{year}",
        ):
            try:
                toc_html = _http_get(toc_url, timeout=45)
                if "Abstract.html" in toc_html:
                    break
            except Exception:
                continue

        if not toc_html:
            print(f"    [WARN] Could not load NeurIPS {year} TOC.", flush=True)
            continue

        seen_hashes = []
        hash_to_rel = {}
        for rel_href, _yr, phash in NEURIPS_HASH_RE.findall(toc_html):
            if phash not in hash_to_rel:
                hash_to_rel[phash] = rel_href
                seen_hashes.append(phash)

        pending_hashes = [h for h in seen_hashes if f"neurips_{year}_{h}" not in existing_ids]
        if not pending_hashes:
            print(f"    NeurIPS {year}: all {len(seen_hashes):,d} papers already in manifest (skipped).", flush=True)
            continue

        def _fetch_one(phash: str) -> dict:
            abs_url = urllib.parse.urljoin("https://proceedings.neurips.cc", hash_to_rel[phash])
            for attempt in range(2):
                try:
                    html = _http_get(abs_url, timeout=30)
                    return parse_neurips_abstract_html(html, year, phash)
                except Exception:
                    time.sleep(0.5 * (attempt + 1))
            return {
                "forum_id": f"neurips_{year}_{phash}",
                "title": f"NeurIPS {year} Paper {phash[:10]}",
                "authors": [],
                "abstract": "",
                "pdf_url": f"https://proceedings.neurips.cc/paper_files/paper/{year}/file/{phash}-Paper.pdf",
                "github_urls": [],
                "hf_urls": [],
            }

        added = 0
        with concurrent.futures.ThreadPoolExecutor(max_workers=META_WORKERS) as ex:
            for meta in ex.map(_fetch_one, pending_hashes):
                fid = meta["forum_id"]
                pdf_path = PDF_ROOT / f"NeurIPS_{year}" / f"{fid}.pdf"
                conn.execute(
                    """
                    INSERT OR IGNORE INTO papers (
                        forum_id, venue, year, group_id, decision, title, authors_json,
                        abstract, tldr, keywords_json, reviews_summary, pdf_url, pdf_path,
                        github_urls_json, hf_urls_json
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        fid,
                        "NeurIPS",
                        year,
                        f"proceedings.neurips.cc/{year}",
                        f"NeurIPS {year} Proceedings",
                        meta["title"],
                        json.dumps(meta["authors"]),
                        meta["abstract"],
                        "",
                        "[]",
                        "",
                        meta["pdf_url"],
                        str(pdf_path),
                        json.dumps(meta["github_urls"]),
                        json.dumps(meta["hf_urls"]),
                    ),
                )
                for slug in meta["github_urls"]:
                    safe_dir = REPO_ROOT / slug.replace("/", "__")
                    conn.execute(
                        "INSERT OR IGNORE INTO repos (repo_slug, clone_url, local_path, status) VALUES (?, ?, ?, 'pending')",
                        (slug, f"https://github.com/{slug}.git", str(safe_dir)),
                    )
                existing_ids.add(fid)
                added += 1
        conn.commit()
        print(f"    -> Recorded +{added:,d} papers for NeurIPS {year} (volume total: {len(seen_hashes):,d}).", flush=True)


def parse_dblp_iclr_json(payload: dict, year: int) -> list[dict]:
    """Parse DBLP JSON search hits for historical ICLR (2013-2016) proceedings."""
    hits = ((payload.get("result") or {}).get("hits") or {}).get("hit") or []
    out = []
    for h in hits:
        info = h.get("info") or {}
        if str(info.get("year", "")).strip() != str(year):
            continue
        title = " ".join(str(info.get("title") or "").rstrip(".").split())
        if not title or title.lower().startswith(("iclr ", "international conference on learning representations")):
            continue
        auth_blk = (info.get("authors") or {}).get("author") or []
        if isinstance(auth_blk, dict):
            auth_blk = [auth_blk]
        authors = [str(a.get("text") if isinstance(a, dict) else a).strip() for a in auth_blk if a]

        ee_val = info.get("ee") or ""
        ee_list = ee_val if isinstance(ee_val, list) else ([ee_val] if ee_val else [])
        pdf_url = ""
        arxiv_id = ""
        for ee in ee_list:
            ee_s = str(ee).strip()
            m_ax = ARXIV_ID_RE.search(ee_s)
            if m_ax:
                arxiv_id = re.sub(r"v\d+$", "", m_ax.group(1).strip("/"))
                pdf_url = f"https://export.arxiv.org/pdf/{arxiv_id}.pdf"
                break
            if "openreview.net/forum?id=" in ee_s:
                oid = ee_s.split("id=", 1)[1].split("&", 1)[0]
                pdf_url = f"https://openreview.net/pdf?id={oid}"
                break
            if ee_s.lower().endswith(".pdf"):
                pdf_url = ee_s
                break

        key = str(info.get("key") or f"iclr_{year}_{normalize_title(title)[:24]}").replace("/", "_")
        out.append({
            "forum_id": f"dblp_{key}",
            "title": title,
            "authors": authors,
            "arxiv_id": arxiv_id,
            "pdf_url": pdf_url,
        })
    return out


def _enrich_arxiv_abstracts(arxiv_ids: list[str]) -> dict[str, str]:
    """Batch-fetch abstracts from export.arxiv.org for historical ICLR 2013-2016 arXiv entries."""
    out: dict[str, str] = {}
    unique_ids = sorted(set(a for a in arxiv_ids if a))
    for i in range(0, len(unique_ids), 40):
        chunk = unique_ids[i : i + 40]
        url = f"http://export.arxiv.org/api/query?id_list={','.join(chunk)}&max_results={len(chunk)}"
        try:
            xml_str = _http_get(url, timeout=30)
            root = ET.fromstring(xml_str)
            ns = {"a": "http://www.w3.org/2005/Atom"}
            for entry in root.findall("a:entry", ns):
                id_el = entry.find("a:id", ns)
                sum_el = entry.find("a:summary", ns)
                if id_el is not None and sum_el is not None and id_el.text and sum_el.text:
                    m = ARXIV_ID_RE.search(id_el.text.strip())
                    if m:
                        cid = re.sub(r"v\d+$", "", m.group(1).strip("/"))
                        out[cid] = " ".join(sum_el.text.split())
        except Exception:
            pass
        time.sleep(1.5)
    return out


def harvest_iclr_historical_dblp_2013_2016(conn: sqlite3.Connection) -> None:
    """Harvest official ICLR 2013-2016 papers via DBLP API (bridging ICLR 2015-2016 absent from OpenReview)."""
    print("==> [Historical ICLR 2013-2016] Querying official DBLP proceedings + arXiv abstract enrichment...", flush=True)
    existing_titles = {
        (yr, normalize_title(t))
        for yr, t in conn.execute("SELECT year, title FROM papers WHERE venue = 'ICLR' AND year <= 2016")
    }

    for year in (2013, 2014, 2015, 2016):
        q = urllib.parse.urlencode({"q": f"stream:streams/conf/iclr: year:{year}:", "format": "json", "h": "1000"})
        api_url = f"https://dblp.org/search/publ/api?{q}"
        try:
            payload = json.loads(_http_get(api_url, timeout=40))
            entries = parse_dblp_iclr_json(payload, year)
        except Exception as exc:
            print(f"    [WARN] DBLP API failed for ICLR {year}: {exc}", flush=True)
            continue

        new_entries = [e for e in entries if (year, normalize_title(e["title"])) not in existing_titles]
        if not new_entries:
            print(f"    ICLR {year}: all {len(entries)} DBLP entries already recorded (skipped).", flush=True)
            continue

        abstracts = _enrich_arxiv_abstracts([e["arxiv_id"] for e in new_entries if e["arxiv_id"]])
        added = 0
        for e in new_entries:
            abs_txt = abstracts.get(e["arxiv_id"], "")
            gh_slugs, hf_urls = extract_urls(abs_txt)
            pdf_path = PDF_ROOT / f"ICLR_{year}" / f"{e['forum_id']}.pdf"
            conn.execute(
                """
                INSERT OR IGNORE INTO papers (
                    forum_id, venue, year, group_id, decision, title, authors_json,
                    abstract, tldr, keywords_json, reviews_summary, pdf_url, pdf_path,
                    github_urls_json, hf_urls_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    e["forum_id"],
                    "ICLR",
                    year,
                    f"dblp.org/conf/iclr/{year}",
                    f"ICLR {year} Proceedings (DBLP)",
                    e["title"],
                    json.dumps(e["authors"]),
                    abs_txt,
                    "",
                    "[]",
                    "",
                    e["pdf_url"],
                    str(pdf_path),
                    json.dumps(gh_slugs),
                    json.dumps(hf_urls),
                ),
            )
            for slug in gh_slugs:
                safe_dir = REPO_ROOT / slug.replace("/", "__")
                conn.execute(
                    "INSERT OR IGNORE INTO repos (repo_slug, clone_url, local_path, status) VALUES (?, ?, ?, 'pending')",
                    (slug, f"https://github.com/{slug}.git", str(safe_dir)),
                )
            existing_titles.add((year, normalize_title(e["title"])))
            added += 1
        conn.commit()
        print(f"    -> Recorded +{added} papers for ICLR {year} via DBLP (with {len(abstracts)} arXiv abstracts).", flush=True)


def harvest_openreview_metadata(conn: sqlite3.Connection) -> None:
    or_user = os.environ.get("OPENREVIEW_USERNAME", "").strip() or None
    or_pass = os.environ.get("OPENREVIEW_PASSWORD", "").strip() or None
    if or_user and or_pass:
        print("==> [OpenReview] Using authenticated OpenReview credentials (enables NeurIPS 2026).", flush=True)
        client_v1 = openreview.Client(baseurl="https://api.openreview.net", username=or_user, password=or_pass)
        client_v2 = openreview.api.OpenReviewClient(baseurl="https://api2.openreview.net", username=or_user, password=or_pass)
    else:
        print("==> [OpenReview] Anonymous mode (set OPENREVIEW_USERNAME & OPENREVIEW_PASSWORD for gated NeurIPS 2026).", flush=True)
        client_v1 = openreview.Client(baseurl="https://api.openreview.net")
        client_v2 = openreview.api.OpenReviewClient(baseurl="https://api2.openreview.net")

    for api_ver, venue, year, group_id, is_hist in OPENREVIEW_VENUES:
        if is_hist and not FULL_HISTORY:
            continue
        venue_slug = f"{venue}_{year}"
        print(f"==> [OpenReview Metadata] Querying {venue_slug} ({group_id}, API {api_ver})...", flush=True)
        notes = []
        try:
            if api_ver == "v2":
                notes = list(client_v2.get_all_notes(content={"venueid": group_id}, details="directReplies"))
                if not notes:
                    notes = list(client_v2.get_all_notes(invitation=f"{group_id}/-/Submission", details="directReplies"))
            else:
                for inv_suffix in ("/-/Blind_Submission", "/-/Submission", "/-/submission"):
                    try:
                        notes = list(client_v1.get_all_notes(invitation=f"{group_id}{inv_suffix}", details="directReplies"))
                        if notes:
                            break
                    except Exception:
                        continue
        except Exception as exc:
            print(f"    [WARN] Skipping {group_id}: {exc}", flush=True)
            continue

        accepted_count = 0
        for note in notes:
            content = note.content or {}
            venue_field = str(get_val(content, "venue", ""))
            replies = (note.details or {}).get("directReplies", []) or []

            decision_text = venue_field
            review_snippets = []
            text_for_links = [
                str(get_val(content, "abstract", "")),
                str(get_val(content, "code", "")),
                str(get_val(content, "code_of_ethics", "")),
                str(get_val(content, "supplementary_material", "")),
                str(get_val(content, "TL;DR", "") or get_val(content, "TLDR", "")),
                json.dumps(content, ensure_ascii=False),
            ]

            for rep in replies:
                rc = rep.get("content", {}) or {}
                inv = " ".join(rep.get("invitations", []) or [rep.get("invitation", "")])
                if "Decision" in inv or "Acceptance_Decision" in inv or "decision" in inv.lower():
                    dec = str(get_val(rc, "decision", "") or get_val(rc, "recommendation", ""))
                    if dec:
                        decision_text = dec
                if any(k in inv for k in ("Official_Review", "Meta_Review", "Decision", "Rebuttal", "Review")):
                    summary = str(
                        get_val(rc, "summary", "")
                        or get_val(rc, "summary_of_the_paper", "")
                        or get_val(rc, "review", "")
                        or get_val(rc, "comment", "")
                    )
                    strengths = str(get_val(rc, "strengths", ""))
                    weaknesses = str(get_val(rc, "weaknesses", ""))
                    rating = str(get_val(rc, "rating", "") or get_val(rc, "recommendation", ""))
                    snippet = " ".join(x for x in (rating, summary[:500], strengths[:300], weaknesses[:300]) if x).strip()
                    if snippet:
                        review_snippets.append(snippet)
                    text_for_links.append(json.dumps(rc, ensure_ascii=False))

            if api_ver == "v1" and not is_accepted(venue_field, decision_text):
                continue
            if api_ver == "v2" and venue_field and not is_accepted(venue_field, decision_text):
                continue

            forum_id = note.forum or note.id
            title = " ".join(str(get_val(content, "title", "")).split())
            authors = get_val(content, "authors", [])
            if not isinstance(authors, list):
                authors = [str(authors)]
            abstract = " ".join(str(get_val(content, "abstract", "")).split())
            tldr = " ".join(str(get_val(content, "TL;DR", "") or get_val(content, "TLDR", "")).split())
            keywords = get_val(content, "keywords", [])
            if not isinstance(keywords, list):
                keywords = [str(keywords)]

            pdf_rel = str(get_val(content, "pdf", ""))
            if pdf_rel.startswith("/pdf"):
                pdf_url = f"https://openreview.net{pdf_rel}"
            elif pdf_rel.startswith("http"):
                pdf_url = pdf_rel
            else:
                pdf_url = f"https://openreview.net/pdf?id={forum_id}"

            pdf_path = PDF_ROOT / venue_slug / f"{forum_id}.pdf"
            gh_slugs, hf_urls = extract_urls("\n".join(text_for_links))

            conn.execute(
                """
                INSERT INTO papers (
                    forum_id, venue, year, group_id, decision, title, authors_json,
                    abstract, tldr, keywords_json, reviews_summary, pdf_url, pdf_path,
                    github_urls_json, hf_urls_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(forum_id) DO UPDATE SET
                    decision=excluded.decision,
                    reviews_summary=excluded.reviews_summary,
                    github_urls_json=excluded.github_urls_json,
                    hf_urls_json=excluded.hf_urls_json
                """,
                (
                    forum_id,
                    venue,
                    year,
                    group_id,
                    decision_text[:120],
                    title,
                    json.dumps(authors),
                    abstract,
                    tldr,
                    json.dumps(keywords),
                    "\n".join(review_snippets[:6])[:3500],
                    pdf_url,
                    str(pdf_path),
                    json.dumps(gh_slugs),
                    json.dumps(hf_urls),
                ),
            )

            for slug in gh_slugs:
                safe_dir = REPO_ROOT / slug.replace("/", "__")
                conn.execute(
                    """
                    INSERT OR IGNORE INTO repos (repo_slug, clone_url, local_path, status)
                    VALUES (?, ?, ?, 'pending')
                    """,
                    (slug, f"https://github.com/{slug}.git", str(safe_dir)),
                )
            accepted_count += 1

        conn.commit()
        print(f"    -> Recorded {accepted_count} accepted papers for {venue_slug}.", flush=True)


def _download_one_pdf(row: tuple[str, str, str]) -> tuple[str, int]:
    forum_id, url, dest_str = row
    dest = Path(dest_str)
    if dest.exists() and dest.stat().st_size > 4096:
        return (forum_id, 1)
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(".pdf.part")
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=60) as resp, open(tmp, "wb") as f:
                shutil.copyfileobj(resp, f)
            if tmp.stat().st_size > 4096:
                tmp.replace(dest)
                return (forum_id, 1)
        except Exception:
            time.sleep(1.5 * (attempt + 1))
    tmp.unlink(missing_ok=True)
    return (forum_id, 0)


def download_pdfs(conn: sqlite3.Connection) -> None:
    pending = conn.execute(
        "SELECT forum_id, pdf_url, pdf_path FROM papers WHERE pdf_downloaded = 0 AND pdf_url != '' ORDER BY year DESC"
    ).fetchall()
    print(f"==> [PDFs] Downloading {len(pending):,d} pending camera-ready PDFs with {PDF_WORKERS} workers...", flush=True)
    if not pending:
        return
    done = 0
    batch = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=PDF_WORKERS) as ex:
        for forum_id, ok in ex.map(_download_one_pdf, pending):
            if ok:
                batch.append((forum_id,))
            done += 1
            if len(batch) >= 100:
                conn.executemany("UPDATE papers SET pdf_downloaded = 1 WHERE forum_id = ?", batch)
                conn.commit()
                batch.clear()
            if done % 500 == 0 or done == len(pending):
                print(f"    PDF progress: {done:,d}/{len(pending):,d}", flush=True)
    if batch:
        conn.executemany("UPDATE papers SET pdf_downloaded = 1 WHERE forum_id = ?", batch)
        conn.commit()


def _check_github_size_kb(slug: str) -> int | None:
    if not GITHUB_TOKEN:
        return None
    url = f"https://api.github.com/repos/{slug}"
    req = urllib.request.Request(
        url,
        headers={
            "Accept": "application/vnd.github+json",
            "Authorization": f"Bearer {GITHUB_TOKEN}",
            "User-Agent": UA,
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            data = json.loads(resp.read().decode("utf-8", errors="ignore"))
            return int(data.get("size", 0))
    except urllib.error.HTTPError as e:
        if e.code in (404, 451):
            return -1
        return None
    except Exception:
        return None


def _clone_one_repo(row: tuple[str, str, str]) -> tuple[str, str, int | None, str]:
    slug, clone_url, local_str = row
    dest = Path(local_str)
    if dest.exists() and any(dest.iterdir()):
        return (slug, "cloned", None, "")

    size_kb = _check_github_size_kb(slug)
    if size_kb == -1:
        return (slug, "dead_404", 0, "GitHub 404/unavailable")
    if size_kb is not None and size_kb > MAX_REPO_MB * 1024:
        return (slug, "skipped_large", size_kb, f"Exceeds {MAX_REPO_MB} MB cap ({size_kb // 1024} MB)")

    env = os.environ.copy()
    env["GIT_LFS_SKIP_SMUDGE"] = "1"
    env["GIT_TERMINAL_PROMPT"] = "0"
    try:
        res = subprocess.run(
            ["git", "clone", "--depth", "1", "--single-branch", "--no-tags", clone_url, str(dest)],
            env=env,
            capture_output=True,
            text=True,
            timeout=180,
        )
        if res.returncode != 0:
            shutil.rmtree(dest, ignore_errors=True)
            return (slug, "failed", size_kb, (res.stderr or "")[:240])
        du_out = subprocess.run(["du", "-sk", str(dest)], capture_output=True, text=True)
        actual_kb = int(du_out.stdout.split()[0]) if du_out.returncode == 0 else (size_kb or 0)
        if actual_kb > MAX_REPO_MB * 1024:
            shutil.rmtree(dest, ignore_errors=True)
            return (slug, "skipped_large", actual_kb, f"Pruned post-clone: {actual_kb // 1024} MB > {MAX_REPO_MB} MB")
        return (slug, "cloned", actual_kb, "")
    except Exception as exc:
        shutil.rmtree(dest, ignore_errors=True)
        return (slug, "failed", size_kb, str(exc)[:240])


def clone_repos(conn: sqlite3.Connection) -> None:
    pending = conn.execute(
        "SELECT repo_slug, clone_url, local_path FROM repos WHERE status = 'pending'"
    ).fetchall()
    print(f"==> [Repos] Shallow-cloning {len(pending):,d} pending GitHub repos (cap <= {MAX_REPO_MB} MB, no LFS)...", flush=True)
    if not pending:
        return
    done = 0
    batch = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=CLONE_WORKERS) as ex:
        for slug, status, size_kb, err in ex.map(_clone_one_repo, pending):
            batch.append((status, size_kb, err, slug))
            done += 1
            if len(batch) >= 50:
                conn.executemany(
                    "UPDATE repos SET status = ?, size_kb = ?, error_msg = ? WHERE repo_slug = ?",
                    batch,
                )
                conn.commit()
                batch.clear()
            if done % 250 == 0 or done == len(pending):
                print(f"    Repo progress: {done:,d}/{len(pending):,d}", flush=True)
    if batch:
        conn.executemany(
            "UPDATE repos SET status = ?, size_kb = ?, error_msg = ? WHERE repo_slug = ?",
            batch,
        )
        conn.commit()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--openreview", action="store_true", help="Harvest OpenReview v1/v2 venues")
    parser.add_argument("--historical", action="store_true", help="Harvest NeurIPS 1987-2020 (proceedings.neurips.cc) + ICLR 2013-2016 (DBLP)")
    parser.add_argument("--metadata", action="store_true", help="Shorthand for --openreview + (--historical if CONF_FULL_HISTORY=1)")
    parser.add_argument("--pdfs", action="store_true")
    parser.add_argument("--repos", action="store_true")
    args = parser.parse_args()

    conn = init_db()
    if args.metadata or args.openreview:
        harvest_openreview_metadata(conn)
    if (args.metadata and FULL_HISTORY) or args.historical:
        harvest_neurips_proceedings_1987_2020(conn, 1987, 2020)
        harvest_iclr_historical_dblp_2013_2016(conn)
    if args.pdfs:
        download_pdfs(conn)
    if args.repos:
        clone_repos(conn)
    conn.close()


if __name__ == "__main__":
    main()
