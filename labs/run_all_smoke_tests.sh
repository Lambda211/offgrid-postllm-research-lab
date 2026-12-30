#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# END-TO-END VERIFICATION SUITE FOR ALL 12 LABS (6 ML + 6 LEAN 4)
# Usage:
#   ./run_all_smoke_tests.sh                      # Tests directly inside this folder
#   ./run_all_smoke_tests.sh --workspace /srv/lab/workspace
#   ./run_all_smoke_tests.sh --workspace /srv/lab/workspace --compile-lean
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_ROOT="$SCRIPT_DIR"
COMPILE_LEAN=0
PYTHON_BIN="${PYTHON_BIN:-python3}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --workspace)
      TARGET_ROOT="$2"
      shift 2
      ;;
    --compile-lean)
      COMPILE_LEAN=1
      shift
      ;;
    *)
      echo "Unknown option: $1"
      exit 1
      ;;
  esac
done

LEAN_FLAG=()
[[ "$COMPILE_LEAN" -eq 1 ]] && LEAN_FLAG=(--compile)

echo "=============================================================================="
echo ">>> [PART 1/2] Smoke-Testing All 6 ML/DL Researcher Labs ($TARGET_ROOT/ml_labs)"
echo "=============================================================================="
for lab in "$TARGET_ROOT/ml_labs"/lab0*; do
  echo ""
  echo ">>> Running $(basename "$lab") --smoke ..."
  "$PYTHON_BIN" "$lab/src/solution.py" --smoke
done

echo ""
echo "=============================================================================="
echo ">>> [PART 2/2] Auditing & Testing All 6 Lean 4 Theory Labs ($TARGET_ROOT/lean_labs)"
echo "=============================================================================="

echo ">>> [Lean Lab 01] Infrastructure & Solution Audit..."
"$PYTHON_BIN" "$TARGET_ROOT/lean_labs/lean_lab01_infra_mcp_loogle_repl/scripts/verify_lean_infra.py" "${LEAN_FLAG[@]}"

echo ">>> [Lean Lab 02] Disproof-First Triage & Solution Audit..."
"$PYTHON_BIN" "$TARGET_ROOT/lean_labs/lean_lab02_automation_solvers_and_disproof/scripts/falsify_before_proving.py"
"$PYTHON_BIN" "$TARGET_ROOT/shared/lean_harness/audit_lean_theory.py" \
  "$TARGET_ROOT/lean_labs/lean_lab02_automation_solvers_and_disproof/lean" \
  --allow-sorry ConjectureTriage.lean "${LEAN_FLAG[@]}"

echo ">>> [Lean Lab 03] Theory Architecture & Anti-Vacuity Audit..."
"$PYTHON_BIN" "$TARGET_ROOT/lean_labs/lean_lab03_theory_architecture_and_abstraction/scripts/check_theory_api.py" "${LEAN_FLAG[@]}"

echo ">>> [Lean Lab 04] Computational Conjecture Oracle & Lean Proof Audit..."
"$PYTHON_BIN" "$TARGET_ROOT/lean_labs/lean_lab04_computational_oracles_to_formal_proofs/src/conjecture_oracle.py"
"$PYTHON_BIN" "$TARGET_ROOT/shared/lean_harness/audit_lean_theory.py" \
  "$TARGET_ROOT/lean_labs/lean_lab04_computational_oracles_to_formal_proofs/lean" "${LEAN_FLAG[@]}"

echo ">>> [Lean Lab 05] Blueprint DAG & 100% Coverage Audit..."
"$PYTHON_BIN" "$TARGET_ROOT/lean_labs/lean_lab05_blueprint_formalization_and_review/scripts/run_blueprint_audit.py" "${LEAN_FLAG[@]}"

echo ">>> [Lean Lab 06] Grand Theory Capstone Pipeline..."
"$PYTHON_BIN" "$TARGET_ROOT/lean_labs/lean_lab06_frontier_theory_capstone/scripts/run_capstone_pipeline.py" "${LEAN_FLAG[@]}"

echo ""
echo "=============================================================================="
echo ">>> ALL 12 MASTERY LABS (6 ML + 6 LEAN 4) PASSED 100%!"
echo "=============================================================================="
