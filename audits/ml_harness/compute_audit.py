"""
Matched-FLOPs, Parameter Count & ROCm/CUDA Profiler Audit Utility.
"""
from pathlib import Path
from typing import Any

import torch


def audit_model_compute(
    model: torch.nn.Module,
    input_shape: tuple[int, ...],
    dtype: torch.dtype = torch.float32,
    input_dtype: torch.dtype | None = None,
    device: str | None = None,
) -> dict[str, Any]:
    dev = device or ("cuda" if torch.cuda.is_available() else "cpu")
    model = model.to(dev)
    total_params = sum(p.numel() for p in model.parameters())
    trainable_params = sum(p.numel() for p in model.parameters() if p.requires_grad)

    in_dt = input_dtype or dtype
    if in_dt in (torch.int32, torch.int64, torch.long):
        dummy = torch.randint(0, 32, input_shape, dtype=in_dt, device=dev)
    else:
        dummy = torch.randn(input_shape, dtype=in_dt, device=dev)

    flops = None
    try:
        from fvcore.nn import FlopCountAnalysis

        flops = int(FlopCountAnalysis(model, (dummy,)).total())
    except Exception:
        try:
            from torch.utils.flop_counter import FlopCounterMode

            with FlopCounterMode(display=False) as fc:
                _ = model(dummy)
            flops = int(fc.get_total_flops())
        except Exception:
            flops = None

    return {
        "device": dev,
        "total_params": total_params,
        "trainable_params": trainable_params,
        "forward_flops": flops,
        "input_shape": list(input_shape),
    }


def profile_rocm_step(
    step_fn,
    out_trace_path: str | Path,
    warmup: int = 1,
    active: int = 2,
) -> Path:
    out_path = Path(out_trace_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    activities = [torch.profiler.ProfilerActivity.CPU]
    if torch.cuda.is_available():
        activities.append(torch.profiler.ProfilerActivity.CUDA)
    with torch.profiler.profile(
        activities=activities,
        schedule=torch.profiler.schedule(wait=1, warmup=warmup, active=active, repeat=1),
        record_shapes=True,
        profile_memory=True,
        with_flops=True,
    ) as prof:
        for _ in range(1 + warmup + active):
            step_fn()
            if torch.cuda.is_available():
                torch.cuda.synchronize()
            prof.step()
    prof.export_chrome_trace(str(out_path))
    return out_path
