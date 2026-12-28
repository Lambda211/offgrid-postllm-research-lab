#!/usr/bin/env python3
"""
Lab 06 Capstone Reference Solution — End-to-End ICLR/NeurIPS Reproduction,
Adversarial Falsification Audit, Formal Lean 4 Lemma Bridge & LaTeX Report.
"""
import argparse
import sys
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F
from torch.nn.utils.parametrizations import spectral_norm

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src"))
sys.path.insert(0, str(ROOT / "eval"))

from compute_audit import audit_model_compute
from immutable_eval import evaluate_ood_and_lipschitz
from repro_utils import RunLogger, get_device, seed_everything
from stats_eval import paired_permutation_pvalue, save_comparison_plot, summarize_methods_to_latex


def make_concentric_rings(n: int = 2048, dim: int = 16, seed: int = 0) -> tuple[torch.Tensor, torch.Tensor]:
    rng = np.random.default_rng(seed)
    x = rng.normal(0.0, 1.0, size=(n, dim)).astype(np.float32)
    r = np.linalg.norm(x[:, :4], axis=1)
    y = (r > np.median(r)).astype(np.int64)
    return torch.from_numpy(x), torch.from_numpy(y)


class DeepResMLP(nn.Module):
    def __init__(self, dim: int = 16, width: int = 64, depth: int = 12, use_spectral_norm: bool = False):
        super().__init__()
        wrap = (lambda m: spectral_norm(m)) if use_spectral_norm else (lambda m: m)
        self.in_proj = wrap(nn.Linear(dim, width))
        self.blocks = nn.ModuleList([
            nn.Sequential(wrap(nn.Linear(width, width)), nn.ReLU(), wrap(nn.Linear(width, width)))
            for _ in range(depth)
        ])
        self.scale = 0.25 if use_spectral_norm else 1.0
        self.head = wrap(nn.Linear(width, 2))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        h = F.relu(self.in_proj(x))
        for blk in self.blocks:
            h = h + self.scale * blk(h)
        return self.head(h)


def train_capstone(method: str, seed: int, tr_x, tr_y, va_x, va_y, args, device: torch.device) -> dict[str, float]:
    seed_everything(seed)
    use_sn = (method == "spectral_resmlp")
    model = DeepResMLP(depth=args.depth, use_spectral_norm=use_sn).to(device)
    audit = audit_model_compute(model, (1, tr_x.size(1)), device=str(device))
    opt = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=1e-4)

    with RunLogger("lab06_capstone_lipschitz", f"{method}_s{seed}", {"method": method, "seed": seed, **audit}, ROOT / "outputs") as logger:
        for epoch in range(1, args.epochs + 1):
            model.train()
            perm = torch.randperm(len(tr_x))
            for s in range(0, len(tr_x), args.batch_size):
                idx = perm[s : s + args.batch_size]
                loss = F.cross_entropy(model(tr_x[idx].to(device)), tr_y[idx].to(device))
                opt.zero_grad(set_to_none=True)
                loss.backward()
                opt.step()
        metrics = evaluate_ood_and_lipschitz(model, va_x, va_y, device=device)
        for k, v in metrics.items():
            logger.log_metric(k, v, step=args.epochs)
        print(f"  [{method:18s} | seed={seed}] clean={metrics['clean_acc']:5.2f}% | OOD={metrics['ood_acc']:5.2f}% | p95_Lip={metrics['emp_lip_p95']:6.2f}")
        return metrics


def run_adversarial_leakage_audit(tr_x: torch.Tensor, va_x: torch.Tensor) -> None:
    tr_set = {tuple(np.round(r, 4)) for r in tr_x.numpy()}
    overlap = sum(1 for r in va_x.numpy() if tuple(np.round(r, 4)) in tr_set)
    assert overlap == 0, f"DATA LEAKAGE DETECTED: {overlap} val samples appear in train!"
    print("  [PASS] Adversarial Audit: 0 overlapping rows between train and validation splits.")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--smoke", action="store_true")
    ap.add_argument("--seeds", type=int, nargs="+", default=None)
    ap.add_argument("--depth", type=int, default=12)
    ap.add_argument("--epochs", type=int, default=30)
    ap.add_argument("--batch-size", type=int, default=128)
    ap.add_argument("--lr", type=float, default=2e-3)
    args = ap.parse_args()

    if args.smoke:
        args.seeds = args.seeds or [0, 1]
        args.epochs, args.depth = 10, 6
    else:
        args.seeds = args.seeds or [0, 1, 2, 3, 4]

    device = get_device()
    tr_x, tr_y = make_concentric_rings(1024 if args.smoke else 2048, seed=1)
    va_x, va_y = make_concentric_rings(256 if args.smoke else 512, seed=999)

    print(f"=== Lab 06 Capstone: Lipschitz Residual Stability + Formal Lean 4 Lemma (device={device}) ===")
    run_adversarial_leakage_audit(tr_x, va_x)

    ood_res, lip_res = {}, {}
    for method in ("unconstrained_mlp", "spectral_resmlp"):
        runs = [train_capstone(method, s, tr_x, tr_y, va_x, va_y, args, device) for s in args.seeds]
        ood_res[method] = [r["ood_acc"] for r in runs]
        lip_res[method] = [r["emp_lip_p95"] for r in runs]

    print(f"Paired p-value (OOD Acc): p={paired_permutation_pvalue(ood_res['spectral_resmlp'], ood_res['unconstrained_mlp']):.4f}")
    print(f"Paired p-value (p95 Lip): p={paired_permutation_pvalue(lip_res['spectral_resmlp'], lip_res['unconstrained_mlp']):.4f}")

    (ROOT / "paper").mkdir(parents=True, exist_ok=True)
    tex_ood = summarize_methods_to_latex(ood_res, metric_name="OOD Acc (\\%)", label="tab:lab06_ood")
    tex_lip = summarize_methods_to_latex(lip_res, metric_name="p95 Empirical Lip ($\\downarrow$)", label="tab:lab06_lip")
    (ROOT / "paper/results_table.tex").write_text(tex_ood + "\n\n" + tex_lip + "\n")
    save_comparison_plot(lip_res, "Empirical p95 Lipschitz Constant (lower is better)", ROOT / "paper/lipschitz_audit.pdf", "Lab 06: Spectral Norm Lipschitz Bound")

    report = r"""\documentclass{article}
\usepackage{booktabs,graphicx,amsmath,amssymb}
\title{Lab 06 Capstone Reproduction Report: Spectral-Norm Residual Lipschitz Stability}
\author{Off-Grid ML Research Lab}
\begin{document}
\maketitle
\begin{abstract}
We formally verify the compositional residual Lipschitz bound $(1+K)^n$ in Lean 4 (\texttt{lean/LipschitzContractivity.lean}) and empirically audit deep residual networks under OOD perturbations across multiple seeds with zero train/val leakage.
\end{abstract}
\section{Formal Bound \& Empirical Results}
\input{results_table.tex}
\begin{figure}[h]
\centering
\includegraphics[width=0.75\linewidth]{lipschitz_audit.pdf}
\caption{Empirical p95 local Lipschitz constant across seeds.}
\end{figure}
\end{document}
"""
    (ROOT / "paper/repro_report.tex").write_text(report)
    print(f"Saved LaTeX report -> {ROOT / 'paper/repro_report.tex'}")
    print(f"Lean 4 proof file  -> {ROOT / 'lean/LipschitzContractivity.lean'}")


if __name__ == "__main__":
    main()
