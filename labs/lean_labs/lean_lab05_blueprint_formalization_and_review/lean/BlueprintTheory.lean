/-
Lean Lab 05 — Complete Blueprint-Matched Formalization (`BlueprintTheory.lean`).
Every single node in `blueprint/dep_graph.json` maps 1-to-1 to a sorry-free declaration below.
-/
import Mathlib.Topology.MetricSpace.Basic
import Mathlib.Tactic

namespace BlueprintLab05

/-- Node `def:perturbed_orbit`: Exact contraction `T` alongside an `ε`-perturbed operator `Ttilde`. -/
structure PerturbedContraction (X : Type*) [MetricSpace X] where
  T : X → X
  Ttilde : X → X
  K : ℝ
  eps : ℝ
  hK_nonneg : 0 ≤ K
  hK_lt_one : K < 1
  heps_nonneg : 0 ≤ eps
  h_contractive : ∀ x y : X, dist (T x) (T y) ≤ K * dist x y
  h_perturb : ∀ x : X, dist (Ttilde x) (T x) ≤ eps

/-- Node `def:witness`: Anti-vacuity witness on `ℝ` (`T x = x/2`, `Ttilde x = x/2 + 1/10`). -/
def dampedPerturbedWitness : PerturbedContraction ℝ where
  T := fun x => (1 / 2 : ℝ) * x
  Ttilde := fun x => (1 / 2 : ℝ) * x + 1 / 10
  K := 1 / 2
  eps := 1 / 10
  hK_nonneg := by norm_num
  hK_lt_one := by norm_num
  heps_nonneg := by norm_num
  h_contractive := by
    intro x y
    rw [Real.dist_eq, Real.dist_eq]
    have h : (1 / 2 : ℝ) * x - (1 / 2) * y = (1 / 2) * (x - y) := by ring
    rw [h, abs_mul, abs_of_nonneg (by norm_num : (0 : ℝ) ≤ 1 / 2)]
  h_perturb := by
    intro x
    rw [Real.dist_eq]
    have h : (1 / 2 : ℝ) * x + 1 / 10 - (1 / 2) * x = 1 / 10 := by ring
    rw [h, abs_of_nonneg (by norm_num : (0 : ℝ) ≤ 1 / 10)]

/-- Node `lem:one_step_error`: Triangle inequality + contraction one-step recursion. -/
lemma one_step_perturbation_bound {X : Type*} [MetricSpace X]
    (P : PerturbedContraction X) (x y : X) :
    dist (P.Ttilde x) (P.T y) ≤ P.K * dist x y + P.eps := by
  calc
    dist (P.Ttilde x) (P.T y)
        ≤ dist (P.Ttilde x) (P.T x) + dist (P.T x) (P.T y) := dist_triangle _ _ _
    _ ≤ P.eps + P.K * dist x y := add_le_add (P.h_perturb x) (P.h_contractive x y)
    _ = P.K * dist x y + P.eps := by ring

/-- Node `lem:iter_inductive`: Exact closed-form finite-horizon shadowing bound. -/
lemma perturbed_orbit_closed_form {X : Type*} [MetricSpace X]
    (P : PerturbedContraction X) {xstar : X} (hfix : P.T xstar = xstar) (x₀ : X) :
    ∀ n : ℕ, dist (P.Ttilde^[n] x₀) xstar ≤
      P.K ^ n * dist x₀ xstar + P.eps * (1 - P.K ^ n) / (1 - P.K)
  | 0 => by
      simp
  | n + 1 => by
      have hpos : 0 < 1 - P.K := by linarith [P.hK_lt_one]
      have hne : (1 - P.K) ≠ 0 := ne_of_gt hpos
      rw [Function.iterate_succ_apply']
      calc
        dist (P.Ttilde (P.Ttilde^[n] x₀)) xstar
            = dist (P.Ttilde (P.Ttilde^[n] x₀)) (P.T xstar) := by rw [hfix]
        _ ≤ P.K * dist (P.Ttilde^[n] x₀) xstar + P.eps := one_step_perturbation_bound P _ _
        _ ≤ P.K * (P.K ^ n * dist x₀ xstar + P.eps * (1 - P.K ^ n) / (1 - P.K)) + P.eps := by
            have ih := perturbed_orbit_closed_form P hfix x₀ n
            nlinarith [P.hK_nonneg]
        _ = P.K ^ (n + 1) * dist x₀ xstar + P.eps * (1 - P.K ^ (n + 1)) / (1 - P.K) := by
            rw [pow_succ']
            field_simp [hne]
            ring

/-- Node `thm:shadowing_bound`: Uniform all-time perturbation stability bound `K^n d(x₀, x*) + ε / (1 - K)`. -/
theorem perturbed_orbit_stability {X : Type*} [MetricSpace X]
    (P : PerturbedContraction X) {xstar : X} (hfix : P.T xstar = xstar) (x₀ : X) (n : ℕ) :
    dist (P.Ttilde^[n] x₀) xstar ≤ P.K ^ n * dist x₀ xstar + P.eps / (1 - P.K) := by
  have hclosed := perturbed_orbit_closed_form P hfix x₀ n
  have hpos : 0 < 1 - P.K := by linarith [P.hK_lt_one]
  have hKn : 0 ≤ P.K ^ n := pow_nonneg P.hK_nonneg n
  have hfrac : P.eps * (1 - P.K ^ n) / (1 - P.K) ≤ P.eps / (1 - P.K) := by
    apply div_le_div_of_nonneg_right _ (le_of_lt hpos)
    nlinarith [P.heps_nonneg]
  linarith

#print axioms one_step_perturbation_bound
#print axioms perturbed_orbit_closed_form
#print axioms perturbed_orbit_stability

end BlueprintLab05
