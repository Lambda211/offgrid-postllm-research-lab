/-
Lean Lab 06 Capstone — Formal Boundary Sharpness Counterexample (`Counterexamples.lean`).
Proves that relaxing `K < 1` to `K = 1` (non-expansive map) destroys fixed-point existence!
-/
import Mathlib.Topology.MetricSpace.Basic
import Mathlib.Tactic

namespace NovelTheoryCex

/-- Translation `T x = x + 1` on `ℝ` is 1-Lipschitz (`K = 1`) yet has NO fixed point! -/
theorem nonexpansive_no_fixed_point_cex :
    ∃ T : ℝ → ℝ, (∀ x y : ℝ, dist (T x) (T y) ≤ 1 * dist x y) ∧ (∀ x : ℝ, T x ≠ x) := by
  refine ⟨fun x => x + 1, ?_, ?_⟩
  · intro x y
    rw [one_mul, Real.dist_eq, Real.dist_eq]
    have h : (x + 1) - (y + 1) = x - y := by ring
    rw [h]
  · intro x hx
    linarith

#print axioms nonexpansive_no_fixed_point_cex

end NovelTheoryCex
