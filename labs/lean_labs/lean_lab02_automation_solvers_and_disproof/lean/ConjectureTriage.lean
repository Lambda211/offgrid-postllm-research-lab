/-
Lean Lab 02 — Exercise: Conjecture Triage (Plausible Disproof vs. Automated Proof).
WARNING: TWO of the conjectures below are FALSE!
Before trying to prove any of them, test them with `by plausible` (inside master-workspace)
or `python scripts/falsify_before_proving.py`.
-/
import Mathlib.Tactic
import Plausible

namespace LeanLab02

/-- Conjecture A (Test with `by plausible`!): Is `x^2 + y^2 ≥ 2*x*y` true for all reals? -/
theorem conj_A_amgm (x y : ℝ) : 2 * x * y ≤ x ^ 2 + y ^ 2 := by
  sorry

/-- Conjecture B (SUBTLE TRAP — test with `by plausible`!): Is `(a + b)^2 ≤ 2*(a^2 + b^2)`? Wait: what about `(a + b)^3 ≤ 4*(a^3 + b^3)` for ALL reals? -/
theorem conj_B_trap (a b : ℤ) : (a + b) ^ 3 ≤ 4 * (a ^ 3 + b ^ 3) := by
  -- Run `plausible` here! Hint: try negative integers (a = -1, b = -1).
  sorry

/-- Conjecture C (Discrete integer arithmetic — close with `omega`): -/
theorem conj_C_omega (n m : ℕ) (h1 : 2 * n + 1 ≤ m) (h2 : m ≤ 2 * n + 2) :
    m - 2 * n = 1 ∨ m - 2 * n = 2 := by
  sorry

/-- Conjecture D (Weighted Cauchy-Schwarz — close with `nlinarith` / `sq_nonneg`): -/
theorem conj_D_cauchy (a b c d : ℝ) :
    (a * c + b * d) ^ 2 ≤ (a ^ 2 + b ^ 2) * (c ^ 2 + d ^ 2) := by
  sorry

end LeanLab02
