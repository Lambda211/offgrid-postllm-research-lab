import os
import subprocess
try:
    from mcp.server.fastmcp import FastMCP  # mcp < 2.0
except ImportError:
    try:
        from mcp.server.mcpserver import MCPServer as FastMCP  # mcp >= 2.0
    except ImportError:
        from fastmcp import FastMCP
import sympy as sp

mcp = FastMCP("offgrid-lab-tools")


@mcp.tool()
def gpu_status() -> str:
    """Return live GPU utilization, VRAM, and thermals (auto-supports AMD ROCm and NVIDIA CUDA)."""
    import shutil

    vendor = os.environ.get("GPU_VENDOR", "auto").lower()
    if vendor == "nvidia" or (vendor == "auto" and shutil.which("nvidia-smi")):
        cmd = [
            "nvidia-smi",
            "--query-gpu=index,name,utilization.gpu,memory.used,memory.total,temperature.gpu",
            "--format=csv",
        ]
    elif shutil.which("rocm-smi"):
        cmd = ["rocm-smi", "--showmeminfo", "vram", "--showuse", "--showtemp"]
    elif shutil.which("nvidia-smi"):
        cmd = ["nvidia-smi"]
    else:
        return "No GPU CLI (rocm-smi / nvidia-smi) detected on PATH."
    out = subprocess.run(cmd, capture_output=True, text=True)
    return out.stdout or out.stderr


@mcp.tool()
def storage_status() -> str:
    """Return live free/used disk space for the active storage profile (dual-drive or single-disk)."""
    ssd_root = os.environ.get("SSD_ROOT", "/srv/lab")
    hdd_mount = os.environ.get("HDD_MOUNT", "/mnt/lab-hdd")
    paths = []
    for p in ("/", "/home", ssd_root, hdd_mount):
        if p and os.path.exists(p) and p not in paths:
            paths.append(p)
    out = subprocess.run(["df", "-h", *paths], capture_output=True, text=True)
    return out.stdout or out.stderr


@mcp.tool()
def sympy_verify(expression: str, operation: str = "simplify", var: str = "x") -> str:
    """Deterministically simplify, differentiate, or integrate a mathematical expression."""
    x = sp.Symbol(var)
    expr = sp.sympify(expression)
    if operation == "diff":
        return str(sp.diff(expr, x))
    if operation == "integrate":
        return str(sp.integrate(expr, x))
    return str(sp.simplify(expr))


@mcp.tool()
def run_lean_check(code: str) -> str:
    """Type-check a standalone snippet of Lean 4 code offline."""
    p = subprocess.run(["lean", "--stdin"], input=code, capture_output=True, text=True)
    return (p.stdout + "\n" + p.stderr).strip() or "OK: Verified with zero errors."


if __name__ == "__main__":
    mcp.run()
