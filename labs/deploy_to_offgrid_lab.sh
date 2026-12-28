#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# ONE-COMMAND OFF-GRID LAB DEPLOYER
# Copies all 12 labs (6 ML + 6 Lean 4) and shared harnesses into your lab SSD:
#   - Master read-only templates : $SSD_ROOT/curriculum/mastery_labs/
#   - Active workspace copies    : $WORKSPACE_ROOT/{ml_labs,lean_labs,shared}
# Automatically stamps Kilo Code / VS Code MCP configs, Git repos, and offline
# ICLR/NeurIPS LaTeX templates when present on your workstation.
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export SSD_ROOT="${SSD_ROOT:-/srv/lab}"
export CURRICULUM_ROOT="${CURRICULUM_ROOT:-$SSD_ROOT/curriculum}"
export WORKSPACE_ROOT="${WORKSPACE_ROOT:-$SSD_ROOT/workspace}"
export LEAN_ROOT="${LEAN_ROOT:-$SSD_ROOT/lean}"

mkdir -p "$CURRICULUM_ROOT/mastery_labs" "$WORKSPACE_ROOT"/{ml_labs,lean_labs,shared}

echo ">>> Archiving clean read-only master copy -> $CURRICULUM_ROOT/mastery_labs"
cp -a "$SCRIPT_DIR/." "$CURRICULUM_ROOT/mastery_labs/"
cp -a "$SCRIPT_DIR/shared/." "$WORKSPACE_ROOT/shared/"
cp "$SCRIPT_DIR/README.md" "$SCRIPT_DIR/AGENTS_MASTER_PLAYBOOK.md" "$WORKSPACE_ROOT/"

# 1. Deploy 6 ML Labs into $WORKSPACE_ROOT/ml_labs/
for src_lab in "$SCRIPT_DIR/ml_labs"/lab0*; do
  name="$(basename "$src_lab")"
  dest="$WORKSPACE_ROOT/ml_labs/$name"
  if [[ ! -d "$dest" ]]; then
    echo ">>> [ML] Installing $name -> $dest"
    mkdir -p "$dest"
    cp -a "$src_lab/." "$dest/"
    if [[ -d "$CURRICULUM_ROOT/templates/ICLR-Master-Template/iclr2026" ]]; then
      mkdir -p "$dest/paper/iclr2026"
      cp -r "$CURRICULUM_ROOT/templates/ICLR-Master-Template/iclr2026/." "$dest/paper/iclr2026/"
    fi
    if [[ -d "$CURRICULUM_ROOT/templates/neurips_2026" ]] && ls "$CURRICULUM_ROOT/templates/neurips_2026/"* >/dev/null 2>&1; then
      mkdir -p "$dest/paper/neurips2026"
      cp -r "$CURRICULUM_ROOT/templates/neurips_2026/." "$dest/paper/neurips2026/"
    fi
    if [[ -x "$SSD_ROOT/scripts/init-experiment-repo.sh" ]]; then
      "$SSD_ROOT/scripts/init-experiment-repo.sh" "$dest" >/dev/null || true
    fi
    if [[ ! -d "$dest/.git" ]] && command -v git >/dev/null 2>&1; then
      (cd "$dest" && git init -q && git add -A && git commit -q -m "Init ML lab: $name" || true)
    fi
  else
    echo "    [SKIP] $dest already exists (preserving your work)"
  fi
done

# 2. Deploy 6 Lean 4 Theory-Design Labs into $WORKSPACE_ROOT/lean_labs/
for src_lab in "$SCRIPT_DIR/lean_labs"/lean_lab0*; do
  name="$(basename "$src_lab")"
  dest="$WORKSPACE_ROOT/lean_labs/$name"
  if [[ ! -d "$dest" ]]; then
    echo ">>> [Lean 4] Installing $name -> $dest"
    mkdir -p "$dest"
    cp -a "$src_lab/." "$dest/"
    # Wire both ML research MCPs AND Lean 4 LSP/Loogle/LeanExplore MCP configs
    if [[ -x "$SSD_ROOT/scripts/init-experiment-repo.sh" ]]; then
      "$SSD_ROOT/scripts/init-experiment-repo.sh" "$dest" >/dev/null || true
    fi
    if [[ -f "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" ]]; then
      mkdir -p "$dest/.kilo" "$dest/.kilocode" "$dest/.vscode"
      cp "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" "$dest/.kilo/lean_kilo.jsonc"
      cp "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" "$dest/.kilocode/lean_mcp.json"
      cp "$LEAN_ROOT/master-workspace/.vscode/mcp.json" "$dest/.vscode/lean_mcp.json"
    fi
    if [[ ! -d "$dest/.git" ]] && command -v git >/dev/null 2>&1; then
      (cd "$dest" && git init -q && git add -A && git commit -q -m "Init Lean 4 lab: $name" || true)
    fi
  else
    echo "    [SKIP] $dest already exists (preserving your work)"
  fi
done

echo "=============================================================================="
echo ">>> Deployed ALL 12 Mastery Labs cleanly!"
echo ">>>   ML Labs (01-06)   : $WORKSPACE_ROOT/ml_labs/"
echo ">>>   Lean Labs (01-06) : $WORKSPACE_ROOT/lean_labs/"
echo ">>>   Shared Harnesses  : $WORKSPACE_ROOT/shared/"
echo ">>>   Master Playbook   : $WORKSPACE_ROOT/AGENTS_MASTER_PLAYBOOK.md"
echo ">>> Next: Run './run_all_smoke_tests.sh --workspace $WORKSPACE_ROOT'"
echo "=============================================================================="
