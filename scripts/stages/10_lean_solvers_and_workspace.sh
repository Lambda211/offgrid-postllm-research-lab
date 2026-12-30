#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 10: LEAN 4 (ELAN, ZIPPERPOSITION) & UNIFIED MASTER WORKSPACE ON SSD
# ==============================================================================
if [[ "$STAGE_LEAN_SOLVERS_AND_WORKSPACE" -eq 1 ]]; then
  echo ">>> [Stage 10/25] Installing elan ($ELAN_HOME), Zipperposition, & Master Lean 4 Workspace (backup-first)..."
  _LEAN10_RESTORED=0
  restore_tarball_from_backup "$SSD_BACKUP_DIR/home/opam.tar.zst" "$HOME" "OPAM / Zipperposition" || true
  if restore_from_backup "srv_lab/lean/elan" "$ELAN_HOME" "Lean 4 elan toolchains" &&      restore_from_backup "srv_lab/lean/master-workspace" "$LEAN_ROOT/master-workspace" "Master Lean 4 + Mathlib4 + REPL Workspace"; then
    _LEAN10_RESTORED=1
  fi
  if [[ "$_LEAN10_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then

  if [[ ! -x "$ELAN_HOME/bin/elan" ]]; then
    curl -sSf https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh \
      | ELAN_HOME="$ELAN_HOME" sh -s -- -y --no-modify-path
  fi

  if ! command -v zipperposition >/dev/null 2>&1; then
    opam init --bare --disable-sandboxing -y || true
    opam switch create lean-atp 4.14.2 -y || opam switch set lean-atp || true
    eval "$(opam env --switch=lean-atp)"
    opam install -y zipperposition || echo "!!! Install zipperposition manually if opam package lags."
  fi

  cd "$LEAN_ROOT/master-workspace"

  # Clear any broken partial manifest/packages from an earlier failed attempt before re-solving
  if [[ ! -f "$LEAN_ROOT/master-workspace/.lab_ready" ]]; then
    rm -rf "$LEAN_ROOT/master-workspace/.lake" "$LEAN_ROOT/master-workspace/lake-manifest.json"
  fi

  # Synchronize Master Workspace to the latest STABLE Lean 4 release shared by both `repl` and `mathlib4`
  # (avoids mathlib4/master -rc drift breaking `repl`, and keeps `cslib`/`leancert`/`duper`/`lean-smt`
  # isolated in Stage 11 Tier-1 vaults so their own older mathlib pins never cause Lake transitive conflicts!)
  REPL_TC="$(curl -fsSL https://raw.githubusercontent.com/leanprover-community/repl/master/lean-toolchain 2>/dev/null | tr -d '[:space:]' || true)"
  REPL_TAG="${REPL_TC##*:}"
  if [[ -n "$REPL_TAG" ]] && git ls-remote --exit-code --tags https://github.com/leanprover-community/mathlib4.git "refs/tags/$REPL_TAG" >/dev/null 2>&1; then
    printf '%s\n' "$REPL_TC" > "$LEAN_ROOT/master-workspace/lean-toolchain"
    MATHLIB_REV="$REPL_TAG"
    echo "    Matched stable Lean 4 + Mathlib4 + REPL release: $REPL_TC (tag $MATHLIB_REV)"
  else
    curl -fsSL https://raw.githubusercontent.com/leanprover-community/mathlib4/master/lean-toolchain \
      -o "$LEAN_ROOT/master-workspace/lean-toolchain"
    MATHLIB_REV="master"
    echo "    Using mathlib4/master toolchain: $(cat "$LEAN_ROOT/master-workspace/lean-toolchain")"
  fi

  PINNED_TC="$(cat "$LEAN_ROOT/master-workspace/lean-toolchain")"
  echo "    Pinned Master Lean Toolchain: $PINNED_TC"
  elan toolchain install "$PINNED_TC"
  elan default "$PINNED_TC"

  # Put `mathlib` LAST in lakefile.toml (Lake/Mathlib best practice); `REPL` has zero external dependencies.
  # Packages that pin separate Lean/Mathlib versions (cslib, leancert, duper, lean-smt) are built in Stage 11.
  cat << EOF > "$LEAN_ROOT/master-workspace/lakefile.toml"
name = "OffGridMathLab"
version = "0.1.0"
defaultTargets = ["OffGridMathLab"]

[[lean_lib]]
name = "OffGridMathLab"

[[require]]
name = "REPL"
git = "https://github.com/leanprover-community/repl.git"
rev = "master"

[[require]]
name = "mathlib"
scope = "leanprover-community"
rev = "$MATHLIB_REV"
EOF

  mkdir -p "$LEAN_ROOT/master-workspace/OffGridMathLab"
  cat << 'EOF' > "$LEAN_ROOT/master-workspace/OffGridMathLab.lean"
import Mathlib
import Plausible
-- Standalone Tier-1 prebuilt Lean 4 toolkits (cslib, leancert, duper, lean-smt)
-- live in /srv/lab/lean/libraries/ with their own pinned lean-toolchain + caches.
EOF

  lake update
  lake exe cache get
  lake build repl
  lake build OffGridMathLab || true
  touch "$LEAN_ROOT/master-workspace/.lab_ready"
  fi # end online Stage 10 fallback
fi

