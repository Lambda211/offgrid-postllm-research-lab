/-
Lean Lab 03 — Theory Architecture: Normal-Form API & `@[simp]` Lemmas (`BasicAPI.lean`).
Rule of thumb: Every `@[simp]` lemma must move strictly toward a canonical normal form!
-/
import Mathlib.Topology.MetricSpace.Basic
import Mathlib.Tactic

namespace ContractiveTheory

structure ContractiveSystemAPI (X : Type*) [MetricSpace X] where
  step : X → X
  K : ℝ
  hK_nonneg : 0 ≤ K
  hK_lt_one : K < 1
  contractive : ∀ x y : X, dist (step x) (step y) ≤ K * dist x y

def ContractiveSystemAPI.orbit {X : Type*} [MetricSpace X] (S : ContractiveSystemAPI X)
    (x₀ : X) (n : ℕ) : X :=
  S.step^[n] x₀

@[simp]
theorem orbit_zero {X : Type*} [MetricSpace X] (S : ContractiveSystemAPI X) (x₀ : X) :
    S.orbit x₀ 0 = x₀ := rfl

@[simp]
theorem orbit_succ {X : Type*} [MetricSpace X] (S : ContractiveSystemAPI X) (x₀ : X) (n : ℕ) :
    S.orbit x₀ (n + 1) = S.step (S.orbit x₀ n) := by
  simp [ContractiveSystemAPI.orbit, Function.iterate_succ_apply']

/-- Closure under composition: composing two contractive systems yields a contractive system with factor `K₁ * K₂`. -/
def ContractiveSystemAPI.comp {X : Type*} [MetricSpace X]
    (S₁ S₂ : ContractiveSystemAPI X) : ContractiveSystemAPI X where
  step := S₁.step ∘ S₂.step
  K := S₁.K * S₂.K
  hK_nonneg := mul_nonneg S₁.hK_nonneg S₂.hK_nonneg
  hK_lt_one := by
    have h1 : S₁.K * S₂.K ≤ S₁.K * 1 := mul_le_mul_of_nonneg_left (le_of_lt S₂.hK_lt_one) S₁.hK_nonneg
    linarith [S₁.hK_lt_one]
  contractive := by
    intro x y
    calc
      dist (S₁.step (S₂.step x)) (S₁.step (S₂.step y))
          ≤ S₁.K * dist (S₂.step x) (S₂.step y) := S₁.contractive _ _
      _ ≤ S₁.K * (S₂.K * dist x y) := mul_le_mul_of_nonneg_left (S₂.contractive x y) S₁.hK_nonneg
      _ = (S₁.K * S₂.K) * dist x y := by ring

end ContractiveTheory
