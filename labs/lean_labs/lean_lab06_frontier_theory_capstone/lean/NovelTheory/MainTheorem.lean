/-
Lean Lab 06 Capstone — Main Convergence, Uniqueness & Energy Stability Theorem.
-/
import Mathlib.Topology.MetricSpace.Basic
import Mathlib.Tactic

namespace NovelTheoryMain

structure Flow (X : Type*) [MetricSpace X] where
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

theorem global_fixed_point_uniqueness {X : Type*} [MetricSpace X] (F : Flow X)
    {x y : X} (hx : F.T x = x) (hy : F.T y = y) : x = y := by
  have h1 : dist x y ≤ F.K * dist x y := by
    have := F.h_contract x y
    rwa [hx, hy] at this
  have h2 : (1 - F.K) * dist x y ≤ 0 := by linarith
  have hpos : 0 < 1 - F.K := by linarith [F.hK_lt_one]
  exact dist_le_zero.mp (nonpos_of_mul_nonpos_right h2 hpos)

lemma flow_iter_dist {X : Type*} [MetricSpace X] (F : Flow X) (x y : X) :
    ∀ n : ℕ, dist (F.T^[n] x) (F.T^[n] y) ≤ F.K ^ n * dist x y
  | 0 => by simp
  | n + 1 => by
      rw [Function.iterate_succ_apply', Function.iterate_succ_apply', pow_succ']
      calc
        dist (F.T (F.T^[n] x)) (F.T (F.T^[n] y))
            ≤ F.K * dist (F.T^[n] x) (F.T^[n] y) := F.h_contract _ _
        _ ≤ F.K * (F.K ^ n * dist x y) :=
            mul_le_mul_of_nonneg_left (flow_iter_dist F x y n) F.hK_nonneg
        _ = (F.K * F.K ^ n) * dist x y := by ring

lemma flow_iter_energy {X : Type*} [MetricSpace X] (F : Flow X) (x : X) :
    ∀ n : ℕ, F.Φ (F.T^[n] x) ≤ F.ρ ^ n * F.Φ x
  | 0 => by simp
  | n + 1 => by
      rw [Function.iterate_succ_apply', pow_succ']
      calc
        F.Φ (F.T (F.T^[n] x)) ≤ F.ρ * F.Φ (F.T^[n] x) := F.h_energy_drop _
        _ ≤ F.ρ * (F.ρ ^ n * F.Φ x) :=
            mul_le_mul_of_nonneg_left (flow_iter_energy F x n) F.hρ_nonneg
        _ = (F.ρ * F.ρ ^ n) * F.Φ x := by ring

lemma fixed_point_iter {X : Type*} [MetricSpace X] (F : Flow X) {xstar : X}
    (hfix : F.T xstar = xstar) : ∀ n : ℕ, F.T^[n] xstar = xstar
  | 0 => rfl
  | n + 1 => by
      rw [Function.iterate_succ_apply', fixed_point_iter F hfix n, hfix]

/-- Main Capstone Theorem: Simultaneous geometric metric convergence AND geometric energy decay
toward the unique equilibrium `xstar`. -/
theorem variational_flow_stability_theorem {X : Type*} [MetricSpace X] (F : Flow X)
    {xstar : X} (hfix : F.T xstar = xstar) (x₀ : X) (n : ℕ) :
    dist (F.T^[n] x₀) xstar ≤ F.K ^ n * dist x₀ xstar ∧
    F.Φ (F.T^[n] x₀) ≤ F.ρ ^ n * F.Φ x₀ ∧
    (∀ y : X, F.T y = y → y = xstar) := by
  refine ⟨?_, flow_iter_energy F x₀ n, fun y hy => global_fixed_point_uniqueness F hy hfix⟩
  have h := flow_iter_dist F x₀ xstar n
  rwa [fixed_point_iter F hfix n] at h

#print axioms global_fixed_point_uniqueness
#print axioms variational_flow_stability_theorem

end NovelTheoryMain
