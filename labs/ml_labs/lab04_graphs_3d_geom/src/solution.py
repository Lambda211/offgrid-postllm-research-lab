#!/usr/bin/env python3
"""
Lab 04 Reference Solution — Breaking the 1-WL Expressivity Ceiling (CSL Graphs) +
3D Discrete Differential Geometry (Gauss-Bonnet Verification on Meshes).
"""
import argparse
import math
import sys
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src"))
sys.path.insert(0, str(ROOT / "eval"))

from immutable_eval import generate_csl_dataset, verify_discrete_gauss_bonnet
from repro_utils import RunLogger, get_device, seed_everything
from stats_eval import paired_permutation_pvalue, save_comparison_plot, summarize_methods_to_latex


def compute_rwse(adj: np.ndarray, k_steps: int = 16) -> np.ndarray:
    """Random-Walk Structural Encoding: diag((D^-1 A)^k) for k=1..k_steps."""
    deg = np.clip(adj.sum(axis=1, keepdims=True), 1.0, None)
    P = adj / deg
    Pk = P.copy()
    feats = []
    for _ in range(k_steps):
        feats.append(np.diag(Pk))
        Pk = Pk @ P
    return np.stack(feats, axis=-1).astype(np.float32)


class GraphClassifierGNN(nn.Module):
    def __init__(self, in_dim: int, hidden: int = 64, n_classes: int = 10):
        super().__init__()
        self.lin0 = nn.Linear(in_dim, hidden)
        self.mlp1 = nn.Sequential(nn.Linear(hidden, hidden), nn.ReLU(), nn.Linear(hidden, hidden))
        self.mlp2 = nn.Sequential(nn.Linear(hidden, hidden), nn.ReLU(), nn.Linear(hidden, hidden))
        self.eps1 = nn.Parameter(torch.zeros(1))
        self.eps2 = nn.Parameter(torch.zeros(1))
        self.head = nn.Linear(hidden, n_classes)

    def forward(self, x: torch.Tensor, adj: torch.Tensor) -> torch.Tensor:
        h = F.relu(self.lin0(x))
        h = self.mlp1((1.0 + self.eps1) * h + torch.bmm(adj, h))
        h = self.mlp2((1.0 + self.eps2) * h + torch.bmm(adj, h))
        return self.head(h.mean(dim=1))


def build_torus_mesh(nu: int = 20, nv: int = 12, R: float = 2.0, r: float = 0.7) -> tuple[np.ndarray, np.ndarray]:
    verts = []
    for i in range(nu):
        u = 2.0 * math.pi * i / nu
        for j in range(nv):
            v = 2.0 * math.pi * j / nv
            verts.append([(R + r * math.cos(v)) * math.cos(u), (R + r * math.cos(v)) * math.sin(u), r * math.sin(v)])
    faces = []
    for i in range(nu):
        inext = (i + 1) % nu
        for j in range(nv):
            jnext = (j + 1) % nv
            a, b = i * nv + j, inext * nv + j
            c, d = inext * nv + jnext, i * nv + jnext
            faces.append([a, b, c])
            faces.append([a, c, d])
    return np.asarray(verts, dtype=np.float64), np.asarray(faces, dtype=np.int64)


def build_octahedron_mesh() -> tuple[np.ndarray, np.ndarray]:
    verts = np.array([[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]], dtype=np.float64)
    faces = np.array([[0, 2, 4], [2, 1, 4], [1, 3, 4], [3, 0, 4], [2, 0, 5], [1, 2, 5], [3, 1, 5], [0, 3, 5]], dtype=np.int64)
    return verts, faces


def run_graph_track(method: str, seed: int, dataset: list[dict], args, device: torch.device) -> float:
    seed_everything(seed)
    n_train = int(0.8 * len(dataset))
    train_ds, val_ds = dataset[:n_train], dataset[n_train:]

    def pack(items):
        adjs = torch.from_numpy(np.stack([d["adj"] for d in items])).to(device)
        ys = torch.tensor([d["label"] for d in items], dtype=torch.long, device=device)
        if method == "1wl_gin":
            xs = torch.ones(len(items), adjs.size(1), 1, device=device)
        else:
            xs = torch.from_numpy(np.stack([compute_rwse(d["adj"], k_steps=16) for d in items])).to(device)
        return xs, adjs, ys

    tr_x, tr_a, tr_y = pack(train_ds)
    va_x, va_a, va_y = pack(val_ds)

    model = GraphClassifierGNN(in_dim=tr_x.size(-1), hidden=64, n_classes=10).to(device)
    opt = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=1e-3)

    with RunLogger("lab04_csl_expressivity", f"{method}_s{seed}", {"method": method, "seed": seed}, ROOT / "outputs") as logger:
        acc = 0.0
        for epoch in range(1, args.epochs + 1):
            model.train()
            loss = F.cross_entropy(model(tr_x, tr_a), tr_y)
            opt.zero_grad(set_to_none=True)
            loss.backward()
            opt.step()
            if epoch % max(1, args.epochs // 4) == 0 or epoch == args.epochs:
                model.eval()
                with torch.no_grad():
                    acc = 100.0 * float((model(va_x, va_a).argmax(dim=-1) == va_y).float().mean().item())
                logger.log_metric("val_csl_acc", acc, step=epoch)
        print(f"  [{method:12s} | seed={seed}] CSL 10-class val_acc={acc:6.2f}%")
        return acc


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--smoke", action="store_true")
    ap.add_argument("--seeds", type=int, nargs="+", default=None)
    ap.add_argument("--epochs", type=int, default=160)
    ap.add_argument("--lr", type=float, default=5e-3)
    args = ap.parse_args()

    if args.smoke:
        args.seeds = args.seeds or [0, 1]
        args.epochs = 110
    else:
        args.seeds = args.seeds or [0, 1, 2, 3, 4]

    device = get_device()
    print(f"=== Lab 04A: Breaking 1-WL Expressivity Ceiling on CSL Graphs (device={device}) ===")
    dataset = generate_csl_dataset(graphs_per_class=10, seed=42)
    results = {m: [run_graph_track(m, s, dataset, args, device) for s in args.seeds] for m in ("1wl_gin", "rwse_gnn")}
    print(f"Paired permutation p-value (RWSE-GNN vs 1-WL GIN): p={paired_permutation_pvalue(results['rwse_gnn'], results['1wl_gin']):.4f}")

    print("=== Lab 04B: 3D Discrete Differential Geometry (Gauss-Bonnet Audit) ===")
    for name, (v, f) in [("Octahedron (S^2)", build_octahedron_mesh()), ("Torus (T^2)", build_torus_mesh())]:
        inv = verify_discrete_gauss_bonnet(v, f)
        print(f"  [PASS] {name:18s}: V={inv['V']}, E={inv['E']}, F={inv['F']} | chi={inv['chi']} | genus={inv['genus']} | Gauss-Bonnet err={inv['gb_error']:.2e}")
        assert inv["gb_error"] < 1e-10

    tex = summarize_methods_to_latex(results, metric_name="CSL Acc (\\%)", label="tab:lab04_csl")
    (ROOT / "paper").mkdir(parents=True, exist_ok=True)
    (ROOT / "paper/results_table.tex").write_text(tex + "\n")
    save_comparison_plot(results, "CSL 10-Class Accuracy (%)", ROOT / "paper/csl_expressivity.pdf", "Lab 04: 1-WL vs RWSE-GNN")
    print(f"Saved LaTeX table -> {ROOT / 'paper/results_table.tex'}")


if __name__ == "__main__":
    main()
