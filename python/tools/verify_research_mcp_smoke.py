#!/usr/bin/env python3
"""Smoke-test research_library_mcp.py with strict CPU-only lazy bge-m3 embedding (0 GB VRAM)."""
import os
import sys
from pathlib import Path

ssd_root = Path(os.environ.get("SSD_ROOT", "/srv/lab"))
sys.path.insert(0, str(ssd_root / "agents/mcp_servers"))
import research_library_mcp as m  # noqa: E402

print("Embedder loaded on init? ->", m._embedder is not None, "(expected False = lazy)")
print(m.conference_vault_stats()[:400])
print(m.arxiv_domains_stats()[:400])
print("Sample curated search:")
print(m.search_papers("GRPO reinforcement learning reasoning", top_k=2)[:500])
if m._embedder is not None:
    print("Embedder device after query ->", m._embedder.device)
