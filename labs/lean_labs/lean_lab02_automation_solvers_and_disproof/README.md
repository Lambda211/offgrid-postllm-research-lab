# Lean Lab 02 — Automation, External Solvers (ATP/SMT/Certified Numerics) & Disproof-First Workflow

## Objective
Learn the #1 productivity habit of formal mathematicians: **falsify candidate conjectures BEFORE trying to prove them**, and delegate routine algebra, linear arithmetic, first-order logic, and real-number inequalities to Lean 4's automation ecosystem (`Plausible`, `omega`, `linarith`, `nlinarith`, `ring`, `positivity`, `aesop`, `grind`) plus your isolated Tier-1 solver vaults (`duper` + Zipperposition, `lean-smt` + Z3/CVC5, `leancert`, `LeanHammer`).

## Immediate Run
```bash
# 1. Run the fast Python/SymPy counterexample triage script (flags the 2 subtle FALSE conjectures!)
python scripts/falsify_before_proving.py

# 2. Audit the sorry-free Lean 4 solution
python ../../shared/lean_harness/audit_lean_theory.py lean --allow-sorry ConjectureTriage.lean
```
