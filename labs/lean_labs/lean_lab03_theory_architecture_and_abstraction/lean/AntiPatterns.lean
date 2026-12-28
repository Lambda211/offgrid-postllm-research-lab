/-
Lean Lab 03 — Catalog of 5 Classic Theory-Design Anti-Patterns (Read-Only Reference).

1. TYPECLASS DIAMONDS: Never define two unrelated `class` hierarchies that both carry a
   `MetricSpace` field; take `[MetricSpace X]` as a shared parameter instead.
2. LOOPING `@[simp]` LEMMAS: Never tag a commutativity or symmetric expansion rule (e.g.,
   `a + b = b + a` or `x = f (g x)`) with `@[simp]` — `simp` will hit max recursion depth.
3. VACUOUS STRUCTURES: Always prove at least one concrete instance (like `halfScalingSystem`).
   If a structure's axioms contradict each other, every theorem over it holds vacuously!
4. PREMATURE `noncomputable` / `Classical.choose`: Keep definitions constructive whenever
   possible so concrete examples simplify cleanly by `rfl` / `norm_num`.
5. MONOLITHIC 200-LINE PROOFS: Decompose into reusable 5-15 line lemmas in `BasicAPI.lean`
   so NemoChonk + `lean_multi_attempt` can synthesize each step reliably.
-/
import Mathlib.Tactic

namespace AntiPatternNotes
theorem reminder_modular_design : True := trivial
end AntiPatternNotes
