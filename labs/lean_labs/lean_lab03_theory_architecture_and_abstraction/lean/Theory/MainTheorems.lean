/-
Lean Lab 03 — Main Theorems (`MainTheorems.lean`):
  1. Geometric contraction along iterates: `dist (orbit x n) (orbit y n) ≤ K^n * dist x y`.
  2. Global uniqueness of fixed points.
  3. Geometric Lyapunov energy decay: `E (orbit x n) ≤ ρ^n * E x`.
-/
import Mathlib.Topology.MetricSpace.Basic
import Mathlib.Tactic

namespace ContractiveTheoryMain

structure System (X : Type*) [MetricSpace X] where
  step : X → X
  K : ℝ
  hK_nonneg : 0 ≤ K
  hK_lt_one : K < 1
  contractive : ∀ x y : X, dist (step x) (step y) ≤ K * dist x y

structure Energy {X : Type*} [MetricSpace X] (S : System X) where
  E : X → ℝ
  ρ : ℝ
  h_nonneg : ∀ x, 0 ≤ E x
  hρ_nonneg : 0 ≤ ρ
  h_drop : ∀ x, E (S.step x) ≤ ρ * E x

theorem iterate_contraction {X : Type*} [MetricSpace X] (S : System X) (x y : X) :
    ∀ n : ℕ, dist (S.step^[n] x) (S.step^[n] y) ≤ S.K ^ n * dist x y
  | 0 => by simp
  | n + 1 => by
      rw [Function.iterate_succ_apply', Function.iterate_succ_apply', pow_succ']
      calc
        dist (S.step (S.step^[n] x)) (S.step (S.step^[n] y))
            ≤ S.K * dist (S.step^[n] x) (S.step^[n] y) := S.contractive _ _
        _ ≤ S.K * (S.K ^ n * dist x y) :=
            mul_le_mul_of_nonneg_left (iterate_contraction S x y n) S.hK_nonneg
        _ = (S.K * S.K ^ n) * dist x y := by ring

theorem fixed_point_unique {X : Type*} [MetricSpace X] (S : System X)
    {x y : X} (hx : S.step x = x) (hy : S.step y = y) : x = y := by
  have h1 : dist x y ≤ S.K * dist x y := by
    have := S.contractive x y
    rwa [hx, hy] at this
  have h2 : (1 - S.K) * dist x y ≤ 0 := by linarith
  have hpos : 0 < 1 - S.K := by linarith [S.hK_lt_one]
  have hd_le : dist x y ≤ 0 := nonpos_of_mul_nonpos_right h2 hpos
  exact dist_le_zero.mp hd_le

theorem energy_geometric_decay {X : Type*} [MetricSpace X] {S : System X}
    (L : Energy S) (x : X) :
    ∀ n : ℕ, L.E (S.step^[n] x) ≤ L.ρ ^ n * L.E x
  | 0 => by simp
  | n + 1 => by
      rw [Function.iterate_succ_apply', pow_succ']
      calc
        L.E (S.step (S.step^[n] x))
            ≤ L.ρ * L.E (S.step^[n] x) := L.h_drop _
        _ ≤ L.ρ * (L.ρ ^ n * L.E x) :=
            mul_le_mul_of_nonneg_left (energy_geometric_decay L x n) L.hρ_nonneg
        _ = (L.ρ * L.ρ ^ n) * L.E x := by ring

#print axioms iterate_contraction
#print axioms fixed_point_unique
#print axioms energy_geometric_decay

end ContractiveTheoryMain
