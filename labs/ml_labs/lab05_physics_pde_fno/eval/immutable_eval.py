"""
IMMUTABLE EVALUATION HARNESS — Lab 05: Official `The Well` VRMSE Rollout Metric
on 2D Gray-Scott Reaction-Diffusion PDEs. DO NOT EDIT WHILE TUNING MODELS.
"""
import numpy as np
import torch


def simulate_gray_scott_batch(
    n_traj: int = 24,
    grid: int = 32,
    n_frames: int = 7,
    steps_per_frame: int = 8,
    seed: int = 0,
) -> np.ndarray:
    rng = np.random.default_rng(seed)
    Du, Dv, F_rate, k_rate, dt = 0.16, 0.08, 0.035, 0.065, 1.0
    out = np.zeros((n_traj, n_frames, 2, grid, grid), dtype=np.float32)

    for b in range(n_traj):
        u = np.ones((grid, grid), dtype=np.float32)
        v = np.zeros((grid, grid), dtype=np.float32)
        for _ in range(3):
            cx, cy = int(rng.integers(4, grid - 4)), int(rng.integers(4, grid - 4))
            r = int(rng.integers(2, 4))
            u[cx - r : cx + r, cy - r : cy + r] = 0.50
            v[cx - r : cx + r, cy - r : cy + r] = 0.25
        u += rng.normal(0, 0.01, size=u.shape).astype(np.float32)
        v = np.clip(v + rng.normal(0, 0.01, size=v.shape).astype(np.float32), 0.0, 1.0)

        for f in range(n_frames):
            out[b, f, 0] = u
            out[b, f, 1] = v
            for _ in range(steps_per_frame):
                lap_u = np.roll(u, 1, 0) + np.roll(u, -1, 0) + np.roll(u, 1, 1) + np.roll(u, -1, 1) - 4.0 * u
                lap_v = np.roll(v, 1, 0) + np.roll(v, -1, 0) + np.roll(v, 1, 1) + np.roll(v, -1, 1) - 4.0 * v
                uvv = u * v * v
                u = np.clip(u + dt * (Du * lap_u - uvv + F_rate * (1.0 - u)), 0.0, 1.5)
                v = np.clip(v + dt * (Dv * lap_v + uvv - (F_rate + k_rate) * v), 0.0, 1.5)
    return out


@torch.no_grad()
def evaluate_rollout_vrmse(
    model: torch.nn.Module,
    val_traj: torch.Tensor,
    rollout_steps: int = 5,
    device: torch.device = torch.device("cpu"),
) -> float:
    """Variance-Normalized RMSE (The Well official metric) averaged over autoregressive rollout."""
    model.eval()
    cur = val_traj[:, 0].to(device)
    vrmses = []
    for t in range(1, rollout_steps + 1):
        pred = model(cur)
        gt = val_traj[:, t].to(device)
        mse = ((pred - gt) ** 2).mean(dim=(-2, -1))
        var = gt.var(dim=(-2, -1)) + 1e-6
        vrmses.append(float(torch.sqrt(mse / var).mean().item()))
        cur = pred
    return float(np.mean(vrmses))
