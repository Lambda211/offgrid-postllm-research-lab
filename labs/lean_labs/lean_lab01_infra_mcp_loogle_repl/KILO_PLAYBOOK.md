# Kilo Code Playbook — Lean Lab 01 (Infrastructure, MCP & Search Mastery)

Open `/srv/lab/lean/master-workspace` (or this lab after spawning with `new-offline-lean-project.sh`) in VS Code / Kilo Code, select **`lean-prover`** mode with **NemoChonk 95B Profile A**, and run these 4 drills:

1. **Drill 1 — Zero-Guessing Lemma Discovery:**
   > "Using `lean_loogle` and `lean-explore-local` (NEVER guessing lemma names), find the exact Mathlib 4 lemma for the composition of two `LipschitzWith` functions and close `warmup_lipschitz_comp` in `InfraProbe.lean`."
2. **Drill 2 — Parallel Tactic Exploration:**
   > "Use `lean_goal` on `warmup_metric_quad` and run `lean_multi_attempt` with 3 candidate tactic scripts (`linarith [dist_triangle a b c, dist_triangle a c d]`, `calc ...`, and `aesop`) to compare which closes cleanly."
3. **Drill 3 — Cross-Vault Semantic Recall (Qdrant `lean4_formal_vault`):**
   > "Call `search_lean_vault(query='Wasserstein optimal transport contraction', repo_filter='TauCeti')` and `search_lean_vault(query='convex optimization convergence', repo_filter='optlib')`. Summarize the exact Lean file paths and theorem signatures."
4. **Drill 4 — Axiom Purity Verification:**
   > "Verify `Solution.lean` produces 0 diagnostics via `lean_diagnostic_messages` and confirm `#print axioms` lists ONLY `propext`, `Classical.choice`, and `Quot.sound`."
