/-
Lean Lab 02 — Reference Solution:
  - True conjectures proved cleanly with zero `sorry` (`nlinarith`, `omega`, `positivity`, `aesop`).
  - False conjecture B formally DISPROVED with an explicit counterexample (`¬ ∀ a b : ℤ, ...`)
    and then REPAIRED with the sharp hypothesis `0 ≤ a` and `0 ≤ b`!
-/
import Mathlib.Tactic

namespace LeanLab02

/-- True: AM-GM quadratic form. -/
theorem conj_A_amgm (x y : ℝ) : 2 * x * y ≤ x ^ 2 + y ^ 2 := by
  nlinarith [sq_nonneg (x - y)]

/-- Formal DISPROOF of the unguarded Conjecture B via counterexample `a = -1, b = -1` (-8 > -8 is false? Check a = -2, b = 1 -> (-1)^3 = -1 vs 4*(-8+1) = -28!). -/
theorem conj_B_is_false : ¬ (∀ a b : ℤ, (a + b) ^ 3 ≤ 4 * (a ^ 3 + b ^ 3)) := by
  intro h
  have hbad := h (-2) 1
  norm_num at hbad

/-- REPAIRED Conjecture B: holds for all non-negative reals! -/
theorem conj_B_repaired (a b : ℝ) (ha : 0 ≤ a) (hb : 0 ≤ b) :
    (a + b) ^ 3 ≤ 4 * (a ^ 3 + b ^ 3) := by
  have hsq : 0 ≤ (a + b) * (a - b) ^ 2 := by positivity
  nlinarith

/-- True: Presburger integer arithmetic closed in one line by `omega`. -/
theorem conj_C_omega (n m : ℕ) (h1 : 2 * n + 1 ≤ m) (h2 : m ≤ 2 * n + 2) :
    m - 2 * n = 1 ∨ m - 2 * n = 2 := by
  omega

/-- True: 2D Cauchy-Schwarz via Lagrange's identity. -/
theorem conj_D_cauchy (a b c d : ℝ) :
    (a * c + b * d) ^ 2 ≤ (a ^ 2 + b ^ 2) * (c ^ 2 + d ^ 2) := by
  nlinarith [sq_nonneg (a * d - b * c)]

/-- Bonus: Strict positivity + rational bound for ML gradient step stability. -/
theorem step_size_contraction_factor (L η : ℝ) (hL : 0 < L) (hη0 : 0 < η) (hη : η < 2 / L) :
    |1 - η * L| < 1 := by
  rw [abs_lt]
  have h1 : η * L < 2 := by
    have := (lt_div_iff₀ hL).mp hη
    linarith
  have h2 : 0 < η * L := mul_pos hη0 hL
  constructor <;> linarith

#print axioms conj_A_amgm
#print axioms conj_B_is_false
#print axioms conj_B_repaired
#print axioms conj_C_omega
#print axioms conj_D_cauchy
#print axioms step_size_contraction_factor

end LeanLab02
