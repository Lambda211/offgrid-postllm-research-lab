# Lean 4 Mathematical Theory-Design & Soundness Rubric (TauCetiReview Standard)

Use this rubric with Kilo Code's **`adversarial-reviewer`** and **`lean-prover`** modes before declaring any newly formalized theory complete:

1. **Disproof First (Anti-Waste):** Test every new conjecture with `Plausible` (or `oracle_bridge.py::random_falsify`) on edge cases (0, 1, negative, degenerate metric, boundary constant $K=1$) before spending proof time.
2. **Zero Cheating & Standard Axioms Only:**
   - Zero `sorry`, `admit`, `axiom`, `unsafe`, `@[implemented_by]`, or `native_decide`.
   - Run `#print axioms <MainTheorem>` and verify ONLY `{propext, Classical.choice, Quot.sound}` appear.
3. **Anti-Vacuity Audit:** Every new `structure` or `class` MUST have at least one concrete non-trivial **instance/example** proved in Lean (proving your axioms are consistent and not vacuously satisfied by `False`).
4. **Sharpness / Boundary Counterexample:** For every key hypothesis (e.g., strict contraction $K < 1$), formalize a concrete **counterexample** showing the conclusion fails when the hypothesis is dropped (e.g., $K = 1$ translation $x \mapsto x + 1$ has no fixed point).
5. **Abstraction Hygiene (Mathlib & TauCeti Idioms):**
   - Prefer `structure` for bundled mathematical objects carrying data (`ContractiveFlow`), and `class` only for canonical typeclass instances without diamonds.
   - Write small `@[simp]` lemmas that strictly simplify expressions (never loop!) and keep proofs modular (<40 lines per lemma).
6. **Statement-vs-LaTeX Parity:** Every node in `blueprint/dep_graph.json` maps 1-to-1 to a Lean declaration whose mathematical meaning matches the LaTeX statement without hidden extra hypotheses.
