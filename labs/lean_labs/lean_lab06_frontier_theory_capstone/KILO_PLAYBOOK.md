# Kilo Code Playbook — Lean Lab 06 Grand Capstone (New Theory Design)

Orchestrate ALL 5 research modes in VS Code / Kilo Code with **NemoChonk 95B**:

1. **Literature & Prior Art (`theorist` mode):**
   > "Search `search_arxiv_domains` (categories `math.FA`, `math.OC`, `math.AP`), `search_lean_vault` (`repo_filter='TauCeti'` and `repo_filter='optlib'`), and local Stacks/nLab/Kiwix (`search_kiwix`) for optimal-transport / gradient-flow contraction theorems. Identify one exact gap where we can generalize `NovelTheory/Defs.lean`."
2. **Computational Stress-Test (`lab-runner` mode):**
   > "Extend `src/numerical_probe.py` to test non-Euclidean Bregman / Wasserstein divergences and verify no counterexamples violate our proposed generalization."
3. **Formalization (`lean-prover` mode):**
   > "Add the new definitions to `lean/NovelTheory/Defs.lean`, helper lemmas to `Lemmas.lean`, main theorem to `MainTheorem.lean`, and a sharp failure counterexample to `Counterexamples.lean`. Use `lean_loogle`, `lean-explore-local`, `lean_goal`, and `lean_multi_attempt` until `lean_diagnostic_messages` returns 0 errors."
4. **Adversarial Review (`adversarial-reviewer` mode):**
   > "Audit the entire `lean/NovelTheory/` directory against `shared/lean_harness/THEORY_DESIGN_RUBRIC.md` and run `python scripts/run_capstone_pipeline.py --compile`."
5. **Compile Offline Paper:**
   ```bash
   (cd paper && pdflatex -interaction=nonstopmode theory_paper.tex)
   ```
