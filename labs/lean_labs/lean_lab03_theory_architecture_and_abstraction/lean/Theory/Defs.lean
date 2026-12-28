/-
Lean Lab 03 — Theory Architecture: Core Definitions (`Defs.lean`).
Design pattern: Use `structure` (NOT `class`) for mathematical systems carrying explicit
maps and parameters, while taking `[MetricSpace X]` as a canonical typeclass argument.
-/
import Mathlib.Topology.MetricSpace.Basic
import Mathlib.Tactic

namespace ContractiveTheory

/-- A discrete dynamical system `step : X → X` on a metric space with contraction factor `K < 1`. -/
structure ContractiveSystem (X : Type*) [MetricSpace X] where
  step : X → X
  K : ℝ
  hK_nonneg : 0 ≤ K
  hK_lt_one : K < 1
  contractive : ∀ x y : X, dist (step x) (step y) ≤ K * dist x y

/-- A Lyapunov energy functional compatible with a `ContractiveSystem`. -/
structure LyapunovFunctional {X : Type*} [MetricSpace X] (S : ContractiveSystem X) where
  energy : X → ℝ
  decayRate : ℝ
  h_nonneg : ∀ x, 0 ≤ energy x
  h_rate_nonneg : 0 ≤ decayRate
  h_rate_le_one : decayRate ≤ 1
  h_drop : ∀ x, energy (S.step x) ≤ decayRate * energy x

/-- Orbit iterate `x_n = S.step^[n] x₀`. -/
def ContractiveSystem.orbit {X : Type*} [MetricSpace X] (S : ContractiveSystem X)
    (x₀ : X) (n : ℕ) : X :=
  S.step^[n] x₀

/-- Anti-vacuity witness: concrete contractive system `x ↦ (1/2) * x` on `ℝ`. -/
def halfScalingSystem : ContractiveSystem ℝ where
  step := fun x => (1 / 2 : ℝ) * x
  K := 1 / 2
  hK_nonneg := by norm_num
  hK_lt_one := by norm_num
  contractive := by
    intro x y
    rw [Real.dist_eq, Real.dist_eq]
    have h : (1 / 2 : ℝ) * x - (1 / 2) * y = (1 / 2) * (x - y) := by ring
    rw [h, abs_mul, abs_of_nonneg (by norm_num : (0 : ℝ) ≤ 1 / 2)]

/-- Anti-vacuity witness: quadratic Lyapunov energy `E(x) = x^2` with decay rate `1/4`. -/
def quadraticLyapunov : LyapunovFunctional halfScalingSystem where
  energy := fun x => x ^ 2
  decayRate := 1 / 4
  h_nonneg := fun x => sq_nonneg x
  h_rate_nonneg := by norm_num
  h_rate_le_one := by norm_num
  h_drop := by
    intro x
    change ((1 / 2 : ℝ) * x) ^ 2 ≤ (1 / 4 : ℝ) * x ^ 2
    nlinarith [sq_nonneg x]

end ContractiveTheory
