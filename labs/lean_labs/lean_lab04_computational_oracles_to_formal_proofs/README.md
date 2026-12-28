# Lean Lab 04 — Computational Math Oracles $\to$ Formal Lean 4 Certification

## Objective
When designing a new mathematical theory, you rarely guess the sharp constant on the first try. On this workstation you have **SymPy (`sympy_verify`), SageMath (`lab-sagemath`), DuckDB (474M Kreuzer–Skarke polytopes), GUDHI/SnapPy/FLINT, Haskell (`sbv` Z3/CVC5), and PyTorch** right next to Lean 4.

This lab teaches the complete **Working Theorist Loop**:
1. **Explore & Conjecture (`src/conjecture_oracle.py`):** Numerically optimize sharp constants across randomized test instances (e.g., weighted quadratic damping, discrete cycle-graph spectral gap, and Young/AM-GM gaps) and confirm exact symbolic identities with SymPy.
2. **Auto-Emit Lean Stubs:** Automatically generate clean Lean 4 theorem statements into `outputs/generated_stubs.lean`.
3. **Certify Formally in Lean 4 (`lean/DiscoveredTheorems.lean`):** Prove the sharp constants with zero `sorry` and clean `#print axioms` (or bridge transcendental bounds via `/srv/lab/lean/libraries/leancert`).

## Immediate Run
```bash
python src/conjecture_oracle.py
python ../../shared/lean_harness/audit_lean_theory.py lean
```
