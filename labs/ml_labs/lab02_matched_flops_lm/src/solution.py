#!/usr/bin/env python3
"""
Lab 02 Reference Solution — Matched-FLOPs Pretraining (GPT-2 Baseline vs. Modern
RoPE + CustomRMSNorm + SwiGLU + GQA) + fp64 Kernel Equivalence Test + ROCm Profiler Trace.

Automatically loads real TinyStories Parquet shards from /srv/lab/scratch-ssd or
/mnt/lab-hdd/lab-data/datasets/01_proto/TinyStories when present, falling back to a
deterministic structured grammar corpus for instant smoke testing.
"""
import argparse
import os
import sys
import time
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src"))
sys.path.insert(0, str(ROOT / "eval"))

from compute_audit import audit_model_compute, profile_rocm_step
from immutable_eval import evaluate_lm_perplexity, verify_rmsnorm_against_fp64
from repro_utils import RunLogger, get_device, seed_everything
from stats_eval import save_comparison_plot, summarize_methods_to_latex


def load_byte_corpus(max_bytes: int = 2_000_000) -> tuple[torch.Tensor, torch.Tensor, str]:
    candidates = [
        Path(os.environ.get("SSD_ROOT", "/srv/lab")) / "scratch-ssd/01_proto/TinyStories",
        Path(os.environ.get("DATASETS_DIR", "/mnt/lab-hdd/lab-data/datasets")) / "01_proto/TinyStories",
    ]
    raw_chunks = []
    source = "synthetic_markov_grammar"
    for cdir in candidates:
        if not cdir.exists():
            continue
        pqs = sorted(cdir.rglob("*.parquet"))
        if pqs:
            try:
                import pyarrow.parquet as pq

                tbl = pq.read_table(pqs[0], columns=["text"])
                for s in tbl["text"].to_pylist():
                    if s:
                        raw_chunks.append(s.encode("utf-8", errors="ignore"))
                    if sum(len(b) for b in raw_chunks) >= max_bytes:
                        break
                source = f"TinyStories:{pqs[0].name}"
                break
            except Exception:
                pass

    if raw_chunks:
        data = np.frombuffer(b"\n".join(raw_chunks)[:max_bytes], dtype=np.uint8).astype(np.int64)
    else:
        rng = np.random.default_rng(42)
        templates = [
            "Once upon a time, the {adj} {noun} walked to the {place} and found a {obj}.\n",
            "Every morning, the {noun} studied {topic} until the {adj} sun rose over {place}.\n",
            "When the {adj} wind blew, the {noun} built a {obj} to measure {topic}.\n",
        ]
        adjs = ["curious", "bright", "quiet", "clever", "swift", "ancient"]
        nouns = ["fox", "scholar", "robot", "geometer", "owl", "sailor"]
        places = ["valley", "library", "observatory", "harbor", "canyon", "lab"]
        objs = ["prism", "compass", "lantern", "notebook", "crystal", "astrolabe"]
        topics = ["topology", "waves", "symmetry", "orbits", "graphs", "primes"]
        parts = []
        tot = 0
        while tot < max_bytes:
            t = templates[int(rng.integers(0, len(templates)))].format(
                adj=adjs[int(rng.integers(0, len(adjs)))],
                noun=nouns[int(rng.integers(0, len(nouns)))],
                place=places[int(rng.integers(0, len(places)))],
                obj=objs[int(rng.integers(0, len(objs)))],
                topic=topics[int(rng.integers(0, len(topics)))],
            )
            b = t.encode("ascii")
            parts.append(b)
            tot += len(b)
        data = np.frombuffer(b"".join(parts)[:max_bytes], dtype=np.uint8).astype(np.int64)

    split = int(0.9 * len(data))
    return torch.from_numpy(data[:split].copy()), torch.from_numpy(data[split:].copy()), source


class CustomRMSNorm(nn.Module):
    def __init__(self, dim: int, eps: float = 1e-6):
        super().__init__()
        self.eps = eps
        self.weight = nn.Parameter(torch.ones(dim))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        orig_dtype = x.dtype
        x_f32 = x.float()
        inv_rms = torch.rsqrt(x_f32.pow(2).mean(dim=-1, keepdim=True) + self.eps)
        return (x_f32 * inv_rms).to(orig_dtype) * self.weight


def apply_rope(x: torch.Tensor) -> torch.Tensor:
    _, _, T, Dh = x.shape
    half = Dh // 2
    freqs = torch.exp(-torch.arange(0, half, device=x.device, dtype=torch.float32) * (np.log(10000.0) / half))
    pos = torch.arange(T, device=x.device, dtype=torch.float32)
    ang = torch.outer(pos, freqs)[None, None, :, :]
    cos, sin = ang.cos().to(x.dtype), ang.sin().to(x.dtype)
    x1, x2 = x[..., :half], x[..., half:]
    return torch.cat([x1 * cos - x2 * sin, x1 * sin + x2 * cos], dim=-1)


class GPT2Block(nn.Module):
    def __init__(self, d_model: int, n_heads: int):
        super().__init__()
        self.ln1 = nn.LayerNorm(d_model)
        self.attn = nn.MultiheadAttention(d_model, n_heads, batch_first=True)
        self.ln2 = nn.LayerNorm(d_model)
        self.mlp = nn.Sequential(nn.Linear(d_model, 4 * d_model), nn.GELU(), nn.Linear(4 * d_model, d_model))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        T = x.size(1)
        mask = torch.triu(torch.ones(T, T, device=x.device, dtype=torch.bool), diagonal=1)
        h = self.ln1(x)
        a, _ = self.attn(h, h, h, attn_mask=mask, need_weights=False)
        x = x + a
        return x + self.mlp(self.ln2(x))


class ModernRoPEGQABlock(nn.Module):
    """LLaMA-style block: CustomRMSNorm + RoPE + Grouped-Query Attention + SwiGLU (FLOPs-matched)."""
    def __init__(self, d_model: int, n_heads: int = 4, n_kv_heads: int = 2):
        super().__init__()
        self.n_heads = n_heads
        self.n_kv_heads = n_kv_heads
        self.dh = d_model // n_heads
        self.norm1 = CustomRMSNorm(d_model)
        self.wq = nn.Linear(d_model, d_model, bias=False)
        self.wk = nn.Linear(d_model, n_kv_heads * self.dh, bias=False)
        self.wv = nn.Linear(d_model, n_kv_heads * self.dh, bias=False)
        self.wo = nn.Linear(d_model, d_model, bias=False)
        self.norm2 = CustomRMSNorm(d_model)
        d_ff = int((8 * d_model) / 3)
        self.w12 = nn.Linear(d_model, 2 * d_ff, bias=False)
        self.w3 = nn.Linear(d_ff, d_model, bias=False)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        B, T, D = x.shape
        h = self.norm1(x)
        q = apply_rope(self.wq(h).view(B, T, self.n_heads, self.dh).transpose(1, 2))
        k = apply_rope(self.wk(h).view(B, T, self.n_kv_heads, self.dh).transpose(1, 2))
        v = self.wv(h).view(B, T, self.n_kv_heads, self.dh).transpose(1, 2)
        rep = self.n_heads // self.n_kv_heads
        k = k.repeat_interleave(rep, dim=1)
        v = v.repeat_interleave(rep, dim=1)
        a = F.scaled_dot_product_attention(q, k, v, is_causal=True)
        x = x + self.wo(a.transpose(1, 2).contiguous().view(B, T, D))
        u, g = self.w12(self.norm2(x)).chunk(2, dim=-1)
        return x + self.w3(F.silu(g) * u)


class MiniLM(nn.Module):
    def __init__(self, variant: str, vocab_size: int = 256, block_size: int = 128, d_model: int = 128, n_layers: int = 4):
        super().__init__()
        self.variant = variant
        self.tok = nn.Embedding(vocab_size, d_model)
        self.pos = nn.Embedding(block_size, d_model) if variant == "gpt2_baseline" else None
        if variant == "gpt2_baseline":
            self.blocks = nn.ModuleList([GPT2Block(d_model, 4) for _ in range(n_layers)])
            self.norm_f = nn.LayerNorm(d_model)
        else:
            self.blocks = nn.ModuleList([ModernRoPEGQABlock(d_model, 4, 2) for _ in range(n_layers)])
            self.norm_f = CustomRMSNorm(d_model)
        self.head = nn.Linear(d_model, vocab_size, bias=False)

    def forward(self, idx: torch.Tensor) -> torch.Tensor:
        x = self.tok(idx)
        if self.pos is not None:
            x = x + self.pos(torch.arange(idx.size(1), device=idx.device).unsqueeze(0))
        for b in self.blocks:
            x = b(x)
        return self.head(self.norm_f(x))


def train_variant(variant: str, seed: int, train_tok: torch.Tensor, val_tok: torch.Tensor, args, device: torch.device) -> float:
    seed_everything(seed)
    model = MiniLM(variant, 256, args.block_size, args.d_model, args.n_layers).to(device)
    audit = audit_model_compute(model, (1, args.block_size), input_dtype=torch.long, device=str(device))
    opt = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=0.01)

    with RunLogger("lab02_matched_flops_lm", f"{variant}_s{seed}", {"variant": variant, "seed": seed, **audit}, ROOT / "outputs") as logger:
        t0 = time.time()
        for step in range(1, args.steps + 1):
            ix = torch.randint(0, len(train_tok) - args.block_size - 1, (args.batch_size,))
            xb = torch.stack([train_tok[i : i + args.block_size] for i in ix]).to(device)
            yb = torch.stack([train_tok[i + 1 : i + 1 + args.block_size] for i in ix]).to(device)
            logits = model(xb)
            loss = F.cross_entropy(logits.view(-1, 256), yb.view(-1))
            opt.zero_grad(set_to_none=True)
            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
            opt.step()
            if step % max(1, args.steps // 5) == 0 or step == args.steps:
                logger.log_metric("train_loss", float(loss.item()), step=step)

        val_loss, val_ppl = evaluate_lm_perplexity(model, val_tok, args.block_size, device=device)
        logger.log_metric("val_loss", val_loss, step=args.steps)
        logger.log_metric("val_ppl", val_ppl, step=args.steps)
        dt = time.time() - t0
        print(f"  [{variant:18s} | seed={seed}] params={audit['total_params']:,d} | FLOPs={audit['forward_flops']} | val_PPL={val_ppl:.3f} ({dt:.1f}s)")

        if seed == args.seeds[0] and variant == "modern_rope_gqa":
            sample_x = torch.randint(0, 256, (4, args.block_size), device=device)
            profile_rocm_step(lambda: model(sample_x).sum().backward(), ROOT / "outputs/rocm_trace.json")
        return val_ppl


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--smoke", action="store_true")
    ap.add_argument("--seeds", type=int, nargs="+", default=None)
    ap.add_argument("--block-size", type=int, default=128)
    ap.add_argument("--d-model", type=int, default=128)
    ap.add_argument("--n-layers", type=int, default=4)
    ap.add_argument("--steps", type=int, default=300)
    ap.add_argument("--batch-size", type=int, default=32)
    ap.add_argument("--lr", type=float, default=2e-3)
    args = ap.parse_args()

    if args.smoke:
        args.seeds = args.seeds or [0, 1]
        args.block_size, args.d_model, args.n_layers, args.steps, args.batch_size = 48, 48, 2, 20, 16
    else:
        args.seeds = args.seeds or [0, 1, 2]

    device = get_device()
    rms = CustomRMSNorm(args.d_model).to(device)
    err = verify_rmsnorm_against_fp64(rms, args.d_model)
    print(f"=== Lab 02: Matched-FLOPs LM & Kernel Audit (device={device}) ===")
    print(f"  [PASS] CustomRMSNorm fp64 equivalence: max_abs_err={err['max_abs_err_fp32']:.2e}")

    train_tok, val_tok, src = load_byte_corpus(max_bytes=120_000 if args.smoke else 4_000_000)
    print(f"  Corpus source: {src} (train={len(train_tok):,d} bytes, val={len(val_tok):,d} bytes)")

    results = {}
    for variant in ("gpt2_baseline", "modern_rope_gqa"):
        results[variant] = [train_variant(variant, s, train_tok, val_tok, args, device) for s in args.seeds]

    tex = summarize_methods_to_latex(results, metric_name="Val PPL ($\\downarrow$)", label="tab:lab02_lm")
    (ROOT / "paper").mkdir(parents=True, exist_ok=True)
    (ROOT / "paper/results_table.tex").write_text(tex + "\n")
    save_comparison_plot(results, "Validation Perplexity (lower is better)", ROOT / "paper/lm_ppl.pdf", "Lab 02: Matched-FLOPs LM")
    print(f"Saved LaTeX table -> {ROOT / 'paper/results_table.tex'}")


if __name__ == "__main__":
    main()
