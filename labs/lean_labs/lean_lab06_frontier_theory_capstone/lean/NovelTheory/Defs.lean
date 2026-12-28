/-
Lean Lab 06 Capstone — Novel Theory Definitions (`NovelTheory/Defs.lean`).
Replace or extend `VariationalFlow` with your own new mathematical theory!
-/
import Mathlib.Topology.MetricSpace.Basic
import Mathlib.Tactic

namespace NovelTheory

/-- A Metric-Variational Contractive Flow pairs a `K`-contractive operator `T` with
a compatible non-negative energy functional `Φ` decaying at rate `ρ ≤ 1`. -/
structure VariationalFlow (X : Type*) [MetricSpace X] where
  T : X → X
  Φ : X → ℝ
  K : ℝ
  ρ : ℝ
  hK_nonneg : 0 ≤ K
  hK_lt_one : K < 1
  hρ_nonneg : 0 ≤ ρ
  hρ_le_one : ρ ≤ 1
  hΦ_nonneg : ∀ x, 0 ≤ Φ x
  h_contract : ∀ x y, dist (T x) (T y) ≤ K * dist x y
  h_energy_drop : ∀ x, Φ (T x) ≤ ρ * Φ x

/-- Anti-vacuity witness: damped quadratic flow `T x = (1/2) x`, `Φ x = x^2` on `ℝ`. -/
def quadraticDampedFlow : VariationalFlow ℝ where
  T := fun x => (1 / 2 : ℝ) * x
  Φ := fun x => x ^ 2
  K := 1 / 2
  ρ := 1 / 4
  hK_nonneg := by norm_num
  hK_lt_one := by norm_num
  hρ_nonneg := by norm_num
  hρ_le_one := by norm_num
  hΦ_nonneg := fun x => sq_nonneg x
  h_contract := by
    intro x y
    rw [Real.dist_eq, Real.dist_eq]
    have h : (1 / 2 : ℝ) * x - (1 / 2) * y = (1 / 2) * (x - y) := by ring
    rw [h, abs_mul, abs_of_nonneg (by norm_num : (0 : ℝ) ≤ 1 / 2)]
  h_energy_drop := by
    intro x
    change ((1 / 2 : ℝ) * x) ^ 2 ≤ (1 / 4 : ℝ) * x ^ 2
    nlinarith [sq_nonneg x]

end NovelTheory
