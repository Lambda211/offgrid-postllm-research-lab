#!/usr/bin/env python3
"""Safely merge offline zero-telemetry / zero-network settings into VS Code User settings.json."""
import json, os, re
from pathlib import Path

settings_path = Path.home() / ".config/Code/User/settings.json"
existing = {}
if settings_path.exists():
    raw = settings_path.read_text(encoding="utf-8", errors="ignore")
    # Strip simple // line comments if present before parsing
    cleaned = re.sub(r"(?m)^\s*//.*$", "", raw)
    try:
        existing = json.loads(cleaned) if cleaned.strip() else {}
    except Exception:
        backup = settings_path.with_suffix(".json.bak")
        backup.write_text(raw, encoding="utf-8")
        existing = {}

ssd_root = os.environ.get("SSD_ROOT", "/srv/lab")
anaconda_dir = os.environ.get("ANACONDA_DIR", f"{ssd_root}/anaconda3")
elan_home = os.environ.get("ELAN_HOME", f"{ssd_root}/lean/elan")
toolchains_bin = f"{ssd_root}/toolchains/bin"

offline_overrides = {
    "update.mode": "none",
    "extensions.autoUpdate": False,
    "extensions.autoCheckUpdates": False,
    "telemetry.telemetryLevel": "off",
    "workbench.enableExperiments": False,
    "clangd.path": "/usr/bin/clangd",
    "clangd.checkUpdates": False,
    "haskell.manageHLS": "PATH",
    "yaml.schemaStore.enable": False,
    "evenBetterToml.schema.enabled": False,
    "julia.enableTelemetry": False,
    "gitlens.telemetry.enabled": False,
    "gitlens.showWelcomeOnInstall": False,
    "lean4.toolchainPath": elan_home,
    "python.defaultInterpreterPath": f"{anaconda_dir}/envs/lab-rocm-torch/bin/python",
    "fortran.fortls.path": f"{toolchains_bin}/fortls",
    "glsl-linter.validatorPath": "/usr/bin/glslangValidator",
    "glTF.defaultV2Engine": "Three.js",
    "biome.enabled": True,
    "typescript.disableAutomaticTypeAcquisition": True,
    "rust-analyzer.check.command": "clippy",
    "rust-analyzer.cargo.buildScripts.enable": True,
    "rust-analyzer.procMacro.enable": True,
    "rust-analyzer.inlayHints.chainingHints.enable": True,
    "rust-analyzer.inlayHints.parameterHints.enable": True,
    "protobuf.protoc.path": "/usr/bin/protoc",
    "dependi.rust.enabled": True,
}

existing.update(offline_overrides)
settings_path.write_text(json.dumps(existing, indent=2) + "\n", encoding="utf-8")
print(f">>> Merged offline air-gap VS Code settings into {settings_path}")
