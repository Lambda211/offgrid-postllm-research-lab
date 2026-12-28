#!/usr/bin/env python3
"""
Lab 03 Reference Solution — RLVR Post-Training: GRPO vs. DAPO (Clip-Higher +
Dynamic Sampling) with Deterministic SymPy Reward Verification.
"""
import argparse
import sys
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src"))
sys.path.insert(0, str(ROOT / "eval"))

from immutable_eval import build_gsm_symbolic_problems, verify_symbolic_answer
from repro_utils import RunLogger, get_device, seed_everything
from stats_eval import paired_permutation_pvalue, save_comparison_plot, summarize_methods_to_latex

REASONING_PROGRAMS = [
    lambda a, b, c: f"Step 1: {a}*{b}={a*b}. Step 2: {a*b}-{c}={a*b-c}. Answer: \\boxed{{{a*b-c}}}",
    lambda a, b, c: f"Step 1: {a}+{b}={a+b}. Step 2: {a+b}-{c}={a+b-c}. Answer: \\boxed{{{a+b-c}}}",
    lambda a, b, c: f"Step 1: {a}*{b}={a*b}. Step 2: {a*b}+{c}={a*b+c}. Answer: \\boxed{{{a*b+c}}}",
    lambda a, b, c: f"Step 1: {a}*{c}={a*c}. Step 2: {a*c}-{b}={a*c-b}. Answer: \\boxed{{{a*c-b}}}",
    lambda a, b, c: f"Step 1: {b}*{c}={b*c}. Step 2: {b*c}-{a}={b*c-a}. Answer: \\boxed{{{b*c-a}}}",
    lambda a, b, c: f"Step 1: {a}+{b}+{c}={a+b+c}. Answer: \\boxed{{{a+b+c}}}",
]


class ReasoningPolicy(nn.Module):
    def __init__(self, in_dim: int = 6, hidden: int = 64, n_actions: int = 6):
        super().__init__()
        self.net = nn.Sequential(
            nn.Linear(in_dim, hidden), nn.SiLU(),
            nn.Linear(hidden, hidden), nn.SiLU(),
            nn.Linear(hidden, n_actions),
        )
        with torch.no_grad():
            self.net[-1].bias.copy_(torch.tensor([-1.8, 0.5, 0.5, 0.2, 0.2, 0.4]))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return self.net(x)


def encode_problem(p: dict) -> torch.Tensor:
    a, b, c = p["a"] / 20.0, p["b"] / 10.0, p["c"] / 100.0
    return torch.tensor([a, b, c, a * b, a - c, 1.0], dtype=torch.float32)


def run_rlvr(algo: str, seed: int, train_probs: list[dict], val_probs: list[dict], args, device: torch.device) -> float:
    seed_everything(seed)
    policy = ReasoningPolicy().to(device)
    ref_policy = ReasoningPolicy().to(device)
    ref_policy.load_state_dict(policy.state_dict())
    ref_policy.eval()

    opt = torch.optim.AdamW(policy.parameters(), lr=args.lr)
    eps_low = 0.20
    eps_high = 0.28 if algo == "dapo" else 0.20
    kl_beta = 0.0 if algo == "dapo" else 0.04

    train_x = torch.stack([encode_problem(p) for p in train_probs]).to(device)
    val_x = torch.stack([encode_problem(p) for p in val_probs]).to(device)

    with RunLogger("lab03_rlvr_grpo_dapo", f"{algo}_s{seed}", {"algo": algo, "seed": seed, "group_size": args.group_size}, ROOT / "outputs") as logger:
        v_acc, v_ent = 0.0, 0.0
        for step in range(1, args.steps + 1):
            batch_idx = np.random.choice(len(train_probs), size=args.batch_size, replace=False)
            bx = train_x[batch_idx]

            with torch.no_grad():
                old_logits = policy(bx)
                old_dist = torch.distributions.Categorical(logits=old_logits)
                actions = old_dist.sample((args.group_size,)).T
                old_logp = old_dist.log_prob(actions.T).T

            rewards = torch.zeros_like(old_logp)
            for bi, p_idx in enumerate(batch_idx):
                p = train_probs[int(p_idx)]
                for g in range(args.group_size):
                    cot = REASONING_PROGRAMS[int(actions[bi, g].item())](p["a"], p["b"], p["c"])
                    rewards[bi, g] = verify_symbolic_answer(cot, p["answer"])

            r_mean = rewards.mean(dim=1, keepdim=True)
            r_std = rewards.std(dim=1, keepdim=True)
            adv = (rewards - r_mean) / (r_std + 1e-6)

            if algo == "dapo":
                active_mask = (r_std.squeeze(-1) > 1e-5)
                if not active_mask.any():
                    continue
                bx_u, act_u, old_lp_u, adv_u = bx[active_mask], actions[active_mask], old_logp[active_mask], adv[active_mask]
            else:
                bx_u, act_u, old_lp_u, adv_u = bx, actions, old_logp, adv

            for _ in range(2):
                new_logits = policy(bx_u)
                new_dist = torch.distributions.Categorical(logits=new_logits)
                new_logp = new_dist.log_prob(act_u.T).T
                ratio = torch.exp(new_logp - old_lp_u)
                clipped = torch.clamp(ratio, 1.0 - eps_low, 1.0 + eps_high)
                pg_loss = -torch.min(ratio * adv_u, clipped * adv_u).mean()

                if kl_beta > 0:
                    with torch.no_grad():
                        ref_lp = F.log_softmax(ref_policy(bx_u), dim=-1)
                    cur_lp = F.log_softmax(new_logits, dim=-1)
                    kl = F.kl_div(cur_lp, ref_lp.exp(), reduction="batchmean")
                else:
                    kl = torch.tensor(0.0, device=device)

                loss = pg_loss + kl_beta * kl
                opt.zero_grad(set_to_none=True)
                loss.backward()
                opt.step()

            if step % max(1, args.steps // 4) == 0 or step == args.steps:
                with torch.no_grad():
                    v_logits = policy(val_x)
                    v_ent = float(torch.distributions.Categorical(logits=v_logits).entropy().mean().item())
                    v_acts = v_logits.argmax(dim=-1).cpu().tolist()
                    v_acc = 100.0 * float(np.mean([
                        verify_symbolic_answer(REASONING_PROGRAMS[a](p["a"], p["b"], p["c"]), p["answer"])
                        for a, p in zip(v_acts, val_probs)
                    ]))
                logger.log_metric("val_pass_at_1", v_acc, step=step)
                logger.log_metric("policy_entropy", v_ent, step=step)

        print(f"  [{algo:6s} | seed={seed}] val_pass@1={v_acc:6.2f}% | final_entropy={v_ent:.3f}")
        return v_acc


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--smoke", action="store_true")
    ap.add_argument("--seeds", type=int, nargs="+", default=None)
    ap.add_argument("--steps", type=int, default=60)
    ap.add_argument("--batch-size", type=int, default=32)
    ap.add_argument("--group-size", type=int, default=8)
    ap.add_argument("--lr", type=float, default=4e-3)
    args = ap.parse_args()

    if args.smoke:
        args.seeds = args.seeds or [0, 1]
        args.steps, args.batch_size = 20, 16
    else:
        args.seeds = args.seeds or [0, 1, 2, 3, 4]

    device = get_device()
    train_probs = build_gsm_symbolic_problems(160, seed=10)
    val_probs = build_gsm_symbolic_problems(64, seed=999)
    print(f"=== Lab 03: RLVR GRPO vs DAPO with SymPy Verifier (device={device}) ===")
    results = {algo: [run_rlvr(algo, s, train_probs, val_probs, args, device) for s in args.seeds] for algo in ("grpo", "dapo")}

    p_val = paired_permutation_pvalue(results["dapo"], results["grpo"])
    print(f"Paired permutation p-value (DAPO vs GRPO): p={p_val:.4f}")

    tex = summarize_methods_to_latex(results, metric_name="Pass@1 (\\%)", label="tab:lab03_rlvr")
    (ROOT / "paper").mkdir(parents=True, exist_ok=True)
    (ROOT / "paper/results_table.tex").write_text(tex + "\n")
    save_comparison_plot(results, "GSM-Symbolic Pass@1 (%)", ROOT / "paper/rlvr_comparison.pdf", "Lab 03: GRPO vs DAPO")
    print(f"Saved LaTeX table -> {ROOT / 'paper/results_table.tex'}")


if __name__ == "__main__":
    main()
