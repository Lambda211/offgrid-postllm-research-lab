# System Architecture

## 1. Dual Storage Profiles (Selected at Prior Step)

The provisioner prompts interactively at startup (or accepts `--profile dual-drive|single-disk` / `STORAGE_PROFILE=...`) so the exact same paths, MCP configs, and lab scripts work on both multi-drive workstations and single-drive machines.

| Path / Symlink | Profile 1: `dual-drive` *(Default)* | Profile 2: `single-disk` *(Sole Disk)* |
| :--- | :--- | :--- |
| Active Root (`$SSD_ROOT`) | `/srv/lab` *(2 TB Boot SSD)* | `/srv/lab` *(or `--single-root <DIR>`)* |
| Bulk Data Root (`$DATA_ROOT`) | `/mnt/lab-hdd/lab-data` *(12 TB HDD)* | `$SSD_ROOT/lab-data` *(same disk)* |
| Unified Symlinks | `/srv/lab/{datasets,conferences,arxiv-domains,books,journals,knowledge,caches,archives}` → `$DATA_ROOT/...` | Identical symlinks → `$SSD_ROOT/lab-data/...` |
| Safety Guard | Hard-aborts if `$HDD_MOUNT` is unmounted or shares a block device with `/` or `/home` | Sets `ALLOW_SAME_FILESYSTEM=1` & checks free GB via `df -BG` |

## 2. Automatic GPU Detection Matrix (AMD ROCm Default vs. NVIDIA CUDA)

`detect_gpu_hardware()` probes the machine automatically (`--gpu auto`, default) and falls back to the author's reference workstation (**AMD Radeon AI PRO R9700 / `gfx1201`**) if no NVIDIA GPU is detected.

| Setting | AMD ROCm *(Default: Radeon AI PRO R9700)* | NVIDIA CUDA *(Auto-Detected)* | CPU-Only (`--gpu cpu`) |
| :--- | :--- | :--- | :--- |
| `GPU_VENDOR` | `amd` | `nvidia` | `cpu` |
| `PYTORCH_WHEEL_INDEX` | `https://download.pytorch.org/whl/rocm7.2` | `https://download.pytorch.org/whl/cu128` | `https://download.pytorch.org/whl/cpu` |
| `GPU_VISIBLE_VAR` | `ROCR_VISIBLE_DEVICES` | `CUDA_VISIBLE_DEVICES` | `CUDA_VISIBLE_DEVICES` |
| `LLAMA_CMAKE_GPU_FLAGS` | `-DGGML_HIP=ON -DAMDGPU_TARGETS=$AMD_GFX_TARGET` *(auto-detected; default `gfx1201`)* | `-DGGML_CUDA=ON` | *(CPU build)* |
| `PYTORCH_DOCKER_IMAGE` | `rocm/pytorch:rocm10.2.0_ubuntu24.04_py3.12_pytorch_release_2.15.0` | `pytorch/pytorch:latest` | `pytorch/pytorch:latest` |
| `JULIA_GPU_PKG` | `AMDGPU` | `CUDA` | *(none)* |
| `lab_tools_mcp.py` (`gpu_status`) | `rocm-smi` | `nvidia-smi` | Fallback notice |

## 3. Local Air-Gapped Agent & MCP Topology (0 GB VRAM Overhead)

All search, database, and formal-verification services stay strictly on **CPU + System RAM** over loopback (`127.0.0.1`), leaving **100% of GPU VRAM** available for local LLM inference (`llama-server` on `:8080`, live color-coded trace proxy on `:8081`) and PyTorch/JAX training:

- **Qdrant (`127.0.0.1:6333` REST / `:6334` gRPC):** Loopback Docker container (concurrent multi-agent safe; INT8 quantized vectors in RAM) hosting:
  - `llm_lrm_research_library` (39 curated landmark LLM/LRM papers with raw LaTeX)
  - `iclr_neurips_2022_2026` (full-history NeurIPS 1987–2026 & ICLR 2013–2026 archive)
  - `arxiv_qft_ag_hott_2012_2026` (full-history 1991–2026 43-category arXiv math/physics/ML vault)
  - `lean4_formal_vault` (58+ local Lean 4 repositories incl. Mathlib4, TauCeti, Physlib, Hilbert6, Optlib, Stat-Lean)
  - `scientific_books_library` (Open-Access textbooks + all ~2,588 MIT OCW courses + personal drop-in books)
- **Kiwix-Serve (`127.0.0.1:8088`):** Offline Wikipedia, StackOverflow, Math/Stats/CS StackExchange, ArchWiki.
- **DevDocs (`127.0.0.1:9292`):** Offline API docs for Python, C/C++, Rust, Haskell, JS/TS, Julia.
- **MLflow (`127.0.0.1:5000`):** SQLite backend on SSD, artifacts on `$ARCHIVE_DIR/experiments`.
- **Lean 4 MCPs:** `lean-lsp-mcp` (with local Loogle + REPL) and `lean-explore` local backend.

## 4. SSD → 12 TB HDD Disaster Backup & Offline-First Restore (v42)

Run `scripts/backup_ssd_to_hdd.sh` (or `/srv/lab/scripts/backup-ssd-to-hdd.sh`) before sealing air-gap or wiping Ubuntu. It saves every SSD-resident component onto `/mnt/lab-hdd/lab-data/ssd_backup/` (plus `$CACHE_ROOT/{apt,conda_packs,docker_tarballs,vsix,installers}`) in its most practical format:
- **Direct incremental `rsync -aHAX` mirrors** for fixed-path `/srv/lab/{models,lean,library,toolchains,envs,agents,curriculum,gamedev-workspace,scripts,workspace}` (excluding symlinks back to HDD).
- **Relocatable `conda-pack` `.tar.gz`** tarballs for all 6 Conda environments (`lab-*`) + cached `Anaconda3-*.sh`.
- **Zstd tarballs** for `~/.julia`, `~/.juliaup`, `~/.opam`, `~/.pixi`, `~/.config/kilo`, `~/.local/bin`, Docker images, and VS Code extensions, plus local APT `Packages.gz`.

On a fresh Ubuntu install, `scripts/setup_offgrid_postllm_lab.sh` defaults to `PREFER_BACKUP=1` (restore from HDD first, internet fallback if missing) and supports `--offline-only` for 100% air-gapped recovery.
