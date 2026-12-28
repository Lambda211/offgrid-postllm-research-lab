/-
Lean Lab 01 — Complete Sorry-Free Reference Solution + Axiom Audit.
Compile offline:
  (cd /srv/lab/lean/master-workspace && lake env lean <path>/Solution.lean)
-/
import Mathlib.Topology.MetricSpace.Lipschitz
import Mathlib.Tactic

namespace LeanLab01

theorem warmup_comm_sq (a b : ℝ) : (a + b) ^ 2 = a ^ 2 + 2 * a * b + b ^ 2 := by
  ring

theorem warmup_metric_quad {α : Type*} [PseudoMetricSpace α] (a b c d : α) :
    dist a d ≤ dist a b + dist b c + dist c d := by
  calc
    dist a d ≤ dist a c + dist c d := dist_triangle a c d
    _ ≤ (dist a b + dist b c) + dist c d := by
      gcongr
      exact dist_triangle a b c

theorem warmup_lipschitz_comp {α β γ : Type*}
    [PseudoEMetricSpace α] [PseudoEMetricSpace β] [PseudoEMetricSpace γ]
    {f : β → γ} {g : α → β} {Kf Kg : NNReal}
    (hf : LipschitzWith Kf f) (hg : LipschitzWith Kg g) :
    LipschitzWith (Kf * Kg) (f ∘ g) :=
  hf.comp hg

#print axioms warmup_comm_sq
#print axioms warmup_metric_quad
#print axioms warmup_lipschitz_comp

end LeanLab01
