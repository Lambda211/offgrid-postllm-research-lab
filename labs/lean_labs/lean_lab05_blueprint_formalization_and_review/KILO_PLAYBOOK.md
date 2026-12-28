# Kilo Code Playbook — Lean Lab 05 (Blueprint DAG & TauCetiReview Audit)

1. **Run Blueprint DAG + Coverage Audit:**
   ```bash
   python scripts/run_blueprint_audit.py
   # On offgrid machine with Graphviz installed, render the dependency diagram:
   dot -Tpdf outputs/dep_graph.dot -o outputs/dep_graph.pdf
   ```
2. **Mode 1 (`adversarial-reviewer`) — TauCetiReview Soundness Audit:**
   > "Read `shared/lean_harness/THEORY_DESIGN_RUBRIC.md`, `blueprint/blueprint.tex`, and `lean/BlueprintTheory.lean`. Audit statement-vs-LaTeX parity: does `perturbed_orbit_stability` carry any hidden hypothesis missing from Theorem 1 of `blueprint.tex`?"
3. **Mode 2 (`theorist` + `lean-prover`) — Add a New Node to Your Blueprint:**
   > "Add node `thm:two_perturbed_orbits` bounding $d(\widetilde{T}^n(x_0), \widetilde{T}^n(y_0))$ to `blueprint/dep_graph.json`, prove it in `lean/BlueprintTheory.lean`, and re-run `scripts/run_blueprint_audit.py --compile`."
