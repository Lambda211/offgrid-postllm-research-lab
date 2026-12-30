#!/usr/bin/env python3
"""
Automated Scientific Journal All-Time Volume/Release Harvester, arXiv Deduplicator & Paywalled Cataloger (v4 — Strictly Serial / Single-Worker + Bearer Auth + /rate-limit Check).

Uses OpenAlex (CC0 index w/ Nov 2026 `ids.arxiv`, `locations`, and Unpaywall OA/PDF URLs) + Crossref fallback:
  1. Resolves every journal in `journals_list.json` (171 journals) to its canonical OpenAlex Source ID & ISSN.
  2. Walks EVERY volume and issue (ALL-TIME by default; optional `--year-min YYYY`) via resumable SQLite WAL
     cursor checkpoints (Ctrl+C or daily $1 free budget HTTP 429 safe -> resumes at exact cursor).
  3. Checks BOTH Open-Access AND Paywalled journal articles against arXiv BEFORE downloading or classifying:
       - Local Stage 20 arXiv Vault (`/mnt/lab-hdd/lab-data/arxiv_domains/manifest.sqlite`):
           * Layer 1: Exact `arxiv_id` (`ids.arxiv`, `10.48550/arXiv.*`, `arxiv.org` URLs, `oai:arXiv.org:*`)
           * Layer 2: Exact journal DOI -> `arxiv_id` from local `secemp9/arxiv-complete` Parquet (via DuckDB)
           * Layer 3: Exact normalized title (>=25 chars) + [-1, +4] publication-year window
         -> If matched locally (`in_local_arxiv = 1`): NEVER downloaded again; records exact local `pdf_path`.
       - Global arXiv Preprint Rescue (for paywalled articles NOT in your 43 Stage 20 categories):
           * Checks OpenAlex `ids.arxiv`/`locations` AND global `secemp9/arxiv-complete` Parquet (DOI + title)
         -> If a legal arXiv preprint exists remotely, promotes it from paywalled to `arxiv_preprint`
            with its free `https://arxiv.org/pdf/<arxiv_id>.pdf` URL!
  4. Exports per-journal directories `<out_dir>/<category>/<journal_slug>/` grouped strictly by Volume -> Issue (Year):
       - `open_access_by_volume.md` & `open_access.csv` (Publisher OA + Rescued Global arXiv URLs + Local arXiv pointers)
       - `paywalled_references.md`, `paywalled_references.csv` & `paywalled_references.bib`
         (Truly paywalled articles only: Title, Authors, Volume/Issue/Pages, full Reference & DOI — NEVER downloaded)
       - `journal_summary.json` & master `INDEX.md` dashboard across all 171 journals.
  5. Optional `--download-pdfs`: Politely downloads ONLY unique Open-Access / global-arXiv PDFs (`in_local_arxiv = 0`).

Quickstart (All-Time History across all 171 Journals):
  export OPENALEX_API_KEY="your_free_key_here"   # https://openalex.org/settings/api ($1/day free = ~1M works/day)
  export CROSSREF_MAILTO="you@example.com"

  python3 harvest_journals_catalog.py \
    --catalog journals_list.json \
    --out-dir /mnt/lab-hdd/lab-data/journals_catalog \
    --arxiv-db /mnt/lab-hdd/lab-data/arxiv_domains/manifest.sqlite
"""
import argparse
import concurrent.futures
import csv
import json
import os
import re
import shutil
import signal
import sqlite3
import sys
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from collections import defaultdict
from pathlib import Path
from typing import Any

OPENALEX_BASE = "https://api.openalex.org"
CROSSREF_BASE = "https://api.crossref.org"
USER_AGENT = "OffGridJournalCataloger/4.0 (https://github.com/offgrid-postllm-research-lab)"

ARXIV_URL_RE = re.compile(
    r"(?:arxiv\.org/(?:abs|pdf|e-print|html)/|10\.48550/arxiv\.|oai:arxiv\.org:)([A-Za-z-]+(?:\.[A-Za-z-]+)?/\d{7}|\d{4}\.\d{4,5})(?:v\d+)?",
    re.IGNORECASE,
)
VERSION_SUFFIX_RE = re.compile(r"v\d+$", re.IGNORECASE)

_STOP_REQUESTED = False


def _on_signal(signum, _frame):
    global _STOP_REQUESTED
    _STOP_REQUESTED = True
    print(f"\n[SIGNAL {signum}] Graceful pause requested — finishing current batch & saving checkpoint...", flush=True)


def norm_text(s: str) -> str:
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode("ascii")
    return re.sub(r"[^a-z0-9]+", " ", s.lower()).strip()


def norm_title_key(s: str) -> str:
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode("ascii")
    return re.sub(r"[^a-z0-9]+", "", s.lower())


def norm_doi(doi: str) -> str:
    d = (doi or "").strip().lower()
    for pref in ("https://doi.org/", "http://doi.org/", "http://dx.doi.org/", "https://dx.doi.org/", "doi:"):
        if d.startswith(pref):
            d = d[len(pref):]
    return d.strip()


def clean_arxiv_id(raw: str) -> str:
    if not raw:
        return ""
    s = raw.strip()
    m = ARXIV_URL_RE.search(s)
    if m:
        return VERSION_SUFFIX_RE.sub("", m.group(1)).lower()
    s = re.sub(r"^arxiv:", "", s, flags=re.IGNORECASE).strip()
    s = VERSION_SUFFIX_RE.sub("", s)
    if re.match(r"^(?:[a-z-]+(?:\.[a-z-]+)?/\d{7}|\d{4}\.\d{4,5})$", s, re.IGNORECASE):
        return s.lower()
    return ""


def slugify(s: str) -> str:
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode("ascii")
    s = re.sub(r"[^a-zA-Z0-9]+", "_", s).strip("_").lower()
    return s[:90] or "journal"


def natural_sort_key(val: str) -> tuple:
    if not val or val in ("Unknown", "N/A"):
        return (1, ())
    parts = re.split(r"(\d+)", str(val).strip())
    key = tuple((0, int(p)) if p.isdigit() else (1, p.lower()) for p in parts if p)
    return (0, key)


def escape_bib(s: str) -> str:
    return (s or "").replace("\\", "\\\\").replace("{", "\\{").replace("}", "\\}").replace("\n", " ")


class LocalArxivIndex:
    """
    Fast in-memory lookup table built from:
      1. Your local Stage 20 `arxiv_domains/manifest.sqlite` (43 categories on your 12 TB HDD)
      2. Optional global `secemp9/arxiv-complete` Parquet metadata (~2.8M+ all-category arXiv works)
         which ALSO rescues paywalled journal articles that have an arXiv preprint outside your 43 categories!
    """

    def __init__(self, arxiv_db: Path | None, require_downloaded: bool = False):
        self.id_to_info: dict[str, tuple[str, int, int, int]] = {}
        self.doi_to_local_id: dict[str, str] = {}
        self.title_to_local_ids: dict[str, list[tuple[str, int]]] = defaultdict(list)
        self.global_doi_to_id: dict[str, str] = {}
        self.global_title_to_id: dict[str, str] = {}
        self.loaded = False

        if not arxiv_db or not arxiv_db.exists():
            return

        t0 = time.time()
        conn = sqlite3.connect(str(arxiv_db), timeout=60)
        where_sql = "WHERE (pdf_downloaded = 1 OR has_latex = 1)" if require_downloaded else ""
        cur = conn.execute(
            f"SELECT arxiv_id, title, year, pdf_path, pdf_downloaded, has_latex FROM papers {where_sql}"
        )
        for aid_raw, title, yr, pdf_path, pdf_dl, has_tex in cur:
            aid = clean_arxiv_id(str(aid_raw))
            if not aid:
                continue
            y_int = int(yr or 0)
            self.id_to_info[aid] = (str(pdf_path or ""), y_int, int(pdf_dl or 0), int(has_tex or 0))
            tk = norm_title_key(str(title or ""))
            if len(tk) >= 25:
                self.title_to_local_ids[tk].append((aid, y_int))
        conn.close()

        meta_dir = arxiv_db.parent / "metadata/secemp9-arxiv-complete/metadata"
        if meta_dir.exists() and list(meta_dir.glob("*.parquet")):
            try:
                import duckdb

                dcon = duckdb.connect()
                glob_pat = str(meta_dir / "*.parquet")
                cols = {r[0].lower(): r[0] for r in dcon.execute(f"DESCRIBE SELECT * FROM read_parquet('{glob_pat}')").fetchall()}
                id_c = cols.get("id") or cols.get("paper_id") or cols.get("arxiv_id")
                doi_c = cols.get("doi")
                title_c = cols.get("title")
                if id_c and doi_c:
                    q = f'SELECT "{id_c}", "{doi_c}" FROM read_parquet(\'{glob_pat}\') WHERE "{doi_c}" IS NOT NULL AND length(CAST("{doi_c}" AS VARCHAR)) > 4'
                    for raw_id, raw_doi in dcon.execute(q).fetchall():
                        aid = clean_arxiv_id(str(raw_id))
                        if not aid:
                            continue
                        for token in str(raw_doi).split():
                            nd = norm_doi(token)
                            if nd and not nd.startswith("10.48550/arxiv."):
                                self.global_doi_to_id[nd] = aid
                                if aid in self.id_to_info:
                                    self.doi_to_local_id[nd] = aid
                if id_c and title_c:
                    q_t = f'SELECT "{id_c}", "{title_c}" FROM read_parquet(\'{glob_pat}\') WHERE "{title_c}" IS NOT NULL AND length(CAST("{title_c}" AS VARCHAR)) >= 30'
                    cur_t = dcon.execute(q_t)
                    while True:
                        chunk = cur_t.fetchmany(50000)
                        if not chunk:
                            break
                        for raw_id, raw_t in chunk:
                            aid = clean_arxiv_id(str(raw_id))
                            if aid and aid not in self.id_to_info:
                                tk = norm_title_key(str(raw_t))
                                if len(tk) >= 30 and tk not in self.global_title_to_id:
                                    self.global_title_to_id[tk] = aid
                dcon.close()
            except Exception:
                pass

        self.loaded = True
        print(
            f">>> Loaded arXiv Dedup Index ({arxiv_db}): "
            f"{len(self.id_to_info):,d} local Stage-20 IDs | {len(self.doi_to_local_id):,d} local DOI maps | "
            f"{len(self.global_doi_to_id):,d} global arXiv DOI maps in {time.time() - t0:.1f}s",
            flush=True,
        )

    def match(self, candidate_arxiv_ids: list[str], doi: str, title: str, pub_year: int | None) -> tuple[str, int, str, str]:
        """
        Checks BOTH local Stage 20 arXiv vault AND global arXiv metadata.
        Returns (matched_arxiv_id, in_local_arxiv [0|1], local_pdf_path, match_reason).
        """
        if self.loaded:
            for aid in candidate_arxiv_ids:
                caid = clean_arxiv_id(aid)
                if caid and caid in self.id_to_info:
                    return (caid, 1, self.id_to_info[caid][0], "exact_arxiv_id")

            nd = norm_doi(doi)
            if nd and nd in self.doi_to_local_id:
                aid = self.doi_to_local_id[nd]
                return (aid, 1, self.id_to_info[aid][0], "exact_doi_map")

            tk = norm_title_key(title)
            if len(tk) >= 25 and tk in self.title_to_local_ids:
                candidates = self.title_to_local_ids[tk]
                if pub_year is None:
                    aid = candidates[0][0]
                    return (aid, 1, self.id_to_info[aid][0], "title_exact")
                for aid, ay in candidates:
                    if ay == 0 or (ay - 1 <= pub_year <= ay + 4):
                        return (aid, 1, self.id_to_info[aid][0], "title_year_match")

        for aid in candidate_arxiv_ids:
            caid = clean_arxiv_id(aid)
            if caid:
                return (caid, 0, "", "remote_openalex_arxiv")

        nd = norm_doi(doi)
        if nd and nd in self.global_doi_to_id:
            return (self.global_doi_to_id[nd], 0, "", "remote_global_doi_map")

        tk = norm_title_key(title)
        if len(tk) >= 30 and tk in self.global_title_to_id:
            return (self.global_title_to_id[tk], 0, "", "remote_global_title_match")

        return ("", 0, "", "")


def init_db(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db_path), timeout=120)
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA synchronous=NORMAL;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS sources (
            slug TEXT PRIMARY KEY,
            category TEXT NOT NULL,
            query_name TEXT NOT NULL,
            resolved_name TEXT,
            openalex_id TEXT,
            issn_l TEXT,
            issns_json TEXT,
            is_oa INTEGER DEFAULT 0,
            works_count INTEGER DEFAULT 0,
            next_cursor TEXT DEFAULT '*',
            status TEXT DEFAULT 'pending',
            backend TEXT DEFAULT 'openalex',
            error_msg TEXT DEFAULT '',
            updated_at REAL
        )
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS articles (
            article_id TEXT PRIMARY KEY,
            journal_slug TEXT NOT NULL,
            title TEXT NOT NULL,
            authors TEXT,
            pub_year INTEGER,
            volume TEXT,
            issue TEXT,
            first_page TEXT,
            last_page TEXT,
            doi TEXT,
            arxiv_id TEXT DEFAULT '',
            in_local_arxiv INTEGER DEFAULT 0,
            local_arxiv_path TEXT DEFAULT '',
            dedup_reason TEXT DEFAULT '',
            is_oa INTEGER DEFAULT 0,
            oa_status TEXT,
            oa_url TEXT,
            pdf_url TEXT,
            landing_page_url TEXT,
            license TEXT,
            reference_str TEXT,
            pdf_local_path TEXT DEFAULT '',
            pdf_downloaded INTEGER DEFAULT 0
        )
        """
    )
    existing_cols = {r[1] for r in conn.execute("PRAGMA table_info(articles)").fetchall()}
    for col, ctype in [
        ("arxiv_id", "TEXT DEFAULT ''"),
        ("in_local_arxiv", "INTEGER DEFAULT 0"),
        ("local_arxiv_path", "TEXT DEFAULT ''"),
        ("dedup_reason", "TEXT DEFAULT ''"),
        ("pdf_local_path", "TEXT DEFAULT ''"),
        ("pdf_downloaded", "INTEGER DEFAULT 0"),
    ]:
        if col not in existing_cols:
            conn.execute(f"ALTER TABLE articles ADD COLUMN {col} {ctype}")

    conn.execute("CREATE INDEX IF NOT EXISTS idx_art_journal_vol ON articles(journal_slug, pub_year, volume, issue);")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_art_dedup ON articles(in_local_arxiv, is_oa, pdf_downloaded);")
    conn.commit()
    return conn


class ApiClient:
    """Strictly serial (single-worker, lock-guarded) OpenAlex/Crossref HTTP client with Bearer auth."""

    def __init__(self, api_key: str = "", mailto: str = "", rate_delay: float = 0.25, max_wait: int = 360):
        self.api_key = api_key.strip()
        self.mailto = mailto.strip()
        self.rate_delay = max(0.0, rate_delay)
        self.max_wait = max(0, max_wait)
        self._last_req = 0.0
        self._lock = threading.Lock()
        self.last_remaining_usd: str = ""
        self.last_prepaid_usd: str = ""
        self.req_count: int = 0

    def get_json(self, url: str, params: dict[str, Any] | None = None, max_retries: int = 5) -> dict[str, Any]:
        params = dict(params or {})
        is_openalex = url.startswith(OPENALEX_BASE)
        if not is_openalex and self.mailto:
            params["mailto"] = self.mailto
        elif is_openalex and self.mailto and not self.api_key:
            params["mailto"] = self.mailto

        full_url = f"{url}?{urllib.parse.urlencode(params)}" if params else url
        headers = {"User-Agent": f"{USER_AGENT} (mailto:{self.mailto})" if self.mailto else USER_AGENT}
        if is_openalex and self.api_key:
            # Prefer Authorization: Bearer so API key never appears in logged URLs or tracebacks
            headers["Authorization"] = f"Bearer {self.api_key}"

        with self._lock:
            for attempt in range(max_retries):
                if _STOP_REQUESTED:
                    raise RuntimeError("Stop requested by signal; exact cursor checkpoint saved.")
                elapsed = time.time() - self._last_req
                if elapsed < self.rate_delay:
                    time.sleep(self.rate_delay - elapsed)
                self._last_req = time.time()

                req = urllib.request.Request(full_url, headers=headers)
                try:
                    with urllib.request.urlopen(req, timeout=45) as resp:
                        self.req_count += 1
                        if is_openalex:
                            rem = resp.headers.get("X-RateLimit-Remaining-USD")
                            pre = resp.headers.get("X-RateLimit-Prepaid-Remaining-USD")
                            if rem is not None:
                                self.last_remaining_usd = rem
                            if pre is not None:
                                self.last_prepaid_usd = pre
                            if self.req_count % 250 == 0 and rem is not None:
                                pre_msg = f" | prepaid=${pre}" if pre is not None else ""
                                print(f"    [OpenAlex Budget] {self.req_count:,d} calls | daily_remaining=${rem}{pre_msg}", flush=True)
                        return json.loads(resp.read().decode("utf-8", errors="ignore"))
                except urllib.error.HTTPError as e:
                    body = ""
                    try:
                        body = e.read().decode("utf-8", errors="ignore")[:500]
                    except Exception:
                        pass
                    err_json: dict[str, Any] = {}
                    try:
                        err_json = json.loads(body) if body.strip().startswith("{") else {}
                    except Exception:
                        pass
                    reason = str(err_json.get("reason") or err_json.get("error") or "").strip()
                    err_msg = str(err_json.get("message") or body).strip()

                    if e.code == 403 and reason == "key_not_activated":
                        raise RuntimeError(
                            "OpenAlex API key is not activated yet (HTTP 403 key_not_activated). "
                            "Click the activation link emailed by OpenAlex and re-run."
                        ) from e

                    if e.code == 429:
                        retry_hdr = e.headers.get("Retry-After") or ""
                        reset_hdr = e.headers.get("X-RateLimit-Reset") or ""
                        raw_wait = err_json.get("retryAfter")
                        wait_s = None
                        for cand in (retry_hdr, raw_wait, reset_hdr):
                            try:
                                if cand is not None and str(cand).strip() != "":
                                    wait_s = max(1, int(float(cand) + 0.999))
                                    break
                            except Exception:
                                continue
                        if wait_s is None:
                            wait_s = min(60, 4 * (attempt + 1))

                        if reason in ("daily_budget", "insufficient_credits"):
                            raise RuntimeError(
                                f"OpenAlex budget exhausted ({reason}, HTTP 429; resets in ~{wait_s // 60} min). "
                                f"Exact cursor checkpoint saved in SQLite — re-run after reset or top up! ({err_msg[:260]})"
                            ) from e

                        if wait_s > self.max_wait:
                            raise RuntimeError(
                                f"OpenAlex rate/pacing limit ({reason or '429'}): wait {wait_s}s exceeds --max-wait={self.max_wait}s. "
                                f"Exact cursor checkpoint saved in SQLite — re-run later to resume! ({err_msg[:260]})"
                            ) from e

                        if reason == "first_dollar":
                            print(
                                f"    [PACING 429: first_dollar] New free account paces first $1 at $0.10 / 5 min. "
                                f"Waiting {wait_s}s (costs $0), then resuming...",
                                flush=True,
                            )
                        else:
                            print(
                                f"    [RATE LIMIT 429: {reason or 'throttle'}] Waiting {wait_s}s before retry {attempt+1}/{max_retries} (costs $0)...",
                                flush=True,
                            )
                        for _ in range(wait_s):
                            if _STOP_REQUESTED:
                                raise RuntimeError("Stop requested while waiting for 429 cooldown; checkpoint saved.")
                            time.sleep(1.0)
                        continue

                    if e.code in (500, 502, 503, 504):
                        time.sleep(2.5 * (attempt + 1))
                        continue
                    raise RuntimeError(f"HTTP {e.code} on {url}: {err_msg[:300]}") from e
                except Exception:
                    if attempt + 1 == max_retries:
                        raise
                    time.sleep(2.0 * (attempt + 1))
        raise RuntimeError(f"Exhausted retries for {url}")


def resolve_source_openalex(client: ApiClient, name: str, issn: str = "") -> dict[str, Any] | None:
    if issn.strip():
        try:
            data = client.get_json(f"{OPENALEX_BASE}/sources/issn:{urllib.parse.quote(issn.strip())}")
            if data.get("id"):
                return data
        except Exception:
            pass

    data = client.get_json(f"{OPENALEX_BASE}/sources", params={"search": name, "filter": "type:journal", "per_page": 10})
    results = data.get("results") or []
    if not results:
        data = client.get_json(f"{OPENALEX_BASE}/sources", params={"search": name, "per_page": 10})
        results = data.get("results") or []
    if not results:
        return None

    target_norm = norm_text(name)
    best, best_score = None, -1.0
    for src in results:
        dnorm = norm_text(src.get("display_name") or "")
        wcnt = int(src.get("works_count") or 0)
        score = 0.0
        if dnorm == target_norm:
            score += 1_000_000.0
        elif target_norm in dnorm or dnorm in target_norm:
            score += 200_000.0
        else:
            t_set, d_set = set(target_norm.split()), set(dnorm.split())
            score += (len(t_set & d_set) / max(1, len(t_set | d_set))) * 100_000.0
        if src.get("type") == "journal":
            score += 50_000.0
        score += min(wcnt, 500_000) * 0.05
        if score > best_score:
            best_score, best = score, src
    return best


def resolve_source_crossref(client: ApiClient, name: str, issn: str = "") -> dict[str, Any] | None:
    if issn.strip():
        try:
            res = client.get_json(f"{CROSSREF_BASE}/journals/{urllib.parse.quote(issn.strip())}")
            if (res.get("message") or {}).get("ISSN"):
                return res["message"]
        except Exception:
            pass
    try:
        res = client.get_json(f"{CROSSREF_BASE}/journals", params={"query": name, "rows": 5})
        items = (res.get("message") or {}).get("items") or []
        target = norm_text(name)
        for it in items:
            if norm_text(it.get("title", "")) == target:
                return it
        return items[0] if items else None
    except Exception:
        return None


def format_reference(journal_name: str, authors: str, year: int | None, title: str, vol: str, iss: str, fp: str, lp: str, doi: str) -> str:
    loc_parts = []
    if vol:
        loc_parts.append(f"Vol. {vol}")
    if iss:
        loc_parts.append(f"No. {iss}")
    if fp and lp and fp != lp:
        loc_parts.append(f"pp. {fp}-{lp}")
    elif fp:
        loc_parts.append(f"p. {fp}")
    loc_str = ", ".join(loc_parts)
    yr_str = str(year) if year else "n.d."
    doi_str = f" DOI: {doi}" if doi else ""
    auth_str = authors if authors else "Unknown Authors"
    return f"{auth_str} ({yr_str}). {title}. {journal_name}{', ' + loc_str if loc_str else ''}.{doi_str}"


def extract_openalex_arxiv_ids(work: dict[str, Any]) -> list[str]:
    found: list[str] = []

    def _add(val: Any) -> None:
        if not val:
            return
        aid = clean_arxiv_id(str(val))
        if aid and aid not in found:
            found.append(aid)

    ids_obj = work.get("ids") or {}
    _add(ids_obj.get("arxiv"))
    _add(work.get("doi"))

    oa = work.get("open_access") or {}
    _add(oa.get("oa_url"))

    locs = list(work.get("locations") or [])
    for extra in (work.get("best_oa_location"), work.get("primary_location")):
        if isinstance(extra, dict):
            locs.append(extra)

    for loc in locs:
        if not isinstance(loc, dict):
            continue
        _add(loc.get("id"))
        _add(loc.get("doi"))
        _add(loc.get("landing_page_url"))
        _add(loc.get("pdf_url"))
    return found


def parse_openalex_work(work: dict[str, Any], journal_slug: str, journal_name: str, arxiv_idx: LocalArxivIndex) -> tuple:
    wid = str(work.get("id") or "").rsplit("/", 1)[-1]
    title = " ".join(str(work.get("title") or "Untitled").split())
    year = work.get("publication_year")
    bib = work.get("biblio") or {}
    vol = str(bib.get("volume") or "").strip()
    iss = str(bib.get("issue") or "").strip()
    fp = str(bib.get("first_page") or "").strip()
    lp = str(bib.get("last_page") or "").strip()

    doi_raw = str(work.get("doi") or "").strip()
    doi = doi_raw if (not doi_raw or doi_raw.startswith("http")) else f"https://doi.org/{doi_raw}"

    auth_list = []
    for a in (work.get("authorships") or [])[:8]:
        aname = (a.get("author") or {}).get("display_name")
        if aname:
            auth_list.append(aname.strip())
    if len(work.get("authorships") or []) > 8:
        auth_list.append("et al.")
    authors = ", ".join(auth_list)

    oa = work.get("open_access") or {}
    best_oa = work.get("best_oa_location") or {}
    prim = work.get("primary_location") or {}

    pdf_url = str(best_oa.get("pdf_url") or prim.get("pdf_url") or "").strip()
    oa_url = str(oa.get("oa_url") or best_oa.get("landing_page_url") or pdf_url or "").strip()
    landing = str(prim.get("landing_page_url") or doi or "").strip()
    is_oa = 1 if (oa.get("is_oa") and (pdf_url or oa_url)) else 0
    oa_status = str(oa.get("oa_status") or ("closed" if not is_oa else "oa"))
    lic = str(best_oa.get("license") or prim.get("license") or "").strip()

    cand_aids = extract_openalex_arxiv_ids(work)
    arxiv_id, in_local_arxiv, local_path, reason = arxiv_idx.match(cand_aids, doi, title, year)

    if is_oa == 0 and in_local_arxiv == 0 and arxiv_id:
        is_oa = 1
        oa_status = "arxiv_preprint"
        pdf_url = f"https://arxiv.org/pdf/{arxiv_id}.pdf"
        oa_url = f"https://arxiv.org/abs/{arxiv_id}"

    ref = format_reference(journal_name, authors, year, title, vol, iss, fp, lp, doi)
    return (
        wid, journal_slug, title, authors, year, vol, iss, fp, lp, doi,
        arxiv_id, in_local_arxiv, local_path, reason,
        is_oa, oa_status, oa_url, pdf_url, landing, lic, ref,
    )


def parse_crossref_item(item: dict[str, Any], journal_slug: str, journal_name: str, arxiv_idx: LocalArxivIndex) -> tuple:
    doi_bare = str(item.get("DOI") or "").strip()
    doi = f"https://doi.org/{doi_bare}" if doi_bare else ""
    wid = f"cr:{doi_bare}" if doi_bare else f"cr:{hash(json.dumps(item, sort_keys=True))}"
    titles = item.get("title") or ["Untitled"]
    title = " ".join(str(titles[0] if isinstance(titles, list) else titles).split())

    year = None
    for date_key in ("published-print", "published-online", "issued", "created"):
        parts = ((item.get(date_key) or {}).get("date-parts") or [[]])[0]
        if parts and parts[0]:
            year = int(parts[0])
            break

    vol = str(item.get("volume") or "").strip()
    iss = str(item.get("issue") or "").strip()
    page = str(item.get("page") or "").strip()
    fp, lp = (page.split("-", 1) + [""])[:2] if "-" in page else (page, "")

    auth_list = []
    for a in (item.get("author") or [])[:8]:
        nm = " ".join(x for x in (a.get("given"), a.get("family")) if x).strip()
        if nm:
            auth_list.append(nm)
    if len(item.get("author") or []) > 8:
        auth_list.append("et al.")
    authors = ", ".join(auth_list)

    pdf_url = ""
    cand_aids = []
    for lnk in item.get("link") or []:
        u = str(lnk.get("URL") or "").strip()
        aid = clean_arxiv_id(u)
        if aid and aid not in cand_aids:
            cand_aids.append(aid)
        if "pdf" in str(lnk.get("content-type", "")).lower():
            pdf_url = u
    licenses = [str(l.get("URL") or "") for l in (item.get("license") or []) if l.get("URL")]
    lic = licenses[0] if licenses else ""
    is_oa = 1 if (pdf_url and any("creativecommons.org" in l.lower() for l in licenses)) else 0
    oa_status = "oa_crossref" if is_oa else "closed"
    oa_url = pdf_url if is_oa else ""
    landing = str(item.get("URL") or doi)

    arxiv_id, in_local_arxiv, local_path, reason = arxiv_idx.match(cand_aids, doi, title, year)

    if is_oa == 0 and in_local_arxiv == 0 and arxiv_id:
        is_oa = 1
        oa_status = "arxiv_preprint"
        pdf_url = f"https://arxiv.org/pdf/{arxiv_id}.pdf"
        oa_url = f"https://arxiv.org/abs/{arxiv_id}"

    ref = format_reference(journal_name, authors, year, title, vol, iss, fp, lp, doi)
    return (
        wid, journal_slug, title, authors, year, vol, iss, fp, lp, doi,
        arxiv_id, in_local_arxiv, local_path, reason,
        is_oa, oa_status, oa_url, pdf_url, landing, lic, ref,
    )


def harvest_journal(
    conn: sqlite3.Connection,
    client: ApiClient,
    src_row: tuple,
    arxiv_idx: LocalArxivIndex,
    year_min: int | None,
    year_max: int | None,
    per_page: int,
    max_pages: int | None,
    exclude_all_arxiv: bool = False,
) -> None:
    slug, category, qname, rname, oa_id, issn_l, next_cursor, status, backend = src_row
    jname = rname or qname
    cursor = next_cursor or "*"
    if status == "done":
        return

    print(f"==> Harvesting [{category}] {jname} ({backend}: {oa_id or issn_l}) from cursor={cursor[:24]}...", flush=True)
    pages_fetched = 0
    total_saved = 0
    dups_found = 0

    while not _STOP_REQUESTED:
        if max_pages is not None and pages_fetched >= max_pages:
            print(f"    Reached --max-pages={max_pages} cap; checkpoint saved for resumption.", flush=True)
            break

        if backend == "openalex":
            source_short = oa_id.rsplit("/", 1)[-1]
            filters = [f"primary_location.source.id:{source_short}", "is_paratext:false"]
            if exclude_all_arxiv:
                filters.append("has_arxiv:false")
            if year_min is not None:
                filters.append(f"from_publication_date:{year_min}-01-01")
            if year_max is not None:
                filters.append(f"to_publication_date:{year_max}-12-31")

            params = {
                "filter": ",".join(filters),
                "select": "id,ids,doi,title,publication_year,biblio,authorships,open_access,best_oa_location,primary_location,locations",
                "per_page": per_page,
                "cursor": cursor,
            }
            data = client.get_json(f"{OPENALEX_BASE}/works", params=params)
            items = data.get("results") or []
            next_c = (data.get("meta") or {}).get("next_cursor")
            rows = [parse_openalex_work(w, slug, jname, arxiv_idx) for w in items]
        else:
            if not issn_l:
                conn.execute("UPDATE sources SET status='error', error_msg='No ISSN for Crossref' WHERE slug=?", (slug,))
                conn.commit()
                return
            cr_filters = []
            if year_min is not None:
                cr_filters.append(f"from-pub-date:{year_min}-01-01")
            if year_max is not None:
                cr_filters.append(f"until-pub-date:{year_max}-12-31")
            params = {"rows": min(per_page, 100), "cursor": cursor}
            if cr_filters:
                params["filter"] = ",".join(cr_filters)
            data = client.get_json(f"{CROSSREF_BASE}/journals/{urllib.parse.quote(issn_l)}/works", params=params)
            msg = data.get("message") or {}
            items = msg.get("items") or []
            next_c = msg.get("next-cursor") if items else None
            rows = [parse_crossref_item(it, slug, jname, arxiv_idx) for it in items]

        if rows:
            conn.executemany(
                """
                INSERT INTO articles (
                    article_id, journal_slug, title, authors, pub_year, volume, issue,
                    first_page, last_page, doi, arxiv_id, in_local_arxiv, local_arxiv_path,
                    dedup_reason, is_oa, oa_status, oa_url, pdf_url, landing_page_url,
                    license, reference_str
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(article_id) DO UPDATE SET
                    arxiv_id=excluded.arxiv_id,
                    in_local_arxiv=excluded.in_local_arxiv,
                    local_arxiv_path=excluded.local_arxiv_path,
                    dedup_reason=excluded.dedup_reason,
                    is_oa=excluded.is_oa,
                    oa_status=excluded.oa_status,
                    oa_url=excluded.oa_url,
                    pdf_url=excluded.pdf_url
                """,
                rows,
            )
            total_saved += len(rows)
            dups_found += sum(r[11] for r in rows)

        pages_fetched += 1
        if not next_c or not items:
            conn.execute("UPDATE sources SET status='done', next_cursor='', updated_at=? WHERE slug=?", (time.time(), slug))
            conn.commit()
            print(f"    [DONE] {jname}: +{total_saved:,d} articles ({dups_found:,d} already in local arXiv).", flush=True)
            return

        cursor = next_c
        conn.execute("UPDATE sources SET status='in_progress', next_cursor=?, updated_at=? WHERE slug=?", (cursor, time.time(), slug))
        conn.commit()
        if pages_fetched % 10 == 0:
            print(f"    {jname}: {total_saved:,d} articles ({dups_found:,d} local arXiv dups)...", flush=True)


def run_offline_dedup_pass(conn: sqlite3.Connection, arxiv_idx: LocalArxivIndex) -> None:
    """Re-checks ALL already-harvested articles (OA + Paywalled) against local & global arXiv (0 API calls!)."""
    if not arxiv_idx.loaded:
        print("!!! --dedup-only requires an existing --arxiv-db path.", flush=True)
        return
    rows = conn.execute(
        "SELECT article_id, arxiv_id, doi, title, pub_year, is_oa, oa_status, oa_url, pdf_url FROM articles"
    ).fetchall()
    updates = []
    local_matched = remote_rescued = 0
    for aid_pk, existing_aid, doi, title, yr, is_oa, oa_status, oa_url, pdf_url in rows:
        cands = [x for x in (existing_aid, oa_url, pdf_url) if x]
        m_aid, in_loc, lpath, reason = arxiv_idx.match(cands, doi or "", title or "", yr)
        new_is_oa = is_oa
        new_status = oa_status
        new_oa_url = oa_url or ""
        new_pdf_url = pdf_url or ""
        if in_loc:
            local_matched += 1
        elif is_oa == 0 and m_aid:
            remote_rescued += 1
            new_is_oa = 1
            new_status = "arxiv_preprint"
            new_pdf_url = f"https://arxiv.org/pdf/{m_aid}.pdf"
            new_oa_url = f"https://arxiv.org/abs/{m_aid}"
        updates.append((m_aid or existing_aid or "", in_loc, lpath, reason, new_is_oa, new_status, new_oa_url, new_pdf_url, aid_pk))
        if len(updates) >= 5000:
            conn.executemany(
                "UPDATE articles SET arxiv_id=?, in_local_arxiv=?, local_arxiv_path=?, dedup_reason=?, is_oa=?, oa_status=?, oa_url=?, pdf_url=? WHERE article_id=?",
                updates,
            )
            conn.commit()
            updates.clear()
    if updates:
        conn.executemany(
            "UPDATE articles SET arxiv_id=?, in_local_arxiv=?, local_arxiv_path=?, dedup_reason=?, is_oa=?, oa_status=?, oa_url=?, pdf_url=? WHERE article_id=?",
            updates,
        )
        conn.commit()
    print(
        f">>> Offline arXiv Pass complete: {local_matched:,d} matched local Stage-20 arXiv | "
        f"{remote_rescued:,d} paywalled articles rescued via global arXiv preprints (out of {len(rows):,d}).",
        flush=True,
    )


def download_unique_oa_pdfs(conn: sqlite3.Connection, out_dir: Path, workers: int = 1, skip_any_arxiv_url: bool = False) -> None:
    """
    Politely downloads ONLY Open-Access / rescued-arXiv PDFs NOT already in your local Stage 20 arXiv vault
    (`is_oa = 1 AND in_local_arxiv = 0`). Truly paywalled articles (`is_oa = 0`) are NEVER downloaded.
    """
    pending = conn.execute(
        """
        SELECT a.article_id, a.journal_slug, s.category, a.pub_year, a.volume, a.pdf_url, a.oa_url
        FROM articles a
        JOIN sources s ON s.slug = a.journal_slug
        WHERE a.is_oa = 1
          AND a.in_local_arxiv = 0
          AND a.pdf_downloaded = 0
          AND (a.pdf_url != '' OR a.oa_url != '')
        ORDER BY a.pub_year DESC
        """
    ).fetchall()

    if skip_any_arxiv_url:
        pending = [r for r in pending if "arxiv.org" not in (r[5] or "").lower() and "arxiv.org" not in (r[6] or "").lower()]

    skipped_dups = conn.execute("SELECT COUNT(*) FROM articles WHERE in_local_arxiv = 1").fetchone()[0]
    paywalled_cnt = conn.execute("SELECT COUNT(*) FROM articles WHERE is_oa = 0 AND in_local_arxiv = 0").fetchone()[0]
    print(
        f"==> [Unique OA PDF Downloader] {len(pending):,d} unique OA PDFs queued "
        f"(skipped {skipped_dups:,d} local arXiv duplicates & {paywalled_cnt:,d} paywalled-only items; {workers} workers)...",
        flush=True,
    )
    if not pending:
        return

    pdf_root = out_dir / "pdfs"

    def _fetch_one(row: tuple) -> tuple[str, str, int]:
        art_id, jslug, cat, yr, vol, pdf_url, oa_url = row
        url = pdf_url or oa_url
        if not url:
            return (art_id, "", 0)
        safe_id = re.sub(r"[^A-Za-z0-9._-]+", "_", art_id)[:80]
        vol_dir = f"vol_{slugify(vol)}" if vol else f"yr_{yr or 'unknown'}"
        dest = pdf_root / cat / jslug / vol_dir / f"{safe_id}.pdf"
        if dest.exists() and dest.stat().st_size > 4096:
            return (art_id, str(dest), 1)
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp = dest.with_suffix(".pdf.part")
        req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "application/pdf"})
        for attempt in range(2):
            try:
                with urllib.request.urlopen(req, timeout=45) as resp:
                    ctype = (resp.headers.get("Content-Type") or "").lower()
                    head = resp.read(5)
                    if head != b"%PDF-" and "pdf" not in ctype:
                        return (art_id, "", 0)
                    with open(tmp, "wb") as f:
                        f.write(head)
                        shutil.copyfileobj(resp, f)
                if tmp.stat().st_size > 4096:
                    tmp.replace(dest)
                    return (art_id, str(dest), 1)
            except Exception:
                time.sleep(1.2 * (attempt + 1))
        tmp.unlink(missing_ok=True)
        return (art_id, "", 0)

    done = ok_cnt = 0
    batch = []
    if workers <= 1:
        for row in pending:
            art_id, local_p, ok = _fetch_one(row)
            done += 1
            if ok:
                ok_cnt += 1
                batch.append((local_p, 1, art_id))
            if len(batch) >= 50:
                conn.executemany("UPDATE articles SET pdf_local_path=?, pdf_downloaded=? WHERE article_id=?", batch)
                conn.commit()
                batch.clear()
            if done % 250 == 0 or done == len(pending):
                print(f"    PDF progress: {done:,d}/{len(pending):,d} ({ok_cnt:,d} valid PDFs saved)", flush=True)
            if _STOP_REQUESTED:
                break
    else:
        with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as ex:
            for art_id, local_p, ok in ex.map(_fetch_one, pending):
                done += 1
                if ok:
                    ok_cnt += 1
                    batch.append((local_p, 1, art_id))
                if len(batch) >= 50:
                    conn.executemany("UPDATE articles SET pdf_local_path=?, pdf_downloaded=? WHERE article_id=?", batch)
                    conn.commit()
                    batch.clear()
                if done % 250 == 0 or done == len(pending):
                    print(f"    PDF progress: {done:,d}/{len(pending):,d} ({ok_cnt:,d} valid PDFs saved)", flush=True)
                if _STOP_REQUESTED:
                    break
    if batch:
        conn.executemany("UPDATE articles SET pdf_local_path=?, pdf_downloaded=? WHERE article_id=?", batch)
        conn.commit()


def export_journal_reports(conn: sqlite3.Connection, out_dir: Path) -> None:
    sources = conn.execute(
        "SELECT slug, category, query_name, resolved_name, openalex_id, issn_l, is_oa, status, backend "
        "FROM sources ORDER BY category, query_name"
    ).fetchall()

    index_lines = [
        "# Scientific Journals All-Time Open-Access, arXiv-Dedup & Paywalled Reference Index",
        "",
        "| Category | Journal | ISSN | Status | Total | Unique OA / Preprint URL | Local arXiv Dup (Skipped) | Paywalled Only (DOI List) | Links |",
        "| :--- | :--- | :--- | :--- | ---: | ---: | ---: | ---: | :--- |",
    ]
    g_tot = g_unique_oa = g_arxiv_dup = g_closed_only = 0

    for slug, cat, qname, rname, oa_id, issn_l, _, status, backend in sources:
        jname = rname or qname
        rows = conn.execute(
            """
            SELECT article_id, title, authors, pub_year, volume, issue, first_page, last_page,
                   doi, arxiv_id, in_local_arxiv, local_arxiv_path, dedup_reason,
                   is_oa, oa_status, oa_url, pdf_url, landing_page_url, license, reference_str,
                   pdf_local_path, pdf_downloaded
            FROM articles
            WHERE journal_slug = ?
            """,
            (slug,),
        ).fetchall()

        jdir = out_dir / cat / slug
        jdir.mkdir(parents=True, exist_ok=True)

        oa_groups: dict[tuple[str, str], list[tuple]] = defaultdict(list)
        closed_groups: dict[tuple[str, str], list[tuple]] = defaultdict(list)
        arxiv_dup_cnt = unique_oa_cnt = closed_only_cnt = 0

        for r in rows:
            vol = r[4] or f"Year-{r[3] or 'Unknown'}"
            iss = r[5] or "General"
            in_local = r[10] == 1
            is_oa = r[13] == 1
            if in_local:
                arxiv_dup_cnt += 1
            if is_oa or in_local:
                oa_groups[(vol, iss)].append(r)
                if is_oa and not in_local:
                    unique_oa_cnt += 1
            else:
                closed_groups[(vol, iss)].append(r)
                closed_only_cnt += 1

        total_count = len(rows)
        g_tot += total_count
        g_unique_oa += unique_oa_cnt
        g_arxiv_dup += arxiv_dup_cnt
        g_closed_only += closed_only_cnt

        oa_md = [
            f"# {jname} — Open-Access & arXiv-Matched Articles by Volume",
            f"- **ISSN:** `{issn_l or 'n/a'}` | **Total:** {total_count:,d} | **Unique OA / Global arXiv Preprints:** {unique_oa_cnt:,d} | **Already in Local Stage-20 arXiv (Skipped):** {arxiv_dup_cnt:,d}",
            "",
        ]
        with open(jdir / "open_access.csv", "w", newline="", encoding="utf-8") as cf:
            w = csv.writer(cf)
            w.writerow(["volume", "issue", "year", "title", "authors", "pages", "oa_status", "in_local_arxiv", "arxiv_id", "local_arxiv_path", "dedup_reason", "license", "best_url", "pdf_url", "doi"])
            for (vol, iss) in sorted(oa_groups.keys(), key=lambda k: (natural_sort_key(k[0]), natural_sort_key(k[1]))):
                items = sorted(oa_groups[(vol, iss)], key=lambda x: (x[3] or 0, natural_sort_key(x[6] or ""), x[1]))
                years = sorted({str(x[3]) for x in items if x[3]})
                yr_tag = f" ({'/'.join(years)})" if years else ""
                oa_md.append(f"## Volume {vol} — Issue {iss}{yr_tag}")
                for it in items:
                    _, title, authors, yr, v, i, fp, lp, doi, aid, in_loc, lpath, d_reason, _, oastat, oaurl, pdfurl, land, lic, _, _, _ = it
                    best_url = pdfurl or oaurl or land
                    pages = f"{fp}-{lp}" if (fp and lp and fp != lp) else (fp or "")
                    w.writerow([v, i, yr or "", title, authors, pages, oastat, in_loc, aid, lpath, d_reason, lic, best_url, pdfurl, doi])
                    doi_part = f" | DOI: `{doi}`" if doi else ""
                    if in_loc:
                        oa_md.append(
                            f"- **{title}** — {authors or 'Unknown'} ({yr or 'n.d.'}{', pp. ' + pages if pages else ''}) "
                            f"| **[LOCAL ARXIV: `arXiv:{aid}` via `{d_reason}` — already on HDD]** (`{lpath or 'in manifest'}`){doi_part}"
                        )
                    else:
                        lic_part = f" | `{oastat}`" + (f" ({lic})" if lic else "")
                        ax_part = f" | `arXiv:{aid}`" if aid else ""
                        oa_md.append(f"- **{title}** — {authors or 'Unknown'} ({yr or 'n.d.'}{', pp. ' + pages if pages else ''}){lic_part}{ax_part}{doi_part} — [Open-Access Link]({best_url})")
                oa_md.append("")
        (jdir / "open_access_by_volume.md").write_text("\n".join(oa_md), encoding="utf-8")

        cl_md = [
            f"# {jname} — Paywalled-Only Articles (References & DOIs by Volume)",
            f"- **ISSN:** `{issn_l or 'n/a'}` | **Paywalled Only (Not Open-Access & Not on arXiv):** {closed_only_cnt:,d} / {total_count:,d}",
            "",
        ]
        bib_entries = []
        with open(jdir / "paywalled_references.csv", "w", newline="", encoding="utf-8") as cf:
            w = csv.writer(cf)
            w.writerow(["volume", "issue", "year", "title", "authors", "pages", "doi", "reference"])
            for (vol, iss) in sorted(closed_groups.keys(), key=lambda k: (natural_sort_key(k[0]), natural_sort_key(k[1]))):
                items = sorted(closed_groups[(vol, iss)], key=lambda x: (x[3] or 0, natural_sort_key(x[6] or ""), x[1]))
                years = sorted({str(x[3]) for x in items if x[3]})
                yr_tag = f" ({'/'.join(years)})" if years else ""
                cl_md.append(f"## Volume {vol} — Issue {iss}{yr_tag}")
                for it in items:
                    art_id, title, authors, yr, v, i, fp, lp, doi, _, _, _, _, _, _, _, _, _, _, ref, _, _ = it
                    pages = f"{fp}-{lp}" if (fp and lp and fp != lp) else (fp or "")
                    w.writerow([v, i, yr or "", title, authors, pages, doi, ref])
                    doi_disp = f"`{doi}`" if doi else "`no-doi-recorded`"
                    cl_md.append(f"- **{title}** — {authors or 'Unknown'} ({yr or 'n.d.'}{', pp. ' + pages if pages else ''}) | DOI: {doi_disp}")

                    bib_key = re.sub(r"[^A-Za-z0-9_]+", "_", f"{slug}_{yr or 'nd'}_{art_id}")[:64]
                    doi_clean = norm_doi(doi)
                    bib_lines = [
                        f"@article{{{bib_key},",
                        f"  title = {{{escape_bib(title)}}},",
                        f"  author = {{{escape_bib(authors or 'Unknown')}}},",
                        f"  journal = {{{escape_bib(jname)}}},",
                    ]
                    if yr:
                        bib_lines.append(f"  year = {{{yr}}},")
                    if v:
                        bib_lines.append(f"  volume = {{{escape_bib(v)}}},")
                    if i:
                        bib_lines.append(f"  number = {{{escape_bib(i)}}},")
                    if pages:
                        bib_lines.append(f"  pages = {{{escape_bib(pages)}}},")
                    if doi_clean:
                        bib_lines.append(f"  doi = {{{doi_clean}}},")
                    bib_lines.append("}")
                    bib_entries.append("\n".join(bib_lines))
                cl_md.append("")
        (jdir / "paywalled_references.md").write_text("\n".join(cl_md), encoding="utf-8")
        (jdir / "paywalled_references.bib").write_text("\n\n".join(bib_entries) + ("\n" if bib_entries else ""), encoding="utf-8")

        summary = {
            "query_name": qname,
            "resolved_name": jname,
            "category": cat,
            "issn_l": issn_l,
            "openalex_id": oa_id,
            "backend": backend,
            "harvest_status": status,
            "total_articles": total_count,
            "unique_oa_or_global_arxiv_urls": unique_oa_cnt,
            "local_arxiv_duplicates_skipped": arxiv_dup_cnt,
            "paywalled_only_articles": closed_only_cnt,
        }
        (jdir / "journal_summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")

        rel_oa = f"{cat}/{slug}/open_access_by_volume.md"
        rel_cl = f"{cat}/{slug}/paywalled_references.md"
        index_lines.append(
            f"| `{cat}` | {jname} | `{issn_l or 'n/a'}` | `{status}` | {total_count:,d} | {unique_oa_cnt:,d} | {arxiv_dup_cnt:,d} | {closed_only_cnt:,d} | [OA/arXiv]({rel_oa}) · [Paywalled]({rel_cl}) |"
        )

    index_lines.append("")
    index_lines.append(
        f"**Grand Total Indexed:** {g_tot:,d} articles — **{g_unique_oa:,d} Unique OA / Global arXiv Preprint URLs** | "
        f"**{g_arxiv_dup:,d} Local Stage-20 arXiv Duplicates (Skipped)** | **{g_closed_only:,d} Truly Paywalled (Listed w/ Reference + DOI + BibTeX)**."
    )
    (out_dir / "INDEX.md").write_text("\n".join(index_lines) + "\n", encoding="utf-8")
    print(f">>> Exported all-time per-journal catalogs (MD + CSV + BibTeX) & master dashboard -> {out_dir / 'INDEX.md'}", flush=True)


def main() -> None:
    signal.signal(signal.SIGINT, _on_signal)
    signal.signal(signal.SIGTERM, _on_signal)

    ap = argparse.ArgumentParser(description="Automated All-Time Journal Volume/Release Harvester + arXiv Deduplicator & Paywalled Cataloger")
    ap.add_argument("--catalog", type=Path, default=Path("journals_list.json"))
    ap.add_argument("--out-dir", type=Path, default=Path("journals_catalog"))
    ap.add_argument(
        "--arxiv-db",
        type=Path,
        default=Path(os.environ.get("ARXIV_DOMAINS_DIR", "/mnt/lab-hdd/lab-data/arxiv_domains")) / "manifest.sqlite",
        help="Path to local Stage 20 arXiv manifest.sqlite (also loads global secemp9 Parquet if present)",
    )
    ap.add_argument("--require-arxiv-downloaded", action="store_true", help="Only mark local duplicate if Stage 20 PDF/LaTeX is downloaded")
    ap.add_argument("--exclude-all-arxiv", action="store_true", help="API-level filter: add `has_arxiv:false` to skip ALL arXiv papers on OpenAlex")
    ap.add_argument("--api-key", default=os.environ.get("OPENALEX_API_KEY", ""), help="OpenAlex API key (prefer OPENALEX_API_KEY env var or --api-key-file)")
    ap.add_argument("--api-key-file", type=Path, default=None, help="Optional file containing your OpenAlex API key (auto-checks ~/.config/openalex_api_key)")
    ap.add_argument("--mailto", default=os.environ.get("CROSSREF_MAILTO", ""))
    ap.add_argument("--year-min", type=int, default=None, help="Optional start year (default: None = ALL-TIME history)")
    ap.add_argument("--year-max", type=int, default=None, help="Optional end year")
    ap.add_argument("--category", default="")
    ap.add_argument("--journal", default="")
    ap.add_argument("--per-page", type=int, default=100, help="Works per API page (OpenAlex documented max: 100)")
    ap.add_argument("--max-pages-per-journal", type=int, default=None)
    ap.add_argument("--rate-delay", type=float, default=0.25, help="Minimum seconds between serial API calls (default: 0.25s = max 4 req/s)")
    ap.add_argument("--max-wait", type=int, default=360, help="Max seconds to wait on HTTP 429 pacing/throttle before saving checkpoint & exiting (default: 360)")
    ap.add_argument("--check-budget", action="store_true", help="Query OpenAlex /rate-limit (free) and exit")
    ap.add_argument("--resolve-only", action="store_true")
    ap.add_argument("--dedup-only", action="store_true", help="Re-run local + global arXiv check offline (0 API calls)")
    ap.add_argument("--download-pdfs", action="store_true", help="Download ONLY unique OA / global-arXiv PDFs (never paywalled, skips local arXiv)")
    ap.add_argument("--skip-any-arxiv-url", action="store_true", help="When downloading PDFs, also skip remote arxiv.org URLs")
    ap.add_argument("--pdf-workers", type=int, default=1, help="PDF download workers (default: 1 = strictly sequential, zero concurrency)")
    ap.add_argument("--export-only", action="store_true")
    args = ap.parse_args()

    if args.api_key_file is not None:
        if not args.api_key_file.exists():
            raise SystemExit(f"!!! --api-key-file not found: {args.api_key_file}")
        args.api_key = args.api_key_file.read_text(encoding="utf-8").strip()
    elif not args.api_key:
        default_key_file = Path.home() / ".config/openalex_api_key"
        if default_key_file.exists():
            args.api_key = default_key_file.read_text(encoding="utf-8").strip()

    if args.check_budget:
        client = ApiClient(api_key=args.api_key, mailto=args.mailto, rate_delay=args.rate_delay, max_wait=30)
        info = client.get_json(f"{OPENALEX_BASE}/rate-limit")
        print(json.dumps(info, indent=2))
        return

    out_dir = args.out_dir.resolve()
    conn = init_db(out_dir / "journals_catalog.sqlite")

    if args.export_only:
        export_journal_reports(conn, out_dir)
        conn.close()
        return

    arxiv_idx = LocalArxivIndex(args.arxiv_db, require_downloaded=args.require_arxiv_downloaded)

    if args.dedup_only:
        run_offline_dedup_pass(conn, arxiv_idx)
        export_journal_reports(conn, out_dir)
        conn.close()
        return

    if args.download_pdfs and not args.api_key and conn.execute("SELECT COUNT(*) FROM articles").fetchone()[0] > 0:
        download_unique_oa_pdfs(conn, out_dir, workers=args.pdf_workers, skip_any_arxiv_url=args.skip_any_arxiv_url)
        export_journal_reports(conn, out_dir)
        conn.close()
        return

    if not args.api_key:
        print(
            "[WARN] No OPENALEX_API_KEY set (running on $0.10/day shared keyless allowance)! "
            "Export OPENALEX_API_KEY=... or save it to ~/.config/openalex_api_key (free $1/day at https://openalex.org/settings/api).",
            flush=True,
        )
    else:
        print(
            f">>> OpenAlex auth: Bearer API key loaded (strictly serial: 1 worker, rate_delay={args.rate_delay:.2f}s).",
            flush=True,
        )

    catalog = json.loads(args.catalog.read_text(encoding="utf-8"))
    client = ApiClient(api_key=args.api_key, mailto=args.mailto, rate_delay=args.rate_delay, max_wait=args.max_wait)

    for entry in catalog:
        cat, name, issn = entry["category"], entry["name"], entry.get("issn", "")
        if args.category and args.category.lower() not in cat.lower():
            continue
        if args.journal and args.journal.lower() not in name.lower():
            continue
        slug = slugify(name)
        existing = conn.execute("SELECT status, openalex_id, issn_l FROM sources WHERE slug = ?", (slug,)).fetchone()
        if existing and (existing[1] or existing[2]):
            continue
        print(f"[Resolve] Looking up '{name}'...", flush=True)
        src = resolve_source_openalex(client, name, issn=issn)
        if src:
            conn.execute(
                """
                INSERT OR REPLACE INTO sources (
                    slug, category, query_name, resolved_name, openalex_id, issn_l,
                    issns_json, is_oa, works_count, next_cursor, status, backend, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, '*', 'pending', 'openalex', ?)
                """,
                (
                    slug, cat, name, src.get("display_name") or name, src.get("id") or "",
                    src.get("issn_l") or ((src.get("issn") or [""])[0]),
                    json.dumps(src.get("issn") or []), 1 if src.get("is_oa") else 0,
                    int(src.get("works_count") or 0), time.time(),
                ),
            )
            conn.commit()
        else:
            cr = resolve_source_crossref(client, name, issn=issn)
            if cr:
                cr_issns = cr.get("ISSN") or []
                conn.execute(
                    """
                    INSERT OR REPLACE INTO sources (
                        slug, category, query_name, resolved_name, openalex_id, issn_l,
                        issns_json, is_oa, works_count, next_cursor, status, backend, updated_at
                    ) VALUES (?, ?, ?, ?, '', ?, ?, 0, 0, '*', 'pending', 'crossref', ?)
                    """,
                    (slug, cat, name, cr.get("title") or name, cr_issns[0] if cr_issns else "", json.dumps(cr_issns), time.time()),
                )
                conn.commit()
            else:
                conn.execute(
                    "INSERT OR REPLACE INTO sources (slug, category, query_name, resolved_name, status, error_msg, updated_at) VALUES (?, ?, ?, ?, 'unresolved', 'Not found', ?)",
                    (slug, cat, name, name, time.time()),
                )
                conn.commit()
        if _STOP_REQUESTED:
            break

    if not args.resolve_only and not _STOP_REQUESTED:
        rows = conn.execute(
            "SELECT slug, category, query_name, resolved_name, openalex_id, issn_l, next_cursor, status, backend "
            "FROM sources WHERE status IN ('pending', 'in_progress') ORDER BY category, query_name"
        ).fetchall()
        for src_row in rows:
            if _STOP_REQUESTED:
                break
            if args.category and args.category.lower() not in src_row[1].lower():
                continue
            if args.journal and args.journal.lower() not in (src_row[2] + " " + (src_row[3] or "")).lower():
                continue
            try:
                harvest_journal(
                    conn, client, src_row, arxiv_idx, args.year_min, args.year_max,
                    args.per_page, args.max_pages_per_journal, exclude_all_arxiv=args.exclude_all_arxiv,
                )
            except RuntimeError as exc:
                print(f"!!! Stopping cleanly: {exc}", flush=True)
                break

    if args.download_pdfs and not _STOP_REQUESTED:
        download_unique_oa_pdfs(conn, out_dir, workers=args.pdf_workers, skip_any_arxiv_url=args.skip_any_arxiv_url)

    export_journal_reports(conn, out_dir)
    conn.close()


if __name__ == "__main__":
    main()
