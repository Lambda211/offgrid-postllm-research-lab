#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 18: COMPLETE FULL-HISTORY NEURIPS (1987-2026) & ICLR (2013-2026) ARCHIVE
#   Covers ALL ~56,500+ accepted papers across 40 years of NeurIPS & 14 years of ICLR:
#     - 18A (OpenReview v1/v2): ICLR 2017-2026 + NeurIPS 2021-2026 (Main, D&B/E&D, Position)
#       + optional ICLR 2013-2014 forums (abstracts, peer reviews, rebuttals, GitHub URLs)
#     - 18B (Historical Official Proceedings):
#         * NeurIPS 1987-2020 (~11,578 papers) from https://proceedings.neurips.cc
#           (exact titles, authors, abstracts, GitHub links & camera-ready PDFs)
#         * ICLR 2013-2016 (~250-350 papers; bridges ICLR 2015-2016 missing on OpenReview)
#           via official DBLP proceedings API/XML + arXiv/OpenReview PDF & abstract resolution
#     - 18C (Files & Repos): Parallel PDF downloads + capped shallow GitHub clones (no LFS)
#     - 18D (Qdrant Index): Incremental, SQLite-checkpointed BF16 Qdrant indexer (never
#       deletes or re-embeds already-indexed 2022-2026 papers!)
# ==============================================================================
if [[ "$STAGE_ICLR_NEURIPS_ARCHIVE" -eq 1 ]]; then
  echo ">>> [Stage 18/24] Harvesting Full-History NeurIPS (1987-2026) & ICLR (2013-2026) -> 12 TB HDD..."
  load_conda

  install_python_asset "harvesters/harvest_iclr_neurips.py" "$LIB_ROOT/harvest_iclr_neurips.py"

  install_python_asset "indexers/index_conferences.py" "$LIB_ROOT/index_conferences.py"

  # Run compartmentalized Stage 18 sub-phases (all resumable via SQLite WAL checkpoints)
  if [[ "$STAGE_18A_OPENREVIEW" -eq 1 ]]; then
    echo "    [Stage 18A] Harvesting OpenReview API v1/v2 venues (ICLR 2017-2026 + NeurIPS 2021-2026)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_iclr_neurips.py" --openreview \
      | tee -a "$LIB_ROOT/logs/harvest_conf_openreview.log"
  else
    echo "    [Stage 18A] Skipped (STAGE_18A_OPENREVIEW=0)"
  fi

  if [[ "$STAGE_18B_HISTORICAL" -eq 1 && "$CONF_FULL_HISTORY" -eq 1 ]]; then
    echo "    [Stage 18B] Harvesting Historical NeurIPS (1987-2020, proceedings.neurips.cc) & ICLR (2013-2016, DBLP/arXiv)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_iclr_neurips.py" --historical \
      | tee -a "$LIB_ROOT/logs/harvest_conf_historical.log"
  else
    echo "    [Stage 18B] Skipped (STAGE_18B_HISTORICAL=$STAGE_18B_HISTORICAL, CONF_FULL_HISTORY=$CONF_FULL_HISTORY)"
  fi

  if [[ "$STAGE_18C_FILES_REPOS" -eq 1 ]]; then
    CONF_FILE_FLAGS=""
    [[ "$CONF_FETCH_PDFS" -eq 1 ]] && CONF_FILE_FLAGS="$CONF_FILE_FLAGS --pdfs"
    [[ "$CONF_CLONE_REPOS" -eq 1 ]] && CONF_FILE_FLAGS="$CONF_FILE_FLAGS --repos"
    if [[ -n "$CONF_FILE_FLAGS" ]]; then
      echo "    [Stage 18C] Downloading pending conference PDFs & cloning pending GitHub repos ($CONF_FILE_FLAGS)..."
      # shellcheck disable=SC2086
      PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/harvest_iclr_neurips.py" $CONF_FILE_FLAGS \
        | tee -a "$LIB_ROOT/logs/harvest_conf_files.log"
    fi
  else
    echo "    [Stage 18C] Skipped (STAGE_18C_FILES_REPOS=0)"
  fi

  if [[ "$STAGE_18D_INDEX_CONF" -eq 1 ]]; then
    ensure_qdrant_running
    echo "    [Stage 18D] Incrementally indexing new NeurIPS/ICLR papers into Qdrant (BF16, checkpointed)..."
    PYTHONUNBUFFERED=1 conda run --no-capture-output -n lab-library-mcp python -u "$LIB_ROOT/index_conferences.py" \
      | tee -a "$LIB_ROOT/logs/index_conferences.log"
  else
    echo "    [Stage 18D] Skipped (STAGE_18D_INDEX_CONF=0)"
  fi
fi
