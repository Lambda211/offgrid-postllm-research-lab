/-
Lean Lab 04 — Certified Formal Proofs of Oracle-Discovered Sharp Inequalities.
Zero `sorry`; standard Lean/Mathlib axioms only.
-/
import Mathlib.Tactic

namespace LeanLab04

/-- Sharp weighted AM-GM discovered by `src/conjecture_oracle.py` (`C = 1/2`). -/
theorem weighted_amgm_sharp (x y a : ℝ) (ha : 0 < a) :
    x * y ≤ (1 / 2 : ℝ) * (a * x ^ 2 + y ^ 2 / a) := by
  have hsq : 0 ≤ (a * x - y) ^ 2 := sq_nonneg (a * x - y)
  have h1 : 2 * a * (x * y) ≤ a * (a * x ^ 2) + y ^ 2 := by nlinarith
  have h2 : a * (a * x ^ 2 + y ^ 2 / a) = a * (a * x ^ 2) + y ^ 2 := by
    field_simp [ne_of_gt ha]
  have h3 : 2 * a * (x * y) ≤ a * (a * x ^ 2 + y ^ 2 / a) := by linarith
  have h2a : 0 < 2 * a := by linarith
  nlinarith

/-- Sharpness witness: equality holds when `y = a * x` (no constant `< 1/2` can work). -/
theorem weighted_amgm_equality (x a : ℝ) (ha : a ≠ 0) :
    x * (a * x) = (1 / 2 : ℝ) * (a * x ^ 2 + (a * x) ^ 2 / a) := by
  field_simp [ha]
  ring

/-- Quadratic damping inequality on `[0, 1]`. -/
theorem unit_interval_damping_sq (t : ℝ) (h0 : 0 ≤ t) (h1 : t ≤ 1) :
    (1 - t) ^ 2 ≤ 1 - t := by
  nlinarith

/-- Three-term spectral-gap style quadratic lower bound (discrete Dirichlet energy). -/
theorem discrete_cycle_dirichlet_nonneg (x₀ x₁ x₂ x₃ : ℝ) :
    0 ≤ (x₀ - x₁) ^ 2 + (x₁ - x₂) ^ 2 + (x₂ - x₃) ^ 2 + (x₃ - x₀) ^ 2 := by
  positivity

#print axioms weighted_amgm_sharp
#print axioms weighted_amgm_equality
#print axioms unit_interval_damping_sq
#print axioms discrete_cycle_dirichlet_nonneg

end LeanLab04
