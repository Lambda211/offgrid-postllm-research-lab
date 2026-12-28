/-
Lean Lab 01 — Exercise File (Infra Probe).
Practice using Kilo Code `lean-prover` mode + `lean-lsp-mcp` (`lean_loogle`,
`lean-explore-local`, `lean_goal`, `lean_multi_attempt`, `search_lean_vault`)
to close these 3 warm-up goals WITHOUT guessing Mathlib names!
-/
import Mathlib.Topology.MetricSpace.Lipschitz
import Mathlib.Tactic

namespace LeanLab01

/-- Warmup 1: Query `lean_loogle` for `?a + ?b = ?b + ?a` or close with `ring`. -/
theorem warmup_comm_sq (a b : ℝ) : (a + b) ^ 2 = a ^ 2 + 2 * a * b + b ^ 2 := by
  sorry

/-- Warmup 2: Query `lean_loogle` for `dist` triangle inequality on `MetricSpace`. -/
theorem warmup_metric_quad {α : Type*} [PseudoMetricSpace α] (a b c d : α) :
    dist a d ≤ dist a b + dist b c + dist c d := by
  sorry

/-- Warmup 3: Query `lean-explore-local` for `LipschitzWith.comp`. -/
theorem warmup_lipschitz_comp {α β γ : Type*}
    [PseudoEMetricSpace α] [PseudoEMetricSpace β] [PseudoEMetricSpace γ]
    {f : β → γ} {g : α → β} {Kf Kg : NNReal}
    (hf : LipschitzWith Kf f) (hg : LipschitzWith Kg g) :
    LipschitzWith (Kf * Kg) (f ∘ g) := by
  sorry

end LeanLab01
