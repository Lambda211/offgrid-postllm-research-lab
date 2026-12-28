# Lean Lab 05 — Blueprint-Driven Theory Formalization & Adversarial Review (`TauCetiReview` Workflow)

## Objective
Formalizing a real research paper or designing a new mathematical theory fails when you write Lean code ad hoc. Modern large-scale formalization (Terence Tao's Lean Blueprint, `PrimeNumberTheoremAnd`, `TauCetiRoadmap`, `TauCetiReview`) follows a **DAG-First Blueprint Pipeline**:
1. **Author the Mathematical Blueprint (`blueprint/blueprint.tex` + `blueprint/dep_graph.json`):** Every definition, helper lemma, and main theorem is an explicit node with declared dependencies (`\uses{...}`) and target Lean symbol (`\lean{...}`).
2. **Topological Leaf-to-Root Proving:** Feed leaf lemmas first to Kilo Code **`lean-prover`** mode (with NemoChonk 95B + `lean-lsp-mcp` + `search_lean_vault`).
3. **Adversarial Soundness Audit (`adversarial-reviewer` mode):** Verify 100% blueprint symbol coverage, zero `sorry`/`admit`/custom axioms, anti-vacuity instances, and LaTeX-vs-Lean statement fidelity.

## Immediate Run
```bash
python scripts/run_blueprint_audit.py
# Inspect outputs/blueprint_status.md, outputs/dep_graph.dot, and outputs/audit_report.json
```
