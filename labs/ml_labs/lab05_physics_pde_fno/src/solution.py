#!/usr/bin/env python3
"""
Lab 05 Reference Solution — Scientific ML: 2D Fourier Neural Operator (FNO2d) vs.
Local Residual CNN on Gray-Scott Reaction-Diffusion PDEs (The Well VRMSE Metric).
"""
import argparse
import sys
from pathlib import Path

import torch
import torch.nn as nn
import torch.nn.functional as F

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src"))
sys.path.insert(0, str(ROOT / "eval"))

from compute_audit import audit_model_compute
from immutable_eval import evaluate_rollout_vrmse, simulate_gray_scott_batch
from repro_utils import RunLogger, get_device, seed_everything
from stats_eval import paired_permutation_pvalue, save_comparison_plot, summarize_methods_to_latex


class SpectralConv2d(nn.Module):
    def __init__(self, in_ch: int, out_ch: int, modes1: int = 6, modes2: int = 6):
        super().__init__()
        self.modes1, self.modes2 = modes1, modes2
        scale = 1.0 / (in_ch * out_ch)
        self.w1 = nn.Parameter(scale * torch.randn(in_ch, out_ch, modes1, modes2, dtype=torch.cfloat))
        self.w2 = nn.Parameter(scale * torch.randn(in_ch, out_ch, modes1, modes2, dtype=torch.cfloat))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        B, _, H, W = x.shape
        x_ft = torch.fft.rfft2(x)
        out_ft = torch.zeros(B, self.w1.size(1), H, W // 2 + 1, dtype=torch.cfloat, device=x.device)
        out_ft[:, :, : self.modes1, : self.modes2] = torch.einsum("bixy,ioxy->boxy", x_ft[:, :, : self.modes1, : self.modes2], self.w1)
        out_ft[:, :, -self.modes1 :, : self.modes2] = torch.einsum("bixy,ioxy->boxy", x_ft[:, :, -self.modes1 :, : self.modes2], self.w2)
        return torch.fft.irfft2(out_ft, s=(H, W))


class FNO2d(nn.Module):
    def __init__(self, width: int = 16, modes: int = 6):
        super().__init__()
        self.lift = nn.Conv2d(2, width, 1)
        self.spec1, self.w1 = SpectralConv2d(width, width, modes, modes), nn.Conv2d(width, width, 1)
        self.spec2, self.w2 = SpectralConv2d(width, width, modes, modes), nn.Conv2d(width, width, 1)
        self.proj = nn.Sequential(nn.Conv2d(width, width, 1), nn.GELU(), nn.Conv2d(width, 2, 1))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        h = self.lift(x)
        h = F.gelu(self.spec1(h) + self.w1(h))
        h = F.gelu(self.spec2(h) + self.w2(h))
        return x + self.proj(h)


class LocalCNN2d(nn.Module):
    def __init__(self, width: int = 32):
        super().__init__()
        self.net = nn.Sequential(
            nn.Conv2d(2, width, 3, padding=1, padding_mode="circular"), nn.GELU(),
            nn.Conv2d(width, width, 3, padding=1, padding_mode="circular"), nn.GELU(),
            nn.Conv2d(width, width, 3, padding=1, padding_mode="circular"), nn.GELU(),
            nn.Conv2d(width, 2, 3, padding=1, padding_mode="circular"),
        )

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return x + self.net(x)


def train_pde(arch: str, seed: int, tr_traj: torch.Tensor, va_traj: torch.Tensor, args, device: torch.device) -> float:
    seed_everything(seed)
    model = (FNO2d(width=16, modes=6) if arch == "fno2d" else LocalCNN2d(width=32)).to(device)
    audit = audit_model_compute(model, (1, 2, args.grid, args.grid), device=str(device))
    opt = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=1e-4)

    xs = tr_traj[:, :-1].reshape(-1, 2, args.grid, args.grid).to(device)
    ys = tr_traj[:, 1:].reshape(-1, 2, args.grid, args.grid).to(device)

    with RunLogger("lab05_gray_scott_pde", f"{arch}_s{seed}", {"arch": arch, "seed": seed, **audit}, ROOT / "outputs") as logger:
        vrmse = 0.0
        for epoch in range(1, args.epochs + 1):
            model.train()
            perm = torch.randperm(len(xs), device=device)
            for s in range(0, len(xs), args.batch_size):
                idx = perm[s : s + args.batch_size]
                loss = F.mse_loss(model(xs[idx]), ys[idx])
                opt.zero_grad(set_to_none=True)
                loss.backward()
                opt.step()
            if epoch % max(1, args.epochs // 3) == 0 or epoch == args.epochs:
                vrmse = evaluate_rollout_vrmse(model, va_traj, rollout_steps=min(5, va_traj.size(1) - 1), device=device)
                logger.log_metric("val_rollout_vrmse", vrmse, step=epoch)
        print(f"  [{arch:10s} | seed={seed}] params={audit['total_params']:,d} | 5-step VRMSE={vrmse:.4f}")
        return vrmse


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--smoke", action="store_true")
    ap.add_argument("--seeds", type=int, nargs="+", default=None)
    ap.add_argument("--grid", type=int, default=32)
    ap.add_argument("--epochs", type=int, default=35)
    ap.add_argument("--batch-size", type=int, default=32)
    ap.add_argument("--lr", type=float, default=3e-3)
    args = ap.parse_args()

    if args.smoke:
        args.seeds = args.seeds or [0, 1]
        args.grid, args.epochs, tr_n, va_n = 24, 8, 12, 4
    else:
        args.seeds = args.seeds or [0, 1, 2]
        tr_n, va_n = 48, 16

    device = get_device()
    print(f"=== Lab 05: Gray-Scott PDE Neural Operator vs Local CNN (device={device}) ===")
    tr_traj = torch.from_numpy(simulate_gray_scott_batch(tr_n, args.grid, n_frames=7, seed=1))
    va_traj = torch.from_numpy(simulate_gray_scott_batch(va_n, args.grid, n_frames=7, seed=999))

    results = {arch: [train_pde(arch, s, tr_traj, va_traj, args, device) for s in args.seeds] for arch in ("local_cnn", "fno2d")}
    print(f"Paired permutation p-value (FNO2d vs Local CNN): p={paired_permutation_pvalue(results['fno2d'], results['local_cnn']):.4f}")

    tex = summarize_methods_to_latex(results, metric_name="Rollout VRMSE ($\\downarrow$)", label="tab:lab05_pde")
    (ROOT / "paper").mkdir(parents=True, exist_ok=True)
    (ROOT / "paper/results_table.tex").write_text(tex + "\n")
    save_comparison_plot(results, "5-Step Rollout VRMSE (lower is better)", ROOT / "paper/pde_vrmse.pdf", "Lab 05: Gray-Scott PDE Rollout")
    print(f"Saved LaTeX table -> {ROOT / 'paper/results_table.tex'}")


if __name__ == "__main__":
    main()
