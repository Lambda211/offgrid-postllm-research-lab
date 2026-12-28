# Lean Lab 06 — Grand Capstone: Designing & Certifying a Novel Mathematical Theory End-to-End

## Objective
This capstone is your **reusable master template** for designing a brand-new mathematical theory on your off-grid workstation—uniting **every agent mode and harness**:
1. **Literature Synthesis (`theorist` mode):** Mine `search_arxiv_domains` (36 categories), `read_arxiv_latex`, `search_lean_vault` (TauCeti + 57 vaults), Stacks Project, nLab, and Jacob Lurie's monographs.
2. **Numerical / Computational Exploration (`src/numerical_probe.py`):** Probe theoretical constants, observe asymptotic tightness, and stress-test boundary breakdown regimes ($K \to 1^-$) with publication plots (`paper/theory_validation.pdf`).
3. **Blueprint DAG (`blueprint/theory_blueprint.tex` + `blueprint/dep_graph.json`):** Maintain a clean, acyclic theorem roadmap.
4. **Modular, Certified Lean 4 Library (`lean/NovelTheory/`):**
   - `Defs.lean` — Core structures (`VariationalContractiveFlow`) + non-vacuous witnesses
   - `Lemmas.lean` — Telescopic bounds, energy monotonicity, iterate contraction
   - `MainTheorem.lean` — Main convergence, uniqueness, and perturbation stability theorems
   - `Counterexamples.lean` — Formal proof of **sharpness** (proving $K=1$ fails fixed-point existence via $x \mapsto x + 1$)
   - `Audit.lean` — Exhaustive `#print axioms` audit
5. **Publication-Grade LaTeX Paper (`paper/theory_paper.tex`):** Auto-populated with blueprint coverage table and empirical validation plot.

## Immediate Run
```bash
python scripts/run_capstone_pipeline.py
# On offgrid machine (with Lean + TeX Live):
python scripts/run_capstone_pipeline.py --compile
(cd paper && pdflatex -interaction=nonstopmode theory_paper.tex)
```
