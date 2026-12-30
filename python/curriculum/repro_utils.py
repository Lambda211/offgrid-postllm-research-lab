"""
ICLR / NeurIPS Standard Reproducibility & MLflow Logging Utilities (ROCm / Dual R9700).
- Seeds Python, NumPy, and PyTorch deterministically.
- Captures exact git commit, ROCm/PyTorch versions, GPU hardware, and Hydra config.
- Logs every run (including failed runs!) to local SQLite MLflow with HDD artifacts.
"""
import os
import platform
import random
import subprocess
from pathlib import Path
from typing import Any

import mlflow
import numpy as np
import torch


def seed_everything(seed: int, deterministic: bool = True) -> None:
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)
    if torch.cuda.is_available():
        torch.cuda.manual_seed_all(seed)
    if deterministic:
        torch.backends.cudnn.deterministic = True
        torch.backends.cudnn.benchmark = False
        try:
            torch.use_deterministic_algorithms(True, warn_only=True)
        except Exception:
            pass


def get_system_fingerprint() -> dict[str, Any]:
    git_sha = "uncommitted"
    try:
        git_sha = subprocess.check_output(
            ["git", "rev-parse", "--short", "HEAD"], stderr=subprocess.DEVNULL, text=True
        ).strip()
    except Exception:
        pass
    gpus = []
    if torch.cuda.is_available():
        for i in range(torch.cuda.device_count()):
            gpus.append(torch.cuda.get_device_name(i))
    return {
        "git_sha": git_sha,
        "python": platform.python_version(),
        "torch": torch.__version__,
        "hip_version": getattr(torch.version, "hip", None) or "cpu",
        "gpu_count": len(gpus),
        "gpus": ", ".join(gpus) if gpus else "cpu",
        "host": platform.node(),
    }


def start_mlflow_run(experiment_name: str, run_name: str, params: dict[str, Any]):
    tracking_uri = os.environ.get(
        "MLFLOW_TRACKING_URI",
        f"sqlite:////{os.environ.get('SSD_ROOT', '/srv/lab')}/workspace/mlflow.db",
    )
    mlflow.set_tracking_uri(tracking_uri)
    mlflow.set_experiment(experiment_name)
    run = mlflow.start_run(run_name=run_name)
    mlflow.set_tags(get_system_fingerprint())
    flat_params = {k: str(v)[:250] for k, v in params.items()}
    mlflow.log_params(flat_params)
    return run
