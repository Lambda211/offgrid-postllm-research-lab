#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# STANDALONE STAGE 25 SETUP: 171-JOURNAL VOLUME HARVESTER & ARXIV DEDUPLICATOR
# Sets up ONLY Stage 25 (without running Stages 1-24):
#   1. Verifies/creates directories & symlink (/srv/lab/journals -> HDD)
#   2. Syncs `harvest_journals_catalog.py` & `journals_list.json` into /srv/lab/library
#   3. Creates the convenience wrapper `/srv/lab/scripts/harvest-journals.sh`
#   4. Runs Stage 25A (all-time 171-journal volume metadata + 3-layer arXiv dedup +
#      per-journal MD/CSV/BibTeX & master INDEX.md export)
#   5. Optionally runs Stage 25B (downloads unique non-arXiv OA PDFs if --download-pdfs
#      or STAGE_25B_DOWNLOAD_OA_PDFS=1 is set)
#
# Requirements:
#   - `harvest_journals_catalog.py` and `journals_list.json` in the same folder
#     (or in `./scripts/`, or `/srv/lab/library/`).
#   - Python 3 (stdlib only; automatically prefers Conda `lab-library-mcp` or
#     `ml-core` if present so DuckDB Layer-2 DOI deduplication is enabled).
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Storage & Path Defaults (Dual-Drive default; supports --single-disk) ---
STORAGE_PROFILE="${STORAGE_PROFILE:-dual-drive}"
SSD_ROOT="${SSD_ROOT:-/srv/lab}"
HDD_MOUNT="${HDD_MOUNT:-/mnt/lab-hdd}"
DATA_ROOT="${DATA_ROOT:-}"

# --- Stage 25 Options ---
STAGE_25A_HARVEST_METADATA="${STAGE_25A_HARVEST_METADATA:-1}"
STAGE_25B_DOWNLOAD_OA_PDFS="${STAGE_25B_DOWNLOAD_OA_PDFS:-0}"
SETUP_ONLY=0

OPENALEX_API_KEY="${OPENALEX_API_KEY:-}"
OPENALEX_API_KEY_FILE="${OPENALEX_API_KEY_FILE:-}"
CROSSREF_MAILTO="${CROSSREF_MAILTO:-}"
JOURNALS_YEAR_MIN="${JOURNALS_YEAR_MIN:-}"
JOURNALS_YEAR_MAX="${JOURNALS_YEAR_MAX:-}"
JOURNALS_EXCLUDE_ALL_ARXIV="${JOURNALS_EXCLUDE_ALL_ARXIV:-0}"
JOURNALS_REQUIRE_ARXIV_DOWNLOADED="${JOURNALS_REQUIRE_ARXIV_DOWNLOADED:-0}"
JOURNALS_RATE_DELAY="${JOURNALS_RATE_DELAY:-0.25}"
JOURNALS_PDF_WORKERS="${JOURNALS_PDF_WORKERS:-1}"
CHECK_BUDGET=0
JOURNALS_HARVESTER_SCRIPT="${JOURNALS_HARVESTER_SCRIPT:-}"
JOURNALS_CATALOG_JSON="${JOURNALS_CATALOG_JSON:-}"
EXTRA_HARVESTER_ARGS=()

show_usage() {
  cat << 'EOF'
Usage: ./setup_stage25_journals.sh [OPTIONS] [-- EXTRA_HARVESTER_ARGS...]

Options:
  --profile <dual-drive|single-disk>  Storage layout (default: dual-drive)
  --ssd-root <DIR>                    Lab root directory (default: /srv/lab)
  --hdd-mount <DIR>                   Secondary HDD mount (default: /mnt/lab-hdd)
  --out-dir <DIR>                     Override output dir (default: $DATA_ROOT/journals_catalog)
  --api-key <KEY>                     OpenAlex API key (prefer OPENALEX_API_KEY env or --api-key-file)
  --api-key-file <PATH>               Read OpenAlex API key from file (default auto-check: ~/.config/openalex_api_key)
  --mailto <EMAIL>                    Polite-pool email (or set CROSSREF_MAILTO)
  --year-min <YYYY>                   Optional lower year bound (default: all-time)
  --year-max <YYYY>                   Optional upper year bound
  --rate-delay <SEC>                  Seconds between serial OpenAlex calls (default: 0.25)
  --check-budget                      Check OpenAlex /rate-limit balance (free) and exit
  --download-pdfs                     Also run Stage 25B to download unique non-arXiv OA PDFs
  --pdf-workers <N>                   PDF download workers (default: 1 = strictly sequential)
  --setup-only                        Install files & wrapper only; do not start harvesting yet
  -h, --help                          Show this help message and exit

Examples:
  # Install + run all-time metadata harvest across all 171 journals:
  OPENALEX_API_KEY="your_key" CROSSREF_MAILTO="you@example.com" ./setup_stage25_journals.sh

  # Install + harvest metadata + download unique Open-Access PDFs:
  OPENALEX_API_KEY="your_key" ./setup_stage25_journals.sh --download-pdfs

  # Install only (no network run yet), then run specific journals later:
  ./setup_stage25_journals.sh --setup-only
  /srv/lab/scripts/harvest-journals.sh --journals "Annals of Mathematics,JMLR"
EOF
}

_CLI_OUT_DIR=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile)       STORAGE_PROFILE="${2:?Missing --profile}"; shift 2 ;;
    --ssd-root)      SSD_ROOT="${2:?Missing --ssd-root}"; shift 2 ;;
    --hdd-mount)     HDD_MOUNT="${2:?Missing --hdd-mount}"; shift 2 ;;
    --out-dir)       _CLI_OUT_DIR="${2:?Missing --out-dir}"; shift 2 ;;
    --api-key)       OPENALEX_API_KEY="${2:?Missing --api-key}"; shift 2 ;;
    --api-key-file)  OPENALEX_API_KEY_FILE="${2:?Missing --api-key-file}"; shift 2 ;;
    --mailto)        CROSSREF_MAILTO="${2:?Missing --mailto}"; shift 2 ;;
    --year-min)      JOURNALS_YEAR_MIN="${2:?Missing --year-min}"; shift 2 ;;
    --year-max)      JOURNALS_YEAR_MAX="${2:?Missing --year-max}"; shift 2 ;;
    --rate-delay)    JOURNALS_RATE_DELAY="${2:?Missing --rate-delay}"; shift 2 ;;
    --check-budget)  CHECK_BUDGET=1; shift ;;
    --download-pdfs) STAGE_25B_DOWNLOAD_OA_PDFS=1; shift ;;
    --pdf-workers)   JOURNALS_PDF_WORKERS="${2:?Missing --pdf-workers}"; shift 2 ;;
    --setup-only)    SETUP_ONLY=1; shift ;;
    --)              shift; EXTRA_HARVESTER_ARGS+=("$@"); break ;;
    -h|--help)       show_usage; exit 0 ;;
    *)               EXTRA_HARVESTER_ARGS+=("$1"); shift ;;
  esac
done

# Auto-load HDD mount config if present in dual-drive mode
if [[ "$STORAGE_PROFILE" == "single-disk" ]]; then
  DATA_ROOT="${DATA_ROOT:-$SSD_ROOT/lab-data}"
else
  if [[ -f "$HDD_MOUNT/lab-data/.hdd-storage.conf" ]]; then
    # shellcheck disable=SC1090
    source "$HDD_MOUNT/lab-data/.hdd-storage.conf"
  fi
  DATA_ROOT="${DATA_ROOT:-$HDD_MOUNT/lab-data}"
  if [[ -z "$_CLI_OUT_DIR" && ! -d "$HDD_MOUNT" ]]; then
    echo "!!! ERROR: HDD mount '$HDD_MOUNT' not found. Mount your 12 TB HDD or pass --profile single-disk / --out-dir <DIR>."
    exit 1
  fi
fi

ANACONDA_DIR="${ANACONDA_DIR:-$SSD_ROOT/anaconda3}"
LIB_ROOT="${LIB_ROOT:-$SSD_ROOT/library}"
ARXIV_DOMAINS_DIR="${ARXIV_DOMAINS_DIR:-$DATA_ROOT/arxiv_domains}"
JOURNALS_DIR="${_CLI_OUT_DIR:-${JOURNALS_DIR:-$DATA_ROOT/journals_catalog}}"

# Ensure directories exist (create $SSD_ROOT with sudo once if needed)
if [[ ! -d "$SSD_ROOT" ]]; then
  mkdir -p "$SSD_ROOT" 2>/dev/null || {
    sudo mkdir -p "$SSD_ROOT"
    sudo chown "$USER:$USER" "$SSD_ROOT"
  }
fi
mkdir -p "$SSD_ROOT/scripts" "$LIB_ROOT/logs" "$JOURNALS_DIR"

# Create transparent symlink /srv/lab/journals -> $JOURNALS_DIR
if [[ -L "$SSD_ROOT/journals" ]]; then
  ln -sfn "$JOURNALS_DIR" "$SSD_ROOT/journals"
elif [[ ! -e "$SSD_ROOT/journals" ]]; then
  ln -s "$JOURNALS_DIR" "$SSD_ROOT/journals"
fi

# Locate harvest_journals_catalog.py & journals_list.json
RESOLVED_JOURNAL_SCRIPT="$JOURNALS_HARVESTER_SCRIPT"
if [[ -z "$RESOLVED_JOURNAL_SCRIPT" ]]; then
  for cand in \
    "$SCRIPT_DIR/../python/harvesters/harvest_journals_catalog.py" \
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
    "$SCRIPT_DIR/../python/harvesters/journals_list.json" \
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

# Sync into $LIB_ROOT so the wrapper works from anywhere
if [[ "$(readlink -f "$RESOLVED_JOURNAL_SCRIPT")" != "$(readlink -f "$LIB_ROOT/harvest_journals_catalog.py" 2>/dev/null || echo "")" ]]; then
  cp "$RESOLVED_JOURNAL_SCRIPT" "$LIB_ROOT/harvest_journals_catalog.py"
  chmod +x "$LIB_ROOT/harvest_journals_catalog.py"
fi
if [[ "$(readlink -f "$RESOLVED_JOURNAL_JSON")" != "$(readlink -f "$LIB_ROOT/journals_list.json" 2>/dev/null || echo "")" ]]; then
  cp "$RESOLVED_JOURNAL_JSON" "$LIB_ROOT/journals_list.json"
fi

# Write convenience wrapper: /srv/lab/scripts/harvest-journals.sh
cat << EOF > "$SSD_ROOT/scripts/harvest-journals.sh"
#!/usr/bin/env bash
set -euo pipefail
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

# Pick best Python interpreter (prefers lab-library-mcp / ml-core for DuckDB Layer-2 DOI dedup)
JOURNAL_PY=(python3)
if [[ -x "$ANACONDA_DIR/envs/lab-library-mcp/bin/python" ]]; then
  JOURNAL_PY=("$ANACONDA_DIR/envs/lab-library-mcp/bin/python")
elif [[ -x "$SSD_ROOT/envs/ml-core/bin/python" ]]; then
  JOURNAL_PY=("$SSD_ROOT/envs/ml-core/bin/python")
fi

echo "=============================================================================="
echo ">>> Stage 25 Standalone Setup Ready"
echo ">>>   Harvester  : $LIB_ROOT/harvest_journals_catalog.py"
echo ">>>   Catalog    : $LIB_ROOT/journals_list.json"
echo ">>>   Output Dir : $JOURNALS_DIR (symlinked at $SSD_ROOT/journals)"
echo ">>>   arXiv DB   : $ARXIV_DOMAINS_DIR/manifest.sqlite"
echo ">>>   Python     : ${JOURNAL_PY[*]}"
echo ">>>   Wrapper    : $SSD_ROOT/scripts/harvest-journals.sh"
echo "=============================================================================="

if [[ "$SETUP_ONLY" -eq 1 ]]; then
  echo ">>> --setup-only specified. Run anytime via:"
  echo "    OPENALEX_API_KEY=... $SSD_ROOT/scripts/harvest-journals.sh"
  exit 0
fi

# Export OPENALEX_API_KEY via environment (not argv) so it stays out of `ps` output
if [[ -n "$OPENALEX_API_KEY" ]]; then
  export OPENALEX_API_KEY
fi

JOURNAL_ARGS=(
  --catalog "$LIB_ROOT/journals_list.json"
  --out-dir "$JOURNALS_DIR"
  --arxiv-db "$ARXIV_DOMAINS_DIR/manifest.sqlite"
  --rate-delay "$JOURNALS_RATE_DELAY"
  --pdf-workers "$JOURNALS_PDF_WORKERS"
)
[[ -n "$OPENALEX_API_KEY_FILE" ]] && JOURNAL_ARGS+=(--api-key-file "$OPENALEX_API_KEY_FILE")

if [[ "$CHECK_BUDGET" -eq 1 ]]; then
  PYTHONUNBUFFERED=1 "${JOURNAL_PY[@]}" -u "$LIB_ROOT/harvest_journals_catalog.py" "${JOURNAL_ARGS[@]}" --check-budget
  exit 0
fi
[[ -n "$CROSSREF_MAILTO" ]]  && JOURNAL_ARGS+=(--mailto "$CROSSREF_MAILTO")
[[ -n "$JOURNALS_YEAR_MIN" ]] && JOURNAL_ARGS+=(--year-min "$JOURNALS_YEAR_MIN")
[[ -n "$JOURNALS_YEAR_MAX" ]] && JOURNAL_ARGS+=(--year-max "$JOURNALS_YEAR_MAX")
[[ "$JOURNALS_EXCLUDE_ALL_ARXIV" -eq 1 ]] && JOURNAL_ARGS+=(--exclude-all-arxiv)
[[ "$JOURNALS_REQUIRE_ARXIV_DOWNLOADED" -eq 1 ]] && JOURNAL_ARGS+=(--require-arxiv-downloaded)
if [[ "${#EXTRA_HARVESTER_ARGS[@]}" -gt 0 ]]; then
  JOURNAL_ARGS+=("${EXTRA_HARVESTER_ARGS[@]}")
fi

if [[ "$STAGE_25A_HARVEST_METADATA" -eq 1 ]]; then
  echo ">>> [Stage 25A] Running 171-journal volume metadata harvest & arXiv deduplication..."
  if [[ -z "$OPENALEX_API_KEY" && -z "$OPENALEX_API_KEY_FILE" && ! -f "$HOME/.config/openalex_api_key" ]]; then
    echo "    [INFO] No OPENALEX_API_KEY found (env, --api-key-file, or ~/.config/openalex_api_key); running on keyless \$0.10/day tier."
  fi
  PYTHONUNBUFFERED=1 "${JOURNAL_PY[@]}" -u "$LIB_ROOT/harvest_journals_catalog.py" "${JOURNAL_ARGS[@]}" \
    | tee -a "$LIB_ROOT/logs/harvest_journals_catalog.log"
fi

if [[ "$STAGE_25B_DOWNLOAD_OA_PDFS" -eq 1 ]]; then
  echo ">>> [Stage 25B] Downloading unique Open-Access journal PDFs (skipping all local arXiv duplicates)..."
  PYTHONUNBUFFERED=1 "${JOURNAL_PY[@]}" -u "$LIB_ROOT/harvest_journals_catalog.py" "${JOURNAL_ARGS[@]}" --download-pdfs \
    | tee -a "$LIB_ROOT/logs/harvest_journals_pdfs.log"
fi
