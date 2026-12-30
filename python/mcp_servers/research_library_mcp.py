"""
Offline Local Research Library MCP Server (0 GB VRAM — strictly CPU + System RAM).
Provides semantic search AND direct full-text reading across:
  1. Curated 5-year LLM/LRM landmark library (raw LaTeX + PDFs)
  2. 5-year ICLR & NeurIPS (2022-2026) conference archive (~40K papers + local GitHub repos)
  3. 15-year 19-category arXiv math/physics/opt/logic vault (~500K-600K papers)
"""
import json
import os
import re
import sqlite3
import threading
from pathlib import Path

try:
    from mcp.server.fastmcp import FastMCP  # mcp < 2.0
except ImportError:
    try:
        from mcp.server.mcpserver import MCPServer as FastMCP  # mcp >= 2.0
    except ImportError:
        from fastmcp import FastMCP
from qdrant_client import QdrantClient

SSD_ROOT = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
DATA_ROOT = Path(os.environ.get("DATA_ROOT", "/mnt/lab-hdd/lab-data"))
LIB_ROOT = Path(os.environ.get("LIB_ROOT", str(SSD_ROOT / "library")))
MODELS_DIR = Path(os.environ.get("MODELS_DIR", str(SSD_ROOT / "models")))
CONFERENCES_DIR = Path(os.environ.get("CONFERENCES_DIR", str(SSD_ROOT / "conferences")))
ARXIV_DOMAINS_DIR = Path(os.environ.get("ARXIV_DOMAINS_DIR", str(SSD_ROOT / "arxiv-domains")))
BOOKS_DIR = Path(os.environ.get("BOOKS_DIR", str(SSD_ROOT / "books")))
QDRANT_URL = os.environ.get("QDRANT_URL", "http://127.0.0.1:6333")
EMBED_DEVICE = os.environ.get("RESEARCH_MCP_DEVICE", "cpu")  # Pinned to CPU so 64 GB VRAM stays 100% free for NemoChonk

MCP_LOG_FILE = Path(os.environ.get("MCP_ACTIVITY_LOG", str(SSD_ROOT / "workspace/logs/mcp_activity.log")))
MCP_VERBOSE = os.environ.get("MCP_VERBOSE", "1") == "1"


def _log_mcp(tool_name: str, detail: str, elapsed_ms: float | None = None) -> None:
    try:
        MCP_LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
        stamp = __import__("time").strftime("%Y-%m-%d %H:%M:%S")
        dur = f" ({elapsed_ms:.0f} ms)" if elapsed_ms is not None else ""
        line = f"[{stamp}] [MCP:local-research-library] {tool_name}{dur} | {detail}\n"
        with open(MCP_LOG_FILE, "a", encoding="utf-8") as f:
            f.write(line)
        if MCP_VERBOSE:
            __import__("sys").stderr.write(line)
            __import__("sys").stderr.flush()
    except Exception:
        pass


mcp = FastMCP("local-research-library")

_embedder = None
_embedder_lock = threading.Lock()
_client = None


def _get_client() -> QdrantClient:
    global _client
    if _client is None:
        _client = QdrantClient(url=QDRANT_URL, timeout=60)
    return _client


def _get_embedder():
    """Lazy-load BAAI/bge-m3 strictly on CPU so MCP startup is instant and uses 0 GB VRAM."""
    global _embedder
    if _embedder is None:
        with _embedder_lock:
            if _embedder is None:
                from sentence_transformers import SentenceTransformer

                model_dir = MODELS_DIR / "embeddings/bge-m3"
                _embedder = SentenceTransformer(
                    str(model_dir),
                    device=EMBED_DEVICE,
                    local_files_only=True,
                )
    return _embedder


def _is_allowed_local_path(p: Path) -> bool:
    try:
        resolved = p.resolve()
    except Exception:
        return False
    allowed_roots = [SSD_ROOT.resolve(), DATA_ROOT.resolve()]
    return any(resolved == r or r in resolved.parents for r in allowed_roots)


@mcp.tool()
def search_papers(query: str, top_k: int = 6) -> str:
    """Semantic search over the curated 39-paper LLM/LRM library (raw LaTeX equations & PDFs)."""
    _log_mcp("search_papers", f"query={query!r} top_k={top_k}")
    client = _get_client()
    col = "llm_lrm_research_library"
    if not client.collection_exists(col):
        return f"Collection '{col}' not found at {QDRANT_URL}. Ensure lab-qdrant is running and Stage 13 completed."
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    hits = client.query_points(collection_name=col, query=vec, limit=top_k).points
    out = []
    for h in hits:
        p = h.payload
        out.append(
            f"[{p['arxiv_id']} | {p['title']} ({p['published']}) | fmt={p['source_fmt']} | score={h.score:.3f}]\n"
            f"{p['text']}\n---"
        )
    return "\n".join(out) if out else f"No matches for '{query}'."


@mcp.tool()
def list_library_catalog() -> str:
    """List all curated landmark papers, arXiv IDs, and cloned reproduction repos."""
    cat_file = LIB_ROOT / "catalog.json"
    if not cat_file.exists():
        return f"Catalog not found at {cat_file}. Run Stage 13 first."
    catalog = json.loads(cat_file.read_text())
    repos = sorted(p.name for p in (LIB_ROOT / "repos").iterdir() if p.is_dir())
    lines = ["=== CURATED LANDMARK PAPERS ==="]
    lines += [f"- {c['arxiv_id']} ({c['published']}): {c['title']} -> {c['latex_dir']}" for c in catalog]
    lines += [f"\n=== CLONED REPRO REPOS ({LIB_ROOT}/repos) ==="]
    lines += [f"- {r}" for r in repos]
    return "\n".join(lines)


@mcp.tool()
def search_conferences(query: str, venue_filter: str = "", year_min: int = 1987, top_k: int = 8) -> str:
    """Semantic search over the complete offline NeurIPS (1987-2026) & ICLR (2013-2026) archive (~56.5K papers + local GitHub paths)."""
    _log_mcp("search_conferences", f"query={query!r} venue={venue_filter!r} year>={year_min} top_k={top_k}")
    client = _get_client()
    col = "iclr_neurips_2022_2026"
    if not client.collection_exists(col):
        return "Conference index not built yet. Run Stage 18 (STAGE_ICLR_NEURIPS_ARCHIVE=1) first."
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    hits = client.query_points(collection_name=col, query=vec, limit=max(top_k * 3, 24)).points
    vf = venue_filter.lower().strip()
    out = []
    for h in hits:
        p = h.payload
        if int(p.get("year", 0)) < year_min:
            continue
        if vf and vf not in str(p.get("venue", "")).lower():
            continue
        repos = ", ".join(p.get("local_repos", [])[:3]) or "none"
        out.append(
            f"[{p.get('venue')} {p.get('year')} | {p.get('decision', '')} | score={h.score:.3f}]\n"
            f"Title: {p.get('title')}\n"
            f"PDF: {p.get('pdf_path', 'n/a')} | Local Repos: {repos}\n"
            f"{p.get('text', '')[:1200]}\n---"
        )
        if len(out) >= top_k:
            break
    return "\n".join(out) if out else f"No matching conference papers for '{query}'."


@mcp.tool()
def conference_vault_stats() -> str:
    """Return offline counts of harvested ICLR/NeurIPS 2022-2026 papers, PDFs, and cloned GitHub repos."""
    db_path = CONFERENCES_DIR / "manifest.sqlite"
    if not db_path.exists():
        return f"Conference manifest DB not found at {db_path}. Run Stage 18 first."
    conn = sqlite3.connect(str(db_path))
    rows = conn.execute(
        "SELECT venue, year, COUNT(*), SUM(pdf_downloaded) FROM papers GROUP BY venue, year ORDER BY venue, year"
    ).fetchall()
    repo_stats = conn.execute(
        "SELECT status, COUNT(*) FROM repos GROUP BY status ORDER BY status"
    ).fetchall()
    conn.close()
    lines = ["=== FULL-HISTORY NEURIPS (1987-2026) & ICLR (2013-2026) HARVESTED PAPERS ==="]
    total_p, total_pdf = 0, 0
    for venue, yr, cnt, pdfs in rows:
        pdfs = pdfs or 0
        total_p += cnt
        total_pdf += pdfs
        lines.append(f"- {venue} {yr}: {cnt} papers ({pdfs} PDFs on HDD)")
    lines.append(f"TOTAL: {total_p} papers | {total_pdf} PDFs")
    lines.append("\n=== LOCAL GITHUB REPOSITORIES ===")
    for status, cnt in repo_stats:
        lines.append(f"- {status}: {cnt}")
    return "\n".join(lines)


@mcp.tool()
def search_arxiv_domains(query: str, category: str = "", year_min: int = 1991, top_k: int = 8) -> str:
    """Semantic search over the full-history (1991-2026) 43-category arXiv vault (36 core math/physics/OA/operads/TQFT/AQFT/topos/model-theory/materials/analysis/topo/NT/SP/prob/stats/opt/logic + 7 extended: gr-qc, hep-ph, math.CO, math.AC, math.GR, cs.LG, stat.ML)."""
    _log_mcp("search_arxiv_domains", f"query={query!r} cat={category!r} year>={year_min} top_k={top_k}")
    from qdrant_client.models import FieldCondition, Filter, MatchValue, Range

    client = _get_client()
    col = "arxiv_qft_ag_hott_2012_2026"
    if not client.collection_exists(col):
        return "arXiv domain index not built yet. Run Stage 20 (STAGE_PHYSICS_MATH_ARCHIVE=1) first."
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    must = [FieldCondition(key="year", range=Range(gte=year_min))]
    cat = category.strip()
    if cat:
        must.append(FieldCondition(key="primary_category", match=MatchValue(value=cat)))
    hits = client.query_points(
        collection_name=col,
        query=vec,
        query_filter=Filter(must=must),
        limit=top_k,
    ).points
    out = []
    for h in hits:
        p = h.payload
        out.append(
            f"[arXiv:{p.get('arxiv_id')} | {p.get('primary_category')} ({p.get('year')}) | score={h.score:.3f}]\n"
            f"Title: {p.get('title')}\n"
            f"PDF: {p.get('pdf_path', 'n/a')} | LaTeX Parquet: {p.get('latex_parquet', 'n/a')}\n"
            f"{p.get('text', '')[:1200]}\n---"
        )
    return "\n".join(out) if out else f"No matching papers for '{query}'."


@mcp.tool()
def arxiv_domains_stats() -> str:
    """Return offline counts of the 15-year 36-category arXiv math/physics/OA/operads/TQFT/AQFT/topos/model-theory/materials/analysis/topo/NT/SP/prob/stats/opt/logic vault."""
    db_path = ARXIV_DOMAINS_DIR / "manifest.sqlite"
    if not db_path.exists():
        return f"arXiv domains manifest DB not found at {db_path}. Run Stage 20 first."
    conn = sqlite3.connect(str(db_path))
    rows = conn.execute(
        "SELECT primary_category, COUNT(*), SUM(pdf_downloaded), SUM(has_latex) "
        "FROM papers GROUP BY primary_category ORDER BY COUNT(*) DESC"
    ).fetchall()
    conn.close()
    lines = ["=== FULL-HISTORY (1991-2026) ARXIV 43-CATEGORY MATH / PHYSICS / ML / THEORY VAULT ==="]
    tp = tpdf = ttex = 0
    for cat, cnt, pdfs, texs in rows:
        pdfs = pdfs or 0
        texs = texs or 0
        tp += cnt
        tpdf += pdfs
        ttex += texs
        lines.append(f"- {cat:12s}: {cnt:7,d} papers | {pdfs:7,d} PDFs | {texs:7,d} w/ LaTeX Parquet")
    lines.append(f"TOTAL        : {tp:7,d} papers | {tpdf:7,d} PDFs | {ttex:7,d} w/ LaTeX Parquet")
    return "\n".join(lines)


@mcp.tool()
def read_arxiv_latex(arxiv_id: str, section_query: str = "", max_chars: int = 24000) -> str:
    """Read exact raw LaTeX source (equations, theorems, proofs) for an arXiv ID from local ZSTD Parquet on 12 TB HDD."""
    import duckdb

    clean_id = re.sub(r"v\d+$", "", arxiv_id.strip().replace("arXiv:", ""))
    db_path = ARXIV_DOMAINS_DIR / "manifest.sqlite"
    if not db_path.exists():
        return f"Manifest DB missing at {db_path}. Run Stage 20 first."

    conn = sqlite3.connect(str(db_path))
    row = conn.execute(
        "SELECT title, primary_category, year, latex_parquet, pdf_path FROM papers WHERE arxiv_id = ?",
        (clean_id,),
    ).fetchone()
    conn.close()
    if not row:
        return f"arXiv ID '{clean_id}' not found in {db_path}."
    title, pcat, year, pq_path, pdf_path = row
    if not pq_path or not Path(pq_path).exists():
        return (
            f"No local LaTeX Parquet cached for {clean_id} ({title}). "
            f"Use read_paper_pdf on '{pdf_path}' instead."
        )

    dcon = duckdb.connect()
    cols = [r[0] for r in dcon.execute(f"DESCRIBE SELECT * FROM read_parquet('{pq_path}')").fetchall()]
    col_map = {c.lower(): c for c in cols}
    id_c = col_map.get("arxiv_id") or col_map.get("id") or col_map.get("paper_id")
    tex_c = (
        col_map.get("latex")
        or col_map.get("source")
        or col_map.get("text")
        or col_map.get("content")
        or col_map.get("tex")
    )
    if not id_c or not tex_c:
        return f"Unexpected columns in {pq_path}: {cols}"

    res = dcon.execute(
        f"SELECT \"{tex_c}\" FROM read_parquet('{pq_path}') "
        f"WHERE replace(regexp_replace(CAST(\"{id_c}\" AS VARCHAR), 'v[0-9]+$', ''), '_', '/') = ? "
        f"   OR regexp_replace(CAST(\"{id_c}\" AS VARCHAR), 'v[0-9]+$', '') = ? LIMIT 1",
        [clean_id, clean_id],
    ).fetchone()
    dcon.close()
    if not res or not res[0]:
        return f"LaTeX row empty for {clean_id}; fall back to read_paper_pdf('{pdf_path}')."

    tex = str(res[0])
    header = f"[arXiv:{clean_id} | {pcat} ({year}) | {title} | len={len(tex):,d} chars]\n"
    sq = section_query.strip().lower()
    if sq:
        pos = tex.lower().find(sq)
        if pos != -1:
            start = max(0, pos - 1200)
            snippet = tex[start : start + max_chars]
            return f"{header}[Matched '{section_query}' at offset {pos:,d}]\n{snippet}"
        return f"{header}[Keyword '{section_query}' not found; showing opening]\n{tex[:max_chars]}"
    return f"{header}{tex[:max_chars]}"


@mcp.tool()
def read_paper_pdf(pdf_path: str, start_page: int = 1, end_page: int = 6, max_chars: int = 24000) -> str:
    """Extract readable text from pages [start_page..end_page] (1-indexed) of any local conference or arXiv PDF."""
    import fitz

    p = Path(pdf_path)
    if not _is_allowed_local_path(p):
        return f"Access denied: '{pdf_path}' is outside allowed lab directories ({SSD_ROOT}, {DATA_ROOT})."
    if not p.exists() or p.suffix.lower() != ".pdf":
        return f"PDF not found at '{pdf_path}'."

    doc = fitz.open(str(p))
    total_pages = len(doc)
    s = max(1, start_page)
    e = min(total_pages, max(s, end_page))
    chunks = [f"[PDF: {p.name} | pages {s}-{e} of {total_pages}]"]
    total_len = 0
    for pg in range(s - 1, e):
        page_txt = doc[pg].get_text()
        block = f"\n--- Page {pg + 1} ---\n{page_txt}"
        if total_len + len(block) > max_chars:
            chunks.append(block[: max(0, max_chars - total_len)] + "\n...[truncated]...")
            break
        chunks.append(block)
        total_len += len(block)
    doc.close()
    return "\n".join(chunks)


@mcp.tool()
def search_lean_vault(query: str, repo_filter: str = "", top_k: int = 8) -> str:
    """Semantic search over all ~55+ local Lean 4 formalization repos (theorems, lemmas, defs, structures, file paths & line numbers)."""
    _log_mcp("search_lean_vault", f"query={query!r} repo={repo_filter!r} top_k={top_k}")
    from qdrant_client.models import FieldCondition, Filter, MatchValue

    client = _get_client()
    col = "lean4_formal_vault"
    if not client.collection_exists(col):
        return f"Collection '{col}' not built yet. Run: conda run -n lab-library-mcp python {LIB_ROOT}/index_lean_vault.py"
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    qfilter = None
    rf = repo_filter.strip()
    if rf:
        qfilter = Filter(must=[FieldCondition(key="repo", match=MatchValue(value=rf))])
    hits = client.query_points(collection_name=col, query=vec, query_filter=qfilter, limit=top_k).points
    out = []
    for h in hits:
        p = h.payload
        out.append(
            f"[{p.get('repo')} | {p.get('kind')} {p.get('name')} | {p.get('file_path')}:{p.get('line')} | score={h.score:.3f}]\n"
            f"{p.get('text', '')[:1200]}\n---"
        )
    return "\n".join(out) if out else f"No matching Lean 4 declarations for '{query}'."


@mcp.tool()
def list_lean_vaults() -> str:
    """List all installed local Lean 4 formalization repositories across Tier-1 (SSD prebuilt) and Tier-2 (HDD domain vaults)."""
    lean_root = Path(os.environ.get("LEAN_ROOT", str(SSD_ROOT / "lean")))
    t1 = lean_root / "libraries"
    t2 = Path(os.environ.get("LEAN_DOMAIN_VAULTS_HDD", str(DATA_ROOT / "lean/domain-vaults")))
    lines = ["=== TIER 1 LEAN 4 VAULTS (PREBUILT ON 2 TB SSD) ==="]
    if t1.exists():
        lines += [f"- {p.name} -> {p}" for p in sorted(t1.iterdir()) if p.is_dir()]
    lines.append("\n=== TIER 2 LEAN 4 DOMAIN VAULTS (12 TB HDD, SEARCHABLE VIA search_lean_vault) ===")
    if t2.exists():
        lines += [f"- {p.name} -> {p}" for p in sorted(t2.iterdir()) if p.is_dir()]
    return "\n".join(lines)


@mcp.tool()
def search_books(query: str, source_tier: str = "", domain: str = "", top_k: int = 8) -> str:
    """Semantic search across all open-access AND personal scientific books (PDF/EPUB/Markdown/LaTeX) indexed in Qdrant."""
    _log_mcp("search_books", f"query={query!r} tier={source_tier!r} domain={domain!r} top_k={top_k}")
    from qdrant_client.models import FieldCondition, Filter, MatchValue

    client = _get_client()
    col = "scientific_books_library"
    if not client.collection_exists(col):
        return (
            "Collection 'scientific_books_library' not built yet. "
            "Drop your books into /srv/lab/books/personal/ and run Stage 24 or /srv/lab/scripts/index-personal-books.sh."
        )
    vec = _get_embedder().encode([query], normalize_embeddings=True)[0].tolist()
    must = []
    if source_tier.strip():
        must.append(FieldCondition(key="source_tier", match=MatchValue(value=source_tier.strip())))
    if domain.strip():
        must.append(FieldCondition(key="domain", match=MatchValue(value=domain.strip())))
    qfilter = Filter(must=must) if must else None
    hits = client.query_points(collection_name=col, query=vec, query_filter=qfilter, limit=top_k).points
    out = []
    for h in hits:
        p = h.payload
        pg_info = f"pp. {p.get('page_start', '?')}-{p.get('page_end', '?')}" if p.get("page_start") else f"chunk {p.get('chunk_idx', 0)}"
        out.append(
            f"[{p.get('source_tier', 'book')} | {p.get('domain', '')} | {p.get('book_title', '')} | {pg_info} | score={h.score:.3f}]\n"
            f"Path: {p.get('file_path', 'n/a')}\n"
            f"{p.get('text', '')[:1400]}\n---"
        )
    return "\n".join(out) if out else f"No matching book passages for '{query}'."


@mcp.tool()
def list_books(source_tier: str = "", filter_term: str = "") -> str:
    """List all indexed open-access and personal scientific books stored on the 12 TB HDD."""
    state_db = LIB_ROOT / "index_state.sqlite"
    if not state_db.exists():
        return f"Book index DB not found at {state_db}. Run Stage 24 or /srv/lab/scripts/index-personal-books.sh first."
    conn = sqlite3.connect(str(state_db))
    tbl_ok = conn.execute(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='books_done'"
    ).fetchone()
    if not tbl_ok:
        conn.close()
        return "No books indexed yet. Run Stage 24 or /srv/lab/scripts/index-personal-books.sh."
    rows = conn.execute(
        "SELECT source_tier, domain, book_title, page_count, chunk_count, file_path "
        "FROM books_done ORDER BY source_tier, domain, book_title"
    ).fetchall()
    conn.close()
    st_f = source_tier.strip().lower()
    ft = filter_term.strip().lower()
    lines = ["=== INDEXED SCIENTIFIC BOOKS (OPEN-ACCESS + PERSONAL) ==="]
    shown = 0
    for tier, dom, title, pages, chunks, fpath in rows:
        if st_f and st_f != str(tier).lower():
            continue
        if ft and ft not in str(title).lower() and ft not in str(dom).lower() and ft not in str(fpath).lower():
            continue
        lines.append(f"- [{tier}/{dom}] {title} ({pages} pages, {chunks} chunks) -> {fpath}")
        shown += 1
    lines.append(f"TOTAL SHOWN: {shown} book(s)")
    return "\n".join(lines)


@mcp.tool()
def read_book_pages(book_path: str, start_page: int = 1, end_page: int = 8, max_chars: int = 24000) -> str:
    """Read exact pages [start_page..end_page] (1-indexed) from any local PDF, EPUB, Markdown, or text book."""
    import fitz

    p = Path(book_path)
    if not _is_allowed_local_path(p):
        return f"Access denied: '{book_path}' is outside allowed lab directories ({SSD_ROOT}, {DATA_ROOT})."
    if not p.exists():
        return f"Book not found at '{book_path}'."

    ext = p.suffix.lower()
    if ext in {".pdf", ".epub", ".xps", ".fb2"}:
        doc = fitz.open(str(p))
        total_pages = len(doc)
        s = max(1, start_page)
        e = min(total_pages, max(s, end_page))
        chunks = [f"[Book: {p.name} | pages {s}-{e} of {total_pages}]"]
        total_len = 0
        for pg in range(s - 1, e):
            page_txt = doc[pg].get_text()
            block = f"\n--- Page {pg + 1} ---\n{page_txt}"
            if total_len + len(block) > max_chars:
                chunks.append(block[: max(0, max_chars - total_len)] + "\n...[truncated]...")
                break
            chunks.append(block)
            total_len += len(block)
        doc.close()
        return "\n".join(chunks)

    raw = p.read_text(encoding="utf-8", errors="ignore")
    offset = max(0, (start_page - 1) * 3000)
    return f"[Book: {p.name} | chars {offset}-{offset + max_chars} of {len(raw):,d}]\n" + raw[offset : offset + max_chars]


if __name__ == "__main__":
    mcp.run()
