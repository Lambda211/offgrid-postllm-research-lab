import json
import os
import re
import urllib.parse
import urllib.request
from html import unescape
try:
    from mcp.server.fastmcp import FastMCP  # mcp < 2.0
except ImportError:
    try:
        from mcp.server.mcpserver import MCPServer as FastMCP  # mcp >= 2.0
    except ImportError:
        from fastmcp import FastMCP

KIWIX_URL = os.environ.get("KIWIX_URL", "http://127.0.0.1:8088").rstrip("/")
DEVDOCS_URL = os.environ.get("DEVDOCS_URL", "http://127.0.0.1:9292").rstrip("/")

mcp = FastMCP("local-docs-mcp")


def _strip_html(raw: str, max_chars: int = 8000) -> str:
    text = re.sub(r"<(script|style)[^>]*>.*?</\1>", " ", raw, flags=re.S | re.I)
    text = re.sub(r"<[^>]+>", " ", text)
    text = re.sub(r"\s+", " ", unescape(text)).strip()
    return text[:max_chars]


@mcp.tool()
def search_kiwix(query: str, max_results: int = 8) -> str:
    """Search local offline Kiwix ZIM archives (Wikipedia, StackOverflow, Math/Stats/CS SE, ArchWiki)."""
    params = urllib.parse.urlencode({"pattern": query, "pageLength": max_results})
    url = f"{KIWIX_URL}/search?{params}"
    try:
        with urllib.request.urlopen(url, timeout=15) as resp:
            html = resp.read().decode("utf-8", errors="ignore")
        links = re.findall(r'<a[^>]+href="(/[^"]+)"[^>]*>(.*?)</a>', html, flags=re.S)
        results = []
        seen = set()
        for href, title_html in links:
            if href.startswith("/search") or href in seen:
                continue
            title = _strip_html(title_html, 200)
            if not title or len(title) < 2:
                continue
            seen.add(href)
            results.append(f"- {title} -> {href}")
            if len(results) >= max_results:
                break
        return "\n".join(results) if results else f"No Kiwix hits for '{query}'. Ensure start-local-services.sh is running."
    except Exception as exc:
        return f"Kiwix unreachable at {KIWIX_URL} ({exc}). Start it with /srv/lab/scripts/start-local-services.sh."


@mcp.tool()
def read_kiwix_page(path: str, max_chars: int = 10000) -> str:
    """Fetch and clean text from a local Kiwix article path returned by search_kiwix."""
    clean_path = "/" + path.lstrip("/")
    url = f"{KIWIX_URL}{clean_path}"
    try:
        with urllib.request.urlopen(url, timeout=15) as resp:
            html = resp.read().decode("utf-8", errors="ignore")
        return _strip_html(html, max_chars=max_chars)
    except Exception as exc:
        return f"Failed to read {url}: {exc}"


@mcp.tool()
def list_devdocs_catalog(filter_term: str = "") -> str:
    """List available offline API documentation sets hosted on local DevDocs (127.0.0.1:9292)."""
    url = f"{DEVDOCS_URL}/docs.json"
    try:
        with urllib.request.urlopen(url, timeout=10) as resp:
            docs = json.loads(resp.read().decode("utf-8", errors="ignore"))
        ft = filter_term.lower().strip()
        lines = []
        for d in docs:
            slug = d.get("slug", "")
            name = d.get("name", "")
            ver = d.get("version", "")
            if not ft or ft in slug.lower() or ft in name.lower():
                lines.append(f"- {slug}: {name} ({ver})")
        return "\n".join(lines[:60]) if lines else "No matching DevDocs entries."
    except Exception as exc:
        return f"DevDocs unreachable at {DEVDOCS_URL} ({exc}). Start it with /srv/lab/scripts/start-local-services.sh."


@mcp.tool()
def search_devdocs_index(doc_slug: str, query: str, max_results: int = 12) -> str:
    """Search symbols/entries inside a specific local DevDocs docset (e.g. 'python~3.12', 'cpp', 'rust', 'haskell~9')."""
    url = f"{DEVDOCS_URL}/docs/{doc_slug}/index.json"
    try:
        with urllib.request.urlopen(url, timeout=10) as resp:
            idx = json.loads(resp.read().decode("utf-8", errors="ignore"))
        q = query.lower().strip()
        hits = []
        for entry in idx.get("entries", []):
            name = entry.get("name", "")
            path = entry.get("path", "")
            if q in name.lower() or q in path.lower():
                hits.append(f"- {name} -> /docs/{doc_slug}/{path}.html")
                if len(hits) >= max_results:
                    break
        return "\n".join(hits) if hits else f"No matches for '{query}' in DevDocs '{doc_slug}'."
    except Exception as exc:
        return f"Failed to query {url}: {exc}"


if __name__ == "__main__":
    mcp.run()
