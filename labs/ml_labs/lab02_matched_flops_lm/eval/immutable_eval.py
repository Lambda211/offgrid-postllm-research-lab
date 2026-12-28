"""
IMMUTABLE EVALUATION HARNESS — Lab 02: Language Modeling Validation Perplexity &
fp64 Numerical Equivalence Kernel Verification. DO NOT EDIT WHILE TUNING MODELS.
"""
import math
import torch
import torch.nn.functional as F


@torch.no_grad()
def evaluate_lm_perplexity(
    model: torch.nn.Module,
    val_tokens: torch.Tensor,
    block_size: int,
    batch_size: int = 32,
    device: torch.device = torch.device("cpu"),
) -> tuple[float, float]:
    """Returns (val_loss_nats, val_perplexity) over fixed strided windows."""
    model.eval()
    n_seq = (len(val_tokens) - 1) // block_size
    xs = val_tokens[: n_seq * block_size].view(n_seq, block_size)
    ys = val_tokens[1 : n_seq * block_size + 1].view(n_seq, block_size)

    total_nll = 0.0
    total_tok = 0
    for s in range(0, n_seq, batch_size):
        xb = xs[s : s + batch_size].to(device)
        yb = ys[s : s + batch_size].to(device)
        logits = model(xb)
        loss = F.cross_entropy(logits.reshape(-1, logits.size(-1)), yb.reshape(-1), reduction="sum")
        total_nll += float(loss.item())
        total_tok += int(yb.numel())
    mean_loss = total_nll / max(1, total_tok)
    return mean_loss, math.exp(min(mean_loss, 20.0))


def verify_rmsnorm_against_fp64(rmsnorm_module: torch.nn.Module, dim: int, eps: float = 1e-6) -> dict[str, float]:
    """Strict fp64 reference equivalence check (kernel-smith standard)."""
    x_fp64 = torch.randn(4, 32, dim, dtype=torch.float64)
    w_fp64 = rmsnorm_module.weight.detach().cpu().to(torch.float64)
    rms_ref = torch.sqrt(x_fp64.pow(2).mean(dim=-1, keepdim=True) + eps)
    y_ref = (x_fp64 / rms_ref) * w_fp64

    dev = next(rmsnorm_module.parameters()).device
    y_test = rmsnorm_module(x_fp64.to(dev, dtype=torch.float32)).detach().cpu().to(torch.float64)
    max_err = float((y_test - y_ref).abs().max().item())
    mean_err = float((y_test - y_ref).abs().mean().item())
    assert max_err < 1e-5, f"RMSNorm fp64 equivalence FAILED: max_abs_err={max_err:.2e}"
    return {"max_abs_err_fp32": max_err, "mean_abs_err_fp32": mean_err}
