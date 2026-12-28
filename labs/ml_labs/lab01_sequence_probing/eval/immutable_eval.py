"""
IMMUTABLE EVALUATION HARNESS — Lab 01: Multi-Query Associative Recall (MQAR)
(Zoology, Arora et al. ICLR 2024). DO NOT EDIT WHILE TUNING MODELS.
"""
import numpy as np
import torch


def generate_mqar_split(
    num_examples: int,
    vocab_size: int = 256,
    seq_len: int = 128,
    num_kv_pairs: int = 16,
    seed: int = 1000,
) -> tuple[torch.Tensor, torch.Tensor]:
    """
    Constructs exact MQAR sequences:
      [k_1, v_1, ..., k_m, v_m, <zeros>, q_1, ..., q_m]
    Targets are -100 everywhere except at query positions where target is the true value v_j.
    """
    assert 2 * num_kv_pairs + num_kv_pairs <= seq_len, "seq_len too short for num_kv_pairs"
    rng = np.random.default_rng(seed)
    keys_pool = np.arange(1, vocab_size // 2)
    vals_pool = np.arange(vocab_size // 2, vocab_size)

    inputs = np.zeros((num_examples, seq_len), dtype=np.int64)
    targets = np.full((num_examples, seq_len), -100, dtype=np.int64)

    context_len = 2 * num_kv_pairs
    for i in range(num_examples):
        k = rng.choice(keys_pool, size=num_kv_pairs, replace=False)
        v = rng.choice(vals_pool, size=num_kv_pairs, replace=True)
        inputs[i, 0:context_len:2] = k
        inputs[i, 1:context_len:2] = v

        avail = seq_len - context_len - 1
        q_offsets = rng.choice(avail, size=num_kv_pairs, replace=False)
        order = rng.permutation(num_kv_pairs)
        for q_idx, off in zip(order, q_offsets):
            pos = context_len + int(off)
            inputs[i, pos] = k[q_idx]
            targets[i, pos] = v[q_idx]

    return torch.from_numpy(inputs), torch.from_numpy(targets)


@torch.no_grad()
def evaluate_mqar_accuracy(
    model: torch.nn.Module,
    val_x: torch.Tensor,
    val_y: torch.Tensor,
    batch_size: int = 128,
    device: torch.device = torch.device("cpu"),
) -> float:
    model.eval()
    correct = 0
    total = 0
    for start in range(0, len(val_x), batch_size):
        xb = val_x[start : start + batch_size].to(device)
        yb = val_y[start : start + batch_size].to(device)
        logits = model(xb)
        mask = yb != -100
        preds = logits.argmax(dim=-1)
        correct += int((preds[mask] == yb[mask]).sum().item())
        total += int(mask.sum().item())
    return 100.0 * correct / max(1, total)
