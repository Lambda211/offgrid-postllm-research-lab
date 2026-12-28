/-
Lab 06 Formal Verification Artifact — Residual Block Lipschitz Composition Bound.
Verified offline in /srv/lab/lean/master-workspace (`lake env lean lean/LipschitzContractivity.lean`)
using zero `sorry` and standard Lean/Mathlib axioms.
-/
import Mathlib.Topology.MetricSpace.Lipschitz

open NNReal

/-- A residual layer `x ↦ x + f x` where `f` is `K`-Lipschitz is `(1 + K)`-Lipschitz. -/
theorem residual_block_lipschitz {E : Type*} [SeminormedAddCommGroup E]
    {f : E → E} {K : ℝ≥0} (hf : LipschitzWith K f) :
    LipschitzWith (1 + K) (fun x => x + f x) := by
  simpa using (LipschitzWith.id (α := E)).add hf

/-- Composing `n` residual blocks with per-layer Lipschitz constant `K` yields a `(1 + K)^n`-Lipschitz map. -/
theorem residual_stack_lipschitz {E : Type*} [SeminormedAddCommGroup E]
    {f : E → E} {K : ℝ≥0} (hf : LipschitzWith K f) :
    ∀ n : ℕ, LipschitzWith ((1 + K) ^ n) ((fun x => x + f x)^[n])
  | 0 => by
      simpa using (LipschitzWith.id (α := E))
  | n + 1 => by
      rw [Function.iterate_succ', pow_succ']
      exact (residual_block_lipschitz hf).comp (residual_stack_lipschitz hf n)
