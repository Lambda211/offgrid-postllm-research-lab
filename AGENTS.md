# Off-Grid Post-LLM & Formal Math Research Lab — Engineering Context (v43 Modular)

> **Purpose:** Complete architectural context, verified runtime invariants, known pitfalls, and next steps for continuing development in **VS Code / Antigravity** as a standalone Git repository.

---

## 1. Mission & Reference Hardware
- **Goal:** A 100% air-gapped Ubuntu research workstation for post-LLM ML/DL experimentation and Lean 4 formalization, powered by VS Code + Kilo Code + local NemoChonk 95B + 15+ local MCP servers.
- **Reference Hardware:** Ubuntu 24.04/26.04 LTS | **2x AMD Radeon AI PRO R9700 (`gfx1201`, 64 GB pooled VRAM)** + **96 GB System RAM** | Dual-drive default: **2 TB Boot SSD (`/srv/lab`)** + **12 TB Bulk HDD (`/mnt/lab-hdd/lab-data`)**. Single-disk machines (`--profile single-disk`), NVIDIA CUDA (`--gpu nvidia`), and CPU-only (`--gpu cpu`) are also auto-supported.
- **Critical AMD ROCm Invariant:** **NEVER** set `HSA_OVERRIDE_GFX_VERSION` on `gfx1201`. When compiling `llama.cpp`, use `-DGPU_TARGETS=gfx1201` (not deprecated `-DAMDGPU_TARGETS`) and omit `-DLLAMA_CURL=OFF` (removed in `llama.cpp` v1.0.0).
- **VRAM Isolation Invariant:** NemoChonk 95B owns GPU VRAM (`:8080`, Profile A `UD-Q4_K_XL` 100% VRAM or Profile B `UD-Q8_K_XL + mmproj-BF16` with `--n-cpu-moe 8`). All RAG/Qdrant/`BAAI/bge-m3` (`RESEARCH_MCP_DEVICE=cpu`), Lean 4, and MCP servers run strictly on CPU + System RAM (**0 GB VRAM**).

---

## 2. Modular Repository Layout (v43)

The monolithic `v42` script (12,221 lines) has been decomposed cleanly with **zero embedded Python heredocs** and **zero base64 archives**:

```text
offgrid-postllm-research-lab/
├── AGENTS.md                           # Master engineering context (this file)
├── .agent/rules/offgrid-lab-context.md # Antigravity workspace rule mirror
├── .vscode/                            # VS Code workspace settings & recommended extensions
├── .gitattributes                      # Enforces LF endings on .sh/.py/.md
├── scripts/
│   ├── setup_offgrid_postllm_lab.sh    # Top-level orchestrator (preserves all CLI flags & STAGE_* toggles)
│   ├── lib/common.sh                   # CLI parser, storage profiles, GPU detection, backup-first helpers, Qdrant/Conda utils
│   ├── stages/                         # 26 modular, standalone-runnable stage scripts (01_*.sh .. 25_*.sh)
│   ├── backup_ssd_to_hdd.sh            # Incremental SSD -> HDD disaster-recovery mirror
│   ├── setup_12tb_hdd.sh               # Secondary HDD partitioning/ext4/fstab setup
│   └── setup_stage25_journals.sh       # Standalone Stage 25 (171 journals) runner
├── python/
│   ├── mcp_servers/                    # lab_tools_mcp.py, local_docs_mcp.py, research_library_mcp.py, llm_trace_proxy.py
│   ├── harvesters/                     # fetch_papers.py, harvest_iclr_neurips.py, harvest_arxiv_domains.py,
│   │                                   # fetch_oapen_stem_books.py, harvest_mit_ocw.py, harvest_journals_catalog.py, journals_list.json
│   ├── indexers/                       # index_library.py, index_lean_vault.py, index_conferences.py,
│   │                                   # index_arxiv_domains.py, index_books.py
│   ├── curriculum/                     # repro_utils.py, compute_audit.py, stats_eval.py
│   └── tools/                          # test_all_mcps_verbose.py, verify_research_mcp_smoke.py,
│                                       # merge_vscode_settings.py, download_repro_lrgb.py, download_repro_ogbench.py, enable_blender_mcp.py
├── labs/                               # All 12 Mastery Labs (6 ICLR/NeurIPS ML labs + 6 Lean 4 labs)
├── audits/                             # audit_provisioner.py + Lean & ML static harnesses
└── docs/                               # ARCHITECTURE.md, STAGE_REFERENCE.md
```

### Running Provisioner vs. Individual Stages
```bash
# Full provisioner (identical top-level CLI to v42)
./scripts/setup_offgrid_postllm_lab.sh --profile dual-drive --gpu auto

# Run ANY single stage standalone (sources scripts/lib/common.sh automatically)
./scripts/stages/14_kilo_unified_config.sh --non-interactive
./scripts/stages/12_lean_mcp_and_search.sh --non-interactive
```

---

## 3. Verified Runtime Fixes & Invariants (DO NOT REGRESS)

1. **`llama.cpp` version for NemoChonk 95B:** Requires mainline `>= b13465` (`>= b13563` recommended). Always verify `which -a llama-server && llama-server --version` so stale binaries in `/usr/local/bin/` are replaced.
2. **Python `mcp` SDK v1 vs. v2 compatibility:**
   - Custom MCP servers (`python/mcp_servers/{lab_tools_mcp,local_docs_mcp,research_library_mcp}.py`) use a 3-way import shim: `mcp.server.fastmcp` -> `mcp.server.mcpserver.MCPServer` -> `fastmcp.FastMCP`.
   - Lean 4 MCP servers **MUST** stay in isolated virtualenvs because `lean-lsp-mcp` requires `mcp>=2.0` (`mcp.server.mcpserver`) while `lean-explore[local]` requires `mcp>=1.10,<2.0` (`mcp.server.fastmcp`):
     - `/srv/lab/envs/lean-mcp` -> `lean-lsp-mcp` (`mcp>=2.0`)
     - `/srv/lab/envs/lean-explore-mcp` -> `lean-explore[local]` (`mcp>=1.10,<2.0`, `HF_HOME`, `HF_HUB_OFFLINE=1`)
   - Local Loogle warmup in Stage 12 sends real JSON-RPC `initialize` -> `lean_loogle` (never `--loogle-local --help`).
3. **Node & SQLite MCP servers offline:** Never use `npx --offline` in Kilo Code configs (`memory`, `sequential-thinking`). Invoke Node MCPs directly as `["$NODE_BIN", "$NPM_CONFIG_PREFIX/bin/mcp-server-*"]` with `MEMORY_FILE_PATH="$SSD_ROOT/workspace/kilo_memory.json"`. `sqlite-local` uses the isolated Python PyPI `mcp-server-sqlite` venv (`$SSD_ROOT/envs/sqlite-mcp/bin/mcp-server-sqlite`, since `@modelcontextprotocol/server-sqlite` does not exist on npm).
4. **`git-repo` MCP:** Stage 14 initializes `$SSD_ROOT/workspace` as a Git repository with `.gitignore` (`mlflow.db*`, `mlflow.log`, `logs/`, `kilo_memory.json`, `__pycache__/`, `*.pyc`, `.venv/`) and an initial commit so `mcp-server-git` passes immediately.
5. **NemoChonk Mistral v15 `Unexpected tool call id` protection (`llm_trace_proxy.py`):**
   - `llm_trace_proxy.py` is configured in `~/.config/kilo/kilo.jsonc` as a **model provider** (`"provider"."local-llama-traced"` -> `http://127.0.0.1:8081/v1`), **NOT** an MCP server.
   - Launched by `/srv/lab/scripts/watch-agent-live.sh` with `NEMOCHONK_TOOL_ID_MODE=strict9` (default; set `=off` for pass-through debugging).
   - Deterministically maps all tool IDs to unique 9-char `[0-9A-Za-z]` base62 SHA-256 strings on both request histories and outgoing SSE/JSON responses, remaps unexpected IDs, quarantines compacted orphaned `role="tool"` results into safe `user` messages, retries transient upstream disconnects (`TRACE_UPSTREAM_RETRIES=3`), returns clean JSON `502` on outage, and logs full turn metadata (including non-streaming tool calls) to `/mnt/lab-hdd/lab-data/archives/rollouts/agent_traces_YYYY-MM-DD.jsonl`.
6. **Stage 25 (171 Scientific Journals):** Defaults to all-time history (`JOURNALS_YEAR_MIN=""`), serial non-concurrent OpenAlex harvesting (`--pdf-workers 1` default), free personal `OPENALEX_API_KEY` passed via Bearer header (never argv/URL), 3-layer local + global arXiv deduplication, and paywalled MD/CSV/BibTeX export.

---

## 4. Day-to-Day Commands & Verification

```bash
# 1. Run full static + functional repository audit (bash -n, AST, profiles, GPU, harvesters, proxy tests)
python3 audits/audit_provisioner.py

# 2. Start local loopback services (Qdrant :6333, Kiwix :8088, DevDocs :9292, MLflow :5000)
/srv/lab/scripts/start-local-services.sh

# 3. Start NemoChonk 95B (:8080) + Live Trace & strict9 Tool-ID Proxy (:8081)
/srv/lab/scripts/start-nemochonk-profile-A-vram.sh high
/srv/lab/scripts/watch-agent-live.sh

# 4. Run exhaustive verbose MCP server audit (all tiers)
python3 python/tools/test_all_mcps_verbose.py --save-report /tmp/mcp_audit_report.md

# 5. Refresh HDD disaster-recovery backup
/srv/lab/scripts/backup-ssd-to-hdd.sh
```

### Runtime Log Locations
- `llama-server`: `/mnt/lab-hdd/lab-data/archives/rollouts/llama-server.log` (view with `less -R +G`)
- Agent traces (JSONL): `/mnt/lab-hdd/lab-data/archives/rollouts/agent_traces_YYYY-MM-DD.jsonl`
- MCP activity log: `/srv/lab/workspace/logs/mcp_activity.log`

---

## 5. Pending Decisions & Next Steps in Antigravity / VS Code
1. **Default provider decision:** Decide whether to keep `local-llama` (`:8080`) and `local-llama-traced` (`:8081`) side-by-side or set `local-llama-traced` as Kilo Code's default model/provider in `~/.config/kilo/kilo.jsonc` (and optionally auto-start `llm_trace_proxy.py` inside `start-local-services.sh`).
2. **NemoChonk chat template tuning:** Verify live multi-step MCP loops with `jackjusko/NemoChonk-Nano-95B-Chat-Template` (`--jinja --chat-template-file ... --reasoning-format deepseek --reasoning-effort high`) through `:8081` (`strict9`), and test `--no-chat-input-special` if tool outputs containing literal `[ARGS]` trigger special-token issues.
3. **Ongoing development:** Add new stages under `scripts/stages/`, new MCP tools/indexers under `python/`, and keep `audits/audit_provisioner.py` green in CI.
