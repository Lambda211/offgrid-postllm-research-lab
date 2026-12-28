# Kilo Code Playbook — Lean Lab 02 (Automation & Disproof-First)

1. **Run the Python Triage + Static Audit:**
   ```bash
   python scripts/falsify_before_proving.py
   python ../../shared/lean_harness/audit_lean_theory.py lean --allow-sorry ConjectureTriage.lean
   ```
2. **Mode 1 (`lean-prover`) — Disprove Before Proving:**
   > "Open `lean/ConjectureTriage.lean`. Run `by plausible` on `conj_B_trap` via `lean_diagnostic_messages`, record the exact counterexample, formalize its negation, and find the minimal hypothesis repair."
3. **Mode 2 (`adversarial-reviewer`) — Stress-Test `step_size_contraction_factor`:**
   > "In `lean/Solution.lean`, what happens if `hL : 0 < L` is weakened to `0 ≤ L` or `η = 2 / L`? Formalize the boundary failure counterexample."
