#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 13: 5-YEAR LANDMARK LLM/LRM LIBRARY (PDF/TEX ON HDD, QDRANT ON SSD)
# ==============================================================================
if [[ "$STAGE_RESEARCH_LIBRARY" -eq 1 ]]; then
  echo ">>> [Stage 13/25] Restoring/building LLM/LRM library, repro repos & Qdrant vector DB (backup-first)..."
  load_conda
  _LIB_RESTORED=0
  if backup_has_dir "srv_lab/library/qdrant_storage"; then
    docker stop lab-qdrant >/dev/null 2>&1 || true
    restore_from_backup "srv_lab/library" "$LIB_ROOT" "Qdrant Vector DB, SQLite Checkpoints & Repro Repos"       --exclude='pdfs' --exclude='latex_src' && _LIB_RESTORED=1 || true
  fi

  install_python_asset "harvesters/fetch_papers.py" "$LIB_ROOT/fetch_papers.py"

  if [[ "$STAGE_13A_FETCH_PAPERS" -eq 1 ]]; then
    if [[ "$OFFLINE_ONLY" -eq 1 && -f "$LIB_ROOT/catalog.json" ]]; then
      echo "    [Stage 13A] Restored catalog.json from backup (OFFLINE_ONLY=1; skipping online arXiv fetch)."
    elif [[ "$OFFLINE_ONLY" -ne 1 ]]; then
      echo "    [Stage 13A] Fetching 39 curated LLM/LRM papers (resumable; skips existing files)..."
      PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/fetch_papers.py"
    fi
  else
    echo "    [Stage 13A] Skipped (STAGE_13A_FETCH_PAPERS=0)"
  fi

  if [[ "$STAGE_13B_CLONE_REPROS" -eq 1 && "$OFFLINE_ONLY" -ne 1 ]]; then
    echo "    [Stage 13B] Cloning 13 landmark LLM/LRM reproduction repos (skips existing)..."
    cd "$LIB_ROOT/repos"
    REPRO_REPOS=(
      "https://github.com/volcengine/verl.git"
      "https://github.com/huggingface/open-r1.git"
      "https://github.com/simplescaling/s1.git"
      "https://github.com/GAIR-NLP/LIMO.git"
      "https://github.com/Unakar/Logic-RL.git"
      "https://github.com/facebookresearch/coconut.git"
      "https://github.com/ML-GSAI/LLaDA.git"
      "https://github.com/dllm-reasoning/d1.git"
      "https://github.com/deepseek-ai/DeepSeek-V3.git"
      "https://github.com/facebookresearch/blt.git"
      "https://github.com/state-spaces/mamba.git"
      "https://github.com/EleutherAI/lm-evaluation-harness.git"
      "https://github.com/Dao-AILab/flash-attention.git"
    )
    for url in "${REPRO_REPOS[@]}"; do
      name="$(basename "$url" .git)"
      [[ -d "$name" ]] || git clone --depth 1 "$url" || echo "!!! Failed to clone $url"
    done
  else
    echo "    [Stage 13B] Skipped (STAGE_13B_CLONE_REPROS=0)"
  fi

  install_python_asset "indexers/index_library.py" "$LIB_ROOT/index_library.py"

  install_python_asset "indexers/index_lean_vault.py" "$LIB_ROOT/index_lean_vault.py"

  ensure_qdrant_running

  if [[ "$STAGE_13C_INDEX_PAPERS" -eq 1 ]]; then
    echo "    [Stage 13C] Indexing 39 curated papers into Qdrant (resumable, live output)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_library.py" \
      | tee -a "$LIB_ROOT/logs/index_library.log"
  else
    echo "    [Stage 13C] Skipped (STAGE_13C_INDEX_PAPERS=0)"
  fi

  if [[ "$STAGE_13D_INDEX_LEAN" -eq 1 ]]; then
    echo "    [Stage 13D-1] Indexing all 57 standard Tier-1/Tier-2/Stage-20 Lean vaults (fast, ~2-5 min, resumable)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_lean_vault.py" \
      --scope non-tauceti | tee -a "$LIB_ROOT/logs/index_lean_vault.log" || true

    if [[ "$STAGE_13D_INDEX_TAUCETI" -eq 1 && "$INDEX_TAUCETI" -eq 1 && -d "$LEAN_ROOT/libraries/TauCeti" ]]; then
      GPU_CNT="$(conda run -n lab-library-mcp python -c 'import torch; print(torch.cuda.device_count())' 2>/dev/null || echo 1)"
      if [[ "$GPU_CNT" -ge 2 ]]; then
        echo "    [Stage 13D-2] Indexing TauCeti (~1.12M decls) across BOTH R9700 GPUs in parallel (BF16, checkpointed per file)..."
        PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=0" conda run --no-capture-output -n lab-library-mcp \
          python -u "$LIB_ROOT/index_lean_vault.py" --scope tauceti --shard 0/2 \
          2>&1 | tee -a "$LIB_ROOT/logs/index_tauceti_gpu0.log" &
        PID0=$!
        PYTHONUNBUFFERED=1 env "${GPU_VISIBLE_VAR}=1" conda run --no-capture-output -n lab-library-mcp \
          python -u "$LIB_ROOT/index_lean_vault.py" --scope tauceti --shard 1/2 \
          2>&1 | tee -a "$LIB_ROOT/logs/index_tauceti_gpu1.log" &
        PID1=$!
        wait "$PID0" || true
        wait "$PID1" || true
      else
        echo "    [Stage 13D-2] Indexing TauCeti (~1.12M decls) on single GPU (BF16, checkpointed per file)..."
        PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_lean_vault.py" \
          --scope tauceti | tee -a "$LIB_ROOT/logs/index_tauceti_gpu0.log" || true
      fi
    else
      echo "    [Stage 13D-2] TauCeti indexing deferred (STAGE_13D_INDEX_TAUCETI=$STAGE_13D_INDEX_TAUCETI, INDEX_TAUCETI=$INDEX_TAUCETI)."
    fi
  else
    echo "    [Stage 13D] Skipped (STAGE_13D_INDEX_LEAN=0)"
  fi

  install_python_asset "mcp_servers/research_library_mcp.py" "$SSD_ROOT/agents/mcp_servers/research_library_mcp.py"
fi


