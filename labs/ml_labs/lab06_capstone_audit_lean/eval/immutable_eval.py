"""
IMMUTABLE EVALUATION HARNESS — Lab 06 Capstone:
Empirical Local Lipschitz Constant & OOD Perturbation Robustness Audit.
DO NOT EDIT WHILE TUNING MODELS.
"""
import torch


@torch.no_grad()
def evaluate_ood_and_lipschitz(
    model: torch.nn.Module,
    val_x: torch.Tensor,
    val_y: torch.Tensor,
    noise_std: float = 0.35,
    device: torch.device = torch.device("cpu"),
) -> dict[str, float]:
    model.eval()
    x = val_x.to(device)
    y = val_y.to(device)
    clean_logits = model(x)
    clean_acc = 100.0 * float((clean_logits.argmax(dim=-1) == y).float().mean().item())

    gen = torch.Generator(device=device).manual_seed(12345)
    delta = torch.randn(x.shape, generator=gen, device=device) * noise_std
    pert_logits = model(x + delta)
    ood_acc = 100.0 * float((pert_logits.argmax(dim=-1) == y).float().mean().item())

    num = (pert_logits - clean_logits).norm(dim=-1)
    den = delta.norm(dim=-1).clamp_min(1e-8)
    emp_lip = float((num / den).quantile(0.95).item())
    return {"clean_acc": clean_acc, "ood_acc": ood_acc, "emp_lip_p95": emp_lip}
