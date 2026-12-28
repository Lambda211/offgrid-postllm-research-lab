# ICLR / NeurIPS Reproduction & Audit Checklist

Before marking a lab reproduction **Verified**, **Falsified**, or **Inconclusive**, confirm every item:

1. **Claim Extraction:** Quote the exact Table/Figure number, metric, dataset split, and baseline from the local PDF/LaTeX (`local-research-library` MCP).
2. **Environment & Hardware Lock:** Record `git rev-parse HEAD`, Python/PyTorch/ROCm versions, GPU count (`1x` or `2x R9700`), and exact config in MLflow + `outputs/runs.jsonl`.
3. **Immutable Evaluation:** Keep dataset splits and metric evaluators inside `eval/immutable_eval.py` and NEVER modify them while tuning models.
4. **Matched-Compute Audit:** Run `src/compute_audit.py` on both your method and the baseline (verify parameter count, forward FLOPs, and wall-clock step time on `gfx1201`).
5. **Multi-Seed Statistical Rigor:** Run 3–5 seeds and report Mean ± Std, IQM, 95% bootstrap CIs, and paired permutation $p$-values via `src/stats_eval.py`.
6. **Failure Logs & Honest Scale Disclosure:** Preserve failed runs in MLflow and explicitly disclose any batch-size, step-count, or dataset-scale differences from the paper.
7. **Adversarial Audit Pass:** Switch Kilo Code to `adversarial-reviewer` mode to hunt for train/val leakage, silent broadcasting bugs, seed cherry-picking, and unfair baseline hyperparameters.
8. **Own-Words Takeaway & LaTeX Report:** Compile the report in `paper/` using the offline ICLR 2026 or NeurIPS 2026 template.
