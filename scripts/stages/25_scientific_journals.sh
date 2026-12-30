#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 25: 171-JOURNAL VOLUME-BY-VOLUME OA / PAYWALLED CATALOG & ARXIV DEDUP
#   Invokes the external `harvest_journals_catalog.py` & `journals_list.json`
#   bundled alongside this script in `scripts/`:
#     - 25A: Resolves all 171 scientific journals (OpenAlex + Crossref fallback),
#            walks volumes/issues (resumable SQLite WAL cursors), deduplicates
#            against Stage 20 `$ARXIV_DOMAINS_DIR/manifest.sqlite` (3 layers:
#            exact `ids.arxiv` / locations, local DOI map, normalized title+year),
#            and exports per-journal `open_access_by_volume.md`,
#            `paywalled_references.md`, CSVs & master `INDEX.md`.
#     - 25B (Optional, STAGE_25B_DOWNLOAD_OA_PDFS=1): Downloads ONLY unique
#            Open-Access PDFs (`in_local_arxiv = 0`), skipping all duplicates
#            already present in your Stage 20 arXiv vault.
# ==============================================================================
if [[ "$STAGE_SCIENTIFIC_JOURNALS" -eq 1 ]]; then
  echo ">>> [Stage 25/25] Running 171-Journal Volume Cataloger & Local arXiv Deduplicator -> $JOURNALS_DIR..."

  # Locate external harvest_journals_catalog.py & journals_list.json
  RESOLVED_JOURNAL_SCRIPT="$JOURNALS_HARVESTER_SCRIPT"
  if [[ -z "$RESOLVED_JOURNAL_SCRIPT" ]]; then
    for cand in \
      "$PYTHON_DIR/harvesters/harvest_journals_catalog.py" \
      "$SCRIPT_DIR/harvest_journals_catalog.py" \
      "$SCRIPT_DIR/scripts/harvest_journals_catalog.py" \
      "$LIB_ROOT/harvest_journals_catalog.py"; do
      if [[ -f "$cand" ]]; then
        RESOLVED_JOURNAL_SCRIPT="$cand"
        break
      fi
    done
  fi

  RESOLVED_JOURNAL_JSON="$JOURNALS_CATALOG_JSON"
  if [[ -z "$RESOLVED_JOURNAL_JSON" ]]; then
    for cand in \
      "$PYTHON_DIR/harvesters/journals_list.json" \
      "$SCRIPT_DIR/journals_list.json" \
      "$SCRIPT_DIR/scripts/journals_list.json" \
      "$LIB_ROOT/journals_list.json"; do
      if [[ -f "$cand" ]]; then
        RESOLVED_JOURNAL_JSON="$cand"
        break
      fi
    done
  fi

  if [[ -z "$RESOLVED_JOURNAL_SCRIPT" || ! -f "$RESOLVED_JOURNAL_SCRIPT" ]]; then
    echo "!!! ERROR: Could not locate 'harvest_journals_catalog.py' next to $SCRIPT_DIR (or via JOURNALS_HARVESTER_SCRIPT)."
    exit 1
  fi
  if [[ -z "$RESOLVED_JOURNAL_JSON" || ! -f "$RESOLVED_JOURNAL_JSON" ]]; then
    echo "!!! ERROR: Could not locate 'journals_list.json' next to $SCRIPT_DIR (or via JOURNALS_CATALOG_JSON)."
    exit 1
  fi

  # Sync copies into $LIB_ROOT so offline helper scripts continue to work after setup
  if [[ "$(readlink -f "$RESOLVED_JOURNAL_SCRIPT")" != "$(readlink -f "$LIB_ROOT/harvest_journals_catalog.py" 2>/dev/null || echo "")" ]]; then
    cp "$RESOLVED_JOURNAL_SCRIPT" "$LIB_ROOT/harvest_journals_catalog.py"
    chmod +x "$LIB_ROOT/harvest_journals_catalog.py"
  fi
  if [[ "$(readlink -f "$RESOLVED_JOURNAL_JSON")" != "$(readlink -f "$LIB_ROOT/journals_list.json" 2>/dev/null || echo "")" ]]; then
    cp "$RESOLVED_JOURNAL_JSON" "$LIB_ROOT/journals_list.json"
  fi

  # Helper wrapper script for ad-hoc resume, --dedup-only, --download-pdfs, or --export-only
  cat << EOF > "$SSD_ROOT/scripts/harvest-journals.sh"
#!/usr/bin/env bash
set -euo pipefail
# Convenience wrapper around $LIB_ROOT/harvest_journals_catalog.py
# Examples:
#   OPENALEX_API_KEY=... $SSD_ROOT/scripts/harvest-journals.sh               # All-time history (default)
#   $SSD_ROOT/scripts/harvest-journals.sh --dedup-only
#   $SSD_ROOT/scripts/harvest-journals.sh --download-pdfs --pdf-workers 1
#   $SSD_ROOT/scripts/harvest-journals.sh --export-only
PY_CMD=(python3)
if [[ -x "$ANACONDA_DIR/envs/lab-library-mcp/bin/python" ]]; then
  PY_CMD=("$ANACONDA_DIR/envs/lab-library-mcp/bin/python")
elif [[ -x "$SSD_ROOT/envs/ml-core/bin/python" ]]; then
  PY_CMD=("$SSD_ROOT/envs/ml-core/bin/python")
fi
exec "\${PY_CMD[@]}" -u "$LIB_ROOT/harvest_journals_catalog.py" \\
  --catalog "$LIB_ROOT/journals_list.json" \\
  --out-dir "$JOURNALS_DIR" \\
  --arxiv-db "$ARXIV_DOMAINS_DIR/manifest.sqlite" \\
  "\$@"
EOF
  chmod +x "$SSD_ROOT/scripts/harvest-journals.sh"

  # Select best Python interpreter (prefer lab-library-mcp which includes DuckDB for Layer-2 DOI dedup)
  JOURNAL_PY=(python3)
  if [[ -x "$ANACONDA_DIR/envs/lab-library-mcp/bin/python" ]]; then
    JOURNAL_PY=("$ANACONDA_DIR/envs/lab-library-mcp/bin/python")
  elif [[ -x "$SSD_ROOT/envs/ml-core/bin/python" ]]; then
    JOURNAL_PY=("$SSD_ROOT/envs/ml-core/bin/python")
  fi

  JOURNAL_ARGS=(
    --catalog "$RESOLVED_JOURNAL_JSON"
    --out-dir "$JOURNALS_DIR"
    --arxiv-db "$ARXIV_DOMAINS_DIR/manifest.sqlite"
    --pdf-workers "$JOURNALS_PDF_WORKERS"
  )
  [[ -n "$OPENALEX_API_KEY" ]] && export OPENALEX_API_KEY  # Passed via env (Bearer header), never argv/URL
  [[ -n "$CROSSREF_MAILTO" ]]  && JOURNAL_ARGS+=(--mailto "$CROSSREF_MAILTO")
  [[ -n "$JOURNALS_YEAR_MIN" ]] && JOURNAL_ARGS+=(--year-min "$JOURNALS_YEAR_MIN")
  [[ -n "$JOURNALS_YEAR_MAX" ]] && JOURNAL_ARGS+=(--year-max "$JOURNALS_YEAR_MAX")
  [[ "$JOURNALS_EXCLUDE_ALL_ARXIV" -eq 1 ]] && JOURNAL_ARGS+=(--exclude-all-arxiv)
  [[ "$JOURNALS_REQUIRE_ARXIV_DOWNLOADED" -eq 1 ]] && JOURNAL_ARGS+=(--require-arxiv-downloaded)

  if [[ "$STAGE_25A_HARVEST_METADATA" -eq 1 ]]; then
    echo "    [Stage 25A] Invoking $RESOLVED_JOURNAL_SCRIPT (171 journals, arXiv dedup enabled)..."
    if [[ -z "$OPENALEX_API_KEY" ]]; then
      echo "    [INFO] OPENALEX_API_KEY is empty; set a free key from https://openalex.org/settings/api for full cursor pagination."
    fi
    PYTHONUNBUFFERED=1 "${JOURNAL_PY[@]}" -u "$RESOLVED_JOURNAL_SCRIPT" "${JOURNAL_ARGS[@]}" \
      | tee -a "$LIB_ROOT/logs/harvest_journals_catalog.log" || true
  else
    echo "    [Stage 25A] Skipped (STAGE_25A_HARVEST_METADATA=0)"
  fi

  if [[ "$STAGE_25B_DOWNLOAD_OA_PDFS" -eq 1 ]]; then
    echo "    [Stage 25B] Downloading unique Open-Access journal PDFs (skipping all local arXiv duplicates)..."
    PYTHONUNBUFFERED=1 "${JOURNAL_PY[@]}" -u "$RESOLVED_JOURNAL_SCRIPT" "${JOURNAL_ARGS[@]}" --download-pdfs \
      | tee -a "$LIB_ROOT/logs/harvest_journals_pdfs.log" || true
  else
    echo "    [Stage 25B] Unique OA PDF download skipped (STAGE_25B_DOWNLOAD_OA_PDFS=0; set =1 to download unique OA PDFs)."
  fi
fi

