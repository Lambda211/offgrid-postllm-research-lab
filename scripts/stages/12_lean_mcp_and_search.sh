#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 12: LEAN-LSP-MCP, LOCAL LOOGLE INDEX & LEANEXPLORE LOCAL DB (SSD)
# ==============================================================================
if [[ "$STAGE_LEAN_MCP_AND_SEARCH" -eq 1 ]]; then
  echo ">>> [Stage 12/25] Installing isolated lean-lsp-mcp (SDK v2) & lean-explore-mcp (SDK v1), DBs, & local Loogle (backup-first)..."
  _LEAN12_RESTORED=0
  if restore_from_backup "srv_lab/envs/lean-mcp" "$SSD_ROOT/envs/lean-mcp" "uv env: lean-mcp (lean-lsp-mcp, MCP SDK v2)" && \
     restore_from_backup "srv_lab/envs/lean-explore-mcp" "$SSD_ROOT/envs/lean-explore-mcp" "uv env: lean-explore-mcp (lean-explore[local], MCP SDK v1)"; then
    restore_from_backup "srv_lab/lean/loogle-cache" "$LEAN_ROOT/loogle-cache" "Local Loogle index" || true
    restore_from_backup "srv_lab/lean/leanexplore-data" "$LEAN_ROOT/leanexplore-data" "LeanExplore local DB" || true
    restore_tarball_from_backup "$SSD_BACKUP_DIR/home/lean_explore.tar.zst" "$HOME" "LeanExplore cache (~/.lean_explore)" || true
    _LEAN12_RESTORED=1
  fi
  if [[ "$_LEAN12_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then

  # 12A. Isolated virtualenv for lean-lsp-mcp (requires MCP Python SDK >= 2.0 / mcp.server.mcpserver)
  [[ -d "$SSD_ROOT/envs/lean-mcp" ]] || uv venv "$SSD_ROOT/envs/lean-mcp" --python 3.12
  uv pip install --python "$SSD_ROOT/envs/lean-mcp/bin/python" --upgrade \
    "mcp>=2.0" lean-lsp-mcp

  # 12B. Isolated virtualenv for lean-explore[local] (requires MCP Python SDK 1.x / mcp.server.fastmcp)
  [[ -d "$SSD_ROOT/envs/lean-explore-mcp" ]] || uv venv "$SSD_ROOT/envs/lean-explore-mcp" --python 3.12
  uv pip install --python "$SSD_ROOT/envs/lean-explore-mcp/bin/python" \
    "lean-explore[local]" "mcp>=1.10,<2.0"

  cd "$SSD_ROOT/agents/repos"
  [[ -d lean-lsp-mcp ]] || git clone https://github.com/oOo0oOo/lean-lsp-mcp.git

  # Fetch local LeanExplore SQLite/FAISS/BM25 database (~1 GB -> ~/.lean_explore/cache/)
  "$SSD_ROOT/envs/lean-explore-mcp/bin/lean-explore" data fetch || \
    echo "!!! Run '$SSD_ROOT/envs/lean-explore-mcp/bin/lean-explore data fetch' interactively to cache semantic DB."

  # One-time online warmup so LeanExplore's HF embedding/reranker models cache into $HF_HOME
  echo "    Warming up local LeanExplore embedding/reranker models into $HF_HOME..."
  printf '%s\n%s\n%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"warmup","version":"0.1"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"search","arguments":{"query":"Cauchy Schwarz"}}}' \
  | HF_HOME="$HF_HOME" timeout 180 "$SSD_ROOT/envs/lean-explore-mcp/bin/lean-explore" mcp serve --backend local >/dev/null 2>&1 || true

  # Real one-time local Loogle warmup via JSON-RPC (builds Loogle binary & Mathlib index into $LEAN_ROOT/loogle-cache)
  echo "    Warming up local Loogle binary & Mathlib index for $LEAN_ROOT/master-workspace (may take a few minutes)..."
  printf '%s\n%s\n%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"warmup","version":"0.1"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"lean_loogle","arguments":{"query":"(?a -> ?b) -> List ?a -> List ?b","num_results":3}}}' \
  | ELAN_HOME="$ELAN_HOME" \
    PATH="$ELAN_HOME/bin:/usr/local/bin:/usr/bin:/bin" \
    LEAN_PROJECT_PATH="$LEAN_ROOT/master-workspace" \
    LEAN_LOG_LEVEL=WARNING \
    LEAN_LOOGLE_LOCAL=true \
    LEAN_LOOGLE_CACHE_DIR="$LEAN_ROOT/loogle-cache" \
    LEAN_MCP_DISABLED_TOOLS="lean_leansearch,lean_leanfinder,lean_hammer_premise" \
    timeout 900 "$SSD_ROOT/envs/lean-mcp/bin/lean-lsp-mcp" --loogle-local >/dev/null 2>&1 || true
  fi # end online Stage 12 fallback
fi

