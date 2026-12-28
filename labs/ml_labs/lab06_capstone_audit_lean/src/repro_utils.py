"""
ICLR / NeurIPS Standard Reproducibility & MLflow Logging Utilities (ROCm / Dual R9700).
Logs every run to local SQLite MLflow (/srv/lab/workspace/mlflow.db) when installed,
and always appends a structured JSONL audit log under outputs/runs.jsonl.
"""
import json
import os
import platform
import random
import subprocess
import time
from pathlib import Path
from typing import Any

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


def get_device(prefer_gpu: bool = True) -> torch.device:
    if prefer_gpu and torch.cuda.is_available():
        return torch.device("cuda")
    return torch.device("cpu")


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
        "hip_version": getattr(torch.version, "hip", None) or "none",
        "gpu_count": len(gpus),
        "gpus": ", ".join(gpus) if gpus else "cpu",
        "host": platform.node(),
    }


class RunLogger:
    def __init__(self, experiment_name: str, run_name: str, params: dict[str, Any], log_dir: Path):
        self.experiment_name = experiment_name
        self.run_name = run_name
        self.params = params
        self.log_dir = Path(log_dir)
        self.log_dir.mkdir(parents=True, exist_ok=True)
        self.jsonl_path = self.log_dir / "runs.jsonl"
        self.metrics: dict[str, list[tuple[int, float]]] = {}
        self._mlflow = None

    def __enter__(self):
        try:
            import mlflow

            tracking_uri = os.environ.get(
                "MLFLOW_TRACKING_URI",
                f"sqlite:////{os.environ.get('SSD_ROOT', '/srv/lab')}/workspace/mlflow.db",
            )
            mlflow.set_tracking_uri(tracking_uri)
            mlflow.set_experiment(self.experiment_name)
            mlflow.start_run(run_name=self.run_name)
            mlflow.set_tags(get_system_fingerprint())
            mlflow.log_params({k: str(v)[:250] for k, v in self.params.items()})
            self._mlflow = mlflow
        except Exception:
            self._mlflow = None
        return self

    def log_metric(self, key: str, value: float, step: int = 0) -> None:
        self.metrics.setdefault(key, []).append((step, float(value)))
        if self._mlflow is not None:
            try:
                self._mlflow.log_metric(key, float(value), step=step)
            except Exception:
                pass

    def __exit__(self, exc_type, exc_val, exc_tb):
        record = {
            "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S"),
            "experiment": self.experiment_name,
            "run_name": self.run_name,
            "fingerprint": get_system_fingerprint(),
            "params": self.params,
            "final_metrics": {k: v[-1][1] for k, v in self.metrics.items() if v},
            "status": "FAILED" if exc_type is not None else "FINISHED",
        }
        with open(self.jsonl_path, "a", encoding="utf-8") as f:
            f.write(json.dumps(record) + "\n")
        if self._mlflow is not None:
            try:
                self._mlflow.end_run(status="FAILED" if exc_type is not None else "FINISHED")
            except Exception:
                pass
        return False
