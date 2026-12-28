/-
Lean Lab 06 Capstone — Modular Helper Lemmas (`NovelTheory/Lemmas.lean`).
-/
import Mathlib.Topology.MetricSpace.Basic
import Mathlib.Tactic

namespace NovelTheoryLemmas

structure FlowCore (X : Type*) [MetricSpace X] where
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

lemma iterate_dist_decay {X : Type*} [MetricSpace X] (F : FlowCore X) (x y : X) :
    ∀ n : ℕ, dist (F.T^[n] x) (F.T^[n] y) ≤ F.K ^ n * dist x y
  | 0 => by simp
  | n + 1 => by
      rw [Function.iterate_succ_apply', Function.iterate_succ_apply', pow_succ']
      calc
        dist (F.T (F.T^[n] x)) (F.T (F.T^[n] y))
            ≤ F.K * dist (F.T^[n] x) (F.T^[n] y) := F.h_contract _ _
        _ ≤ F.K * (F.K ^ n * dist x y) :=
            mul_le_mul_of_nonneg_left (iterate_dist_decay F x y n) F.hK_nonneg
        _ = (F.K * F.K ^ n) * dist x y := by ring

lemma iterate_energy_decay {X : Type*} [MetricSpace X] (F : FlowCore X) (x : X) :
    ∀ n : ℕ, F.Φ (F.T^[n] x) ≤ F.ρ ^ n * F.Φ x
  | 0 => by simp
  | n + 1 => by
      rw [Function.iterate_succ_apply', pow_succ']
      calc
        F.Φ (F.T (F.T^[n] x)) ≤ F.ρ * F.Φ (F.T^[n] x) := F.h_energy_drop _
        _ ≤ F.ρ * (F.ρ ^ n * F.Φ x) :=
            mul_le_mul_of_nonneg_left (iterate_energy_decay F x n) F.hρ_nonneg
        _ = (F.ρ * F.ρ ^ n) * F.Φ x := by ring

lemma consecutive_step_decay {X : Type*} [MetricSpace X] (F : FlowCore X) (x : X) (n : ℕ) :
    dist (F.T^[n + 1] x) (F.T^[n] x) ≤ F.K ^ n * dist (F.T x) x := by
  rw [Function.iterate_succ_apply]
  exact iterate_dist_decay F (F.T x) x n

end NovelTheoryLemmas
