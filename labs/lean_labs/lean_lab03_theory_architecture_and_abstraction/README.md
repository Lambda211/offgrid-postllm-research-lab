# Lean Lab 03 — Designing a New Mathematical Theory in Lean 4 (Architecture & Abstraction)

## Objective
Learn how working mathematicians design a **clean, extensible, diamond-free theory library** in Lean 4 (following Mathlib 4 & TauCeti architecture):
- Choosing `structure` (bundled object carrying data) vs. `class` (canonical typeclass instance).
- Separating **Definitions (`Defs.lean`)**, **Normal-Form API & `@[simp]` Lemmas (`BasicAPI.lean`)**, **Main Theorems (`MainTheorems.lean`)**, and **Axiom Audits (`Audit.lean`)**.
- Avoiding the 5 classic Lean 4 theory-design traps (`AntiPatterns.lean`: typeclass diamonds, looping `simp` rules, vacuous hypotheses, universe bloat, and unbundled proof-term friction).

## Included Working Mini-Theory
A complete, sorry-free formalization of **Contractive Metric Systems & Lyapunov Energy Functionals** (`Theory/Defs.lean`, `BasicAPI.lean`, `MainTheorems.lean`, `Audit.lean`), including concrete non-vacuous instances (`dampedScalingSystem`) so you can immediately study, refactor, and generalize it into your own theory.
