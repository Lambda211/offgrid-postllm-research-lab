#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 16: OFFLINE SCIENTIFIC KNOWLEDGE BASE ON 12 TB HDD (KIWIX + DOCS)
# ==============================================================================
if [[ "$STAGE_KNOWLEDGE_BASE" -eq 1 ]]; then
  echo ">>> [Stage 16/20] Resolving latest live Kiwix ZIM URLs & downloading -> 12 TB HDD ($KNOWLEDGE_DIR/kiwix)..."
  cd "$KNOWLEDGE_DIR/kiwix"

  # Dynamically resolves the newest dated .zim filename directly from download.kiwix.org/zim/<subdir>/
  # (with OPDS catalog fallback) so rotated monthly date stamps NEVER fail with aria2c errorCode=3 (404).
  # Set KIWIX_CHECK_ONLY=1 to verify all 6 live URLs without downloading.
  resolve_latest_kiwix_url() {
    local subdir="$1"
    local regex="$2"
    local opds_name="$3"
    local base="https://download.kiwix.org/zim/${subdir}/"
    local fname=""

    fname="$(curl -fsSL --retry 3 --connect-timeout 15 "$base" 2>/dev/null \
      | grep -oE "href=\"${regex}\"" \
      | sed -E 's/^href="//; s/"$//' \
      | sort -V \
      | tail -n 1 || true)"

    if [[ -n "$fname" ]]; then
      echo "${base}${fname}"
      return 0
    fi

    # Fallback: query official Kiwix OPDS v2 catalog by book name
    local opds_url=""
    opds_url="$(curl -fsSL --retry 3 --connect-timeout 15 \
      "https://opds.library.kiwix.org/catalog/v2/entries?name=${opds_name}&count=5" 2>/dev/null \
      | grep -oE 'https://download\.kiwix\.org/zim/[^"]+\.zim(\.meta4)?' \
      | sed 's/\.meta4$//' \
      | sort -V \
      | tail -n 1 || true)"

    if [[ -n "$opds_url" ]]; then
      echo "$opds_url"
      return 0
    fi
    return 1
  }

  # Format: "subdir|filename_regex|opds_book_name"
  ZIM_SPECS=(
    "wikipedia|wikipedia_en_all_maxi_[0-9]{4}-[0-9]{2}\.zim|wikipedia_en_all_maxi"
    "stack_exchange|stackoverflow\.com_en_all_[0-9]{4}-[0-9]{2}\.zim|stackoverflow.com_en_all"
    "stack_exchange|stats\.stackexchange\.com_en_all_[0-9]{4}-[0-9]{2}\.zim|stats.stackexchange.com_en_all"
    "stack_exchange|math\.stackexchange\.com_en_all_[0-9]{4}-[0-9]{2}\.zim|math.stackexchange.com_en_all"
    "stack_exchange|cs\.stackexchange\.com_en_all_[0-9]{4}-[0-9]{2}\.zim|cs.stackexchange.com_en_all"
    "other|archlinux_en_all_(maxi_)?[0-9]{4}-[0-9]{2}\.zim|archlinux_en_all_maxi"
  )

  RESOLVED_ZIM_URLS=()
  for spec in "${ZIM_SPECS[@]}"; do
    IFS='|' read -r subdir regex opds_name <<< "$spec"
    url="$(resolve_latest_kiwix_url "$subdir" "$regex" "$opds_name" || true)"
    if [[ -n "$url" ]] && curl -fsSLI --connect-timeout 15 "$url" >/dev/null 2>&1; then
      echo "    [OK] Verified live ZIM URL: $url"
      RESOLVED_ZIM_URLS+=("$url")
    else
      echo "    [WARN] Could not resolve a live ZIM for ${subdir}/${opds_name} (check https://download.kiwix.org/zim/${subdir}/)"
    fi
  done

  if [[ "${KIWIX_CHECK_ONLY:-0}" -eq 1 ]]; then
    echo ">>> KIWIX_CHECK_ONLY=1: Verified ${#RESOLVED_ZIM_URLS[@]}/${#ZIM_SPECS[@]} Kiwix ZIM URLs (skipping downloads)."
  else
    for url in "${RESOLVED_ZIM_URLS[@]}"; do
      echo "    Downloading (resumable): $url"
      aria2c -c -x 8 -s 8 --max-tries=5 --retry-wait=5 "$url" || echo "!!! Download interrupted for: $url (re-run Stage 16 to resume)"
    done
  fi

  cd "$KNOWLEDGE_DIR/docs"
  [[ -d mathlib4 ]] || git clone --depth 1 https://github.com/leanprover-community/mathlib4.git
fi

