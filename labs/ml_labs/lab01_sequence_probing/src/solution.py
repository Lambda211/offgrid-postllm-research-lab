#!/usr/bin/env python3
"""
Lab 01 Reference Solution — Multi-Query Associative Recall (Zoology / MAD).
Compares parameter-matched Causal Attention vs. Gated Depthwise Conv vs. Diagonal SSM
across multiple seeds, logs to local MLflow, and outputs ICLR booktabs table + PDF plot.

Usage:
  python src/solution.py --smoke      # ~3s fast verification run
  python src/solution.py              # Full 3-seed ICLR/NeurIPS run on R9700 GPU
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
from immutable_eval import evaluate_mqar_accuracy, generate_mqar_split
from repro_utils import RunLogger, get_device, seed_everything
from stats_eval import paired_permutation_pvalue, save_comparison_plot, summarize_methods_to_latex


class CausalSelfAttentionBlock(nn.Module):
    def __init__(self, d_model: int, n_heads: int = 4):
        super().__init__()
        self.norm1 = nn.LayerNorm(d_model)
        self.attn = nn.MultiheadAttention(d_model, n_heads, batch_first=True)
        self.norm2 = nn.LayerNorm(d_model)
        self.mlp = nn.Sequential(nn.Linear(d_model, 2 * d_model), nn.GELU(), nn.Linear(2 * d_model, d_model))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        T = x.size(1)
        mask = torch.triu(torch.ones(T, T, device=x.device, dtype=torch.bool), diagonal=1)
        h = self.norm1(x)
        attn_out, _ = self.attn(h, h, h, attn_mask=mask, need_weights=False)
        x = x + attn_out
        return x + self.mlp(self.norm2(x))


class GatedLongConvBlock(nn.Module):
    """Hyena/Conv-style causal depthwise convolution + multiplicative gating."""
    def __init__(self, d_model: int, kernel_size: int = 15):
        super().__init__()
        self.norm1 = nn.LayerNorm(d_model)
        self.in_proj = nn.Linear(d_model, 2 * d_model)
        self.conv = nn.Conv1d(d_model, d_model, kernel_size=kernel_size, groups=d_model)
        self.out_proj = nn.Linear(d_model, d_model)
        self.kernel_size = kernel_size
        self.norm2 = nn.LayerNorm(d_model)
        self.mlp = nn.Sequential(nn.Linear(d_model, 2 * d_model), nn.GELU(), nn.Linear(2 * d_model, d_model))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        u, gate = self.in_proj(self.norm1(x)).chunk(2, dim=-1)
        u_pad = F.pad(u.transpose(1, 2), (self.kernel_size - 1, 0))
        conv_out = self.conv(u_pad).transpose(1, 2)
        x = x + self.out_proj(conv_out * torch.sigmoid(gate))
        return x + self.mlp(self.norm2(x))


class DiagonalSSMBlock(nn.Module):
    """Pure PyTorch selective diagonal state-space recurrence: h_t = a_t * h_{t-1} + (1-a_t) * x_t."""
    def __init__(self, d_model: int):
        super().__init__()
        self.norm1 = nn.LayerNorm(d_model)
        self.in_proj = nn.Linear(d_model, 2 * d_model)
        self.a_proj = nn.Linear(d_model, d_model)
        self.out_proj = nn.Linear(d_model, d_model)
        self.norm2 = nn.LayerNorm(d_model)
        self.mlp = nn.Sequential(nn.Linear(d_model, 2 * d_model), nn.GELU(), nn.Linear(2 * d_model, d_model))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        B, T, D = x.shape
        u, gate = self.in_proj(self.norm1(x)).chunk(2, dim=-1)
        decay = torch.sigmoid(self.a_proj(u)) * 0.99
        h = torch.zeros(B, D, device=x.device, dtype=x.dtype)
        ys = []
        for t in range(T):
            h = decay[:, t, :] * h + (1.0 - decay[:, t, :]) * u[:, t, :]
            ys.append(h)
        y = torch.stack(ys, dim=1)
        x = x + self.out_proj(y * F.silu(gate))
        return x + self.mlp(self.norm2(x))


class SequenceModel(nn.Module):
    def __init__(self, arch: str, vocab_size: int, seq_len: int, d_model: int = 64, n_layers: int = 2):
        super().__init__()
        self.tok_emb = nn.Embedding(vocab_size, d_model)
        self.pos_emb = nn.Embedding(seq_len, d_model)
        blocks = []
        for _ in range(n_layers):
            if arch == "attention":
                blocks.append(CausalSelfAttentionBlock(d_model))
            elif arch == "gated_conv":
                blocks.append(GatedLongConvBlock(d_model))
            elif arch == "diag_ssm":
                blocks.append(DiagonalSSMBlock(d_model))
            else:
                raise ValueError(f"Unknown arch: {arch}")
        self.blocks = nn.ModuleList(blocks)
        self.ln_f = nn.LayerNorm(d_model)
        self.head = nn.Linear(d_model, vocab_size, bias=False)

    def forward(self, idx: torch.Tensor) -> torch.Tensor:
        _, T = idx.shape
        pos = torch.arange(T, device=idx.device).unsqueeze(0)
        x = self.tok_emb(idx) + self.pos_emb(pos)
        for blk in self.blocks:
            x = blk(x)
        return self.head(self.ln_f(x))


def train_one(arch: str, seed: int, args, device: torch.device) -> float:
    seed_everything(seed)
    train_x, train_y = generate_mqar_split(args.train_n, args.vocab_size, args.seq_len, args.num_kv, seed=seed * 100)
    val_x, val_y = generate_mqar_split(args.val_n, args.vocab_size, args.seq_len, args.num_kv, seed=99999)

    model = SequenceModel(arch, args.vocab_size, args.seq_len, d_model=args.d_model, n_layers=2).to(device)
    audit = audit_model_compute(model, (1, args.seq_len), input_dtype=torch.long, device=str(device))
    opt = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=1e-2)

    params = {
        "arch": arch, "seed": seed, "seq_len": args.seq_len, "num_kv": args.num_kv,
        "d_model": args.d_model, "epochs": args.epochs, **audit,
    }
    with RunLogger("lab01_mqar_probing", f"{arch}_s{seed}", params, ROOT / "outputs") as logger:
        val_acc = 0.0
        for epoch in range(1, args.epochs + 1):
            model.train()
            perm = torch.randperm(len(train_x))
            total_loss = 0.0
            steps = 0
            for start in range(0, len(train_x), args.batch_size):
                idx = perm[start : start + args.batch_size]
                xb, yb = train_x[idx].to(device), train_y[idx].to(device)
                logits = model(xb)
                loss = F.cross_entropy(logits.view(-1, args.vocab_size), yb.view(-1), ignore_index=-100)
                opt.zero_grad(set_to_none=True)
                loss.backward()
                torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
                opt.step()
                total_loss += float(loss.item())
                steps += 1
            val_acc = evaluate_mqar_accuracy(model, val_x, val_y, device=device)
            logger.log_metric("train_loss", total_loss / max(1, steps), step=epoch)
            logger.log_metric("val_mqar_acc", val_acc, step=epoch)
        print(f"  [{arch:10s} | seed={seed}] params={audit['total_params']:,d} | val_MQAR_acc={val_acc:6.2f}%")
        return val_acc


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--smoke", action="store_true", help="Fast CPU/GPU sanity test (~3s)")
    ap.add_argument("--seeds", type=int, nargs="+", default=None)
    ap.add_argument("--seq-len", type=int, default=128)
    ap.add_argument("--num-kv", type=int, default=16)
    ap.add_argument("--vocab-size", type=int, default=128)
    ap.add_argument("--d-model", type=int, default=64)
    ap.add_argument("--epochs", type=int, default=20)
    ap.add_argument("--train-n", type=int, default=4096)
    ap.add_argument("--val-n", type=int, default=512)
    ap.add_argument("--batch-size", type=int, default=128)
    ap.add_argument("--lr", type=float, default=3e-3)
    args = ap.parse_args()

    if args.smoke:
        args.seeds = args.seeds or [0, 1]
        args.seq_len, args.num_kv, args.vocab_size, args.d_model = 48, 6, 48, 32
        args.train_n, args.val_n, args.epochs, args.batch_size = 256, 64, 4, 64
    else:
        args.seeds = args.seeds or [0, 1, 2]

    device = get_device()
    print(f"=== Lab 01: MQAR Sequence Probing (device={device}, seq_len={args.seq_len}, kv={args.num_kv}) ===")
    results = {}
    for arch in ("attention", "gated_conv", "diag_ssm"):
        results[arch] = [train_one(arch, s, args, device) for s in args.seeds]

    p_conv = paired_permutation_pvalue(results["attention"], results["gated_conv"])
    p_ssm = paired_permutation_pvalue(results["attention"], results["diag_ssm"])
    print(f"Paired permutation p-values: attn vs conv p={p_conv:.4f} | attn vs ssm p={p_ssm:.4f}")

    tex = summarize_methods_to_latex(results, metric_name="MQAR Acc (\\%)", label="tab:lab01_mqar")
    (ROOT / "paper").mkdir(parents=True, exist_ok=True)
    (ROOT / "paper/results_table.tex").write_text(tex + "\n")
    save_comparison_plot(results, "MQAR Validation Accuracy (%)", ROOT / "paper/mqar_comparison.pdf", "Lab 01: MQAR Recall")
    print(f"Saved LaTeX table -> {ROOT / 'paper/results_table.tex'}")
    print(f"Saved figure      -> {ROOT / 'paper/mqar_comparison.pdf'}")


if __name__ == "__main__":
    main()
