# Off-Grid Post-LLM & Formal Math Research Lab

[![CI](https://img.shields.io/badge/CI-Provisioner%20%26%20Lab%20Audits-brightgreen)](.github/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![OS: Ubuntu 24.04 / 26.04](https://img.shields.io/badge/OS-Ubuntu%2024.04%20%7C%2026.04-orange)](scripts/setup_offgrid_postllm_lab.sh)
[![GPU: AMD ROCm & NVIDIA CUDA](https://img.shields.io/badge/GPU-AMD%20ROCm%20%7C%20NVIDIA%20CUDA-red)](docs/ARCHITECTURE.md)

A complete, open-source, **100% air-gappable AI, Systems, and Formal Mathematics research workstation** provisioner, paired with a **12-Lab Mastery Suite** (6 ICLR/NeurIPS ML/DL reproduction labs + 6 Lean 4 mathematical theory-design labs) and automated **audit & reproducibility harnesses**.

Built originally for a dual-GPU **AMD Radeon AI PRO R9700 (64 GB VRAM) + 2 TB SSD + 12 TB HDD** workstation, the provisioner now supports **automatic AMD ROCm / NVIDIA CUDA GPU detection** and **interactive storage profile selection** (`dual-drive` default vs. `single-disk` all-in-one).

---

## Modular Architecture (v43 — Git & Antigravity Ready)

The provisioner is cleanly decomposed so every stage and Python module can be edited, audited, and version-controlled independently while preserving the exact top-level CLI (`./scripts/setup_offgrid_postllm_lab.sh`):

- **`AGENTS.md` & `.agent/rules/offgrid-lab-context.md`** — Full engineering context, resolved pitfalls, and handoff guide for VS Code / Antigravity.
- **`scripts/setup_offgrid_postllm_lab.sh`** — Clean 61-line top-level orchestrator preserving all CLI flags and `STAGE_*=0|1` toggles.
- **`scripts/lib/common.sh`** — Shared CLI parser, storage profiles (`dual-drive` / `single-disk`), GPU auto-detection (`amd` / `nvidia` / `cpu`), backup-first restore helpers, and `install_python_asset`.
- **`scripts/stages/01_*.sh` .. `25_*.sh`** — 26 modular, standalone-runnable stage scripts (zero embedded Python heredocs or base64 blobs).
- **`python/`** — All standalone Python code organized into `mcp_servers/` (incl. patched `llm_trace_proxy.py` with `NEMOCHONK_TOOL_ID_MODE=strict9`), `harvesters/`, `indexers/`, `curriculum/`, and `tools/` (incl. `test_all_mcps_verbose.py`).
- **`labs/`** — All 12 Mastery Labs (6 ICLR/NeurIPS ML labs + 6 Lean 4 formalization labs), deployed directly by Stage 23.

## Key Capabilities

- **Hardware-Flexible Provisioning (`scripts/setup_offgrid_postllm_lab.sh`):**
  - **Auto-Detected GPU Backend:** Automatically probes **NVIDIA (CUDA)** vs. **AMD (ROCm)** GPUs, selecting matching PyTorch wheel indexes (`cu128` vs. `rocm7.2`), `llama.cpp` CMake build flags (`-DGGML_CUDA=ON` vs. `-DGGML_HIP=ON -DAMDGPU_TARGETS=...`), multi-GPU visibility variables (`CUDA_VISIBLE_DEVICES` vs. `ROCR_VISIBLE_DEVICES`), Docker base images, Julia GPU backends, and MCP telemetry (`nvidia-smi` vs. `rocm-smi`). Defaults cleanly to the author's reference setup (**AMD Radeon AI PRO R9700 / `gfx1201`**).
  - **2 Interactive Storage Profiles (Prior Step):** Prompts on launch to choose between:
    1. **Profile 1 — Dual-Drive Tiered *(Default)*:** Fast boot SSD (`/srv/lab`) for OS, toolchains, active envs, hot GGUFs, and Qdrant vector storage + secondary bulk HDD (`/mnt/lab-hdd/lab-data`) for multi-terabyte datasets, literature archives, books, and offline caches.
    2. **Profile 2 — Single-Disk Unified *(Sole Entire Disk)*:** Installs everything under one root directory (default `/srv/lab` + `/srv/lab/lab-data`) with identical symlinks so every lab, MCP server, and helper script runs unchanged without a second drive.
- **Complete Polyglot Numerical & Systems Stack:** C/C++/Fortran + 38 scientific/geometry/optimization repos, Anaconda3 (5 golden envs + local offline Conda channel), `uv` (Python 3.11–3.13 + JAX), Rust (`stable`+`nightly`, 4 offline templates, vendored crate vault), Haskell (GHC/Cabal/HLS + 150 packages + OpenGL/Dear ImGui), Julia SciML, Node.js/TypeScript/Three.js, Blender 5.2 LTS & UE5 MCP pipelines.
- **Offline Formal Mathematics & Verification (Lean 4):** Master Mathlib4 + REPL workspace, 21 Tier-1 prebuilt Lean 4 vaults (including audited `TauCeti`, `physlib`, `hilbert6`, `optlib`, `Stat-Lean`, `differential-geometry`, `carleson`, `cslib`, `leancert`, `duper`, `lean-smt`), 37 Tier-2 domain vaults, local Loogle + `lean-lsp-mcp` + `lean-explore`.
- **Offline Multi-Terabyte Literature, Courseware & Books RAG (0 GB VRAM):**
  - **Full-History NeurIPS (1987–2026) & ICLR (2013–2026):** ~56,500 papers, OpenReview peer reviews, PDFs, and shallow-cloned GitHub repos.
  - **Full-History arXiv (1991–2026, 43 Categories):** Math, Physics, QFT, Algebraic/Differential/Symplectic Geometry, HoTT, Optimization, Logic, Materials Science, ML (lossless LaTeX Parquet + GCS PDFs + dual-GPU BF16 Qdrant index).
  - **All ~2,588 MIT OpenCourseWare Courses (No Video):** Complete CC BY-NC-SA 4.0 lecture notes, `.tex` sources, problem sets, and exams, plus curated Open-Access textbooks and a personal drop-in book vault (`/srv/lab/books/personal/`).
  - **All-Time 171-Journal Volume-by-Volume OA & Paywalled DOI Catalog (Stage 25):** Invokes `scripts/harvest_journals_catalog.py` + `scripts/journals_list.json` (OpenAlex + Crossref fallback) to map every volume/issue into Open-Access URLs and paywalled reference/DOI lists, with automatic **3-layer deduplication** against your local Stage 20 arXiv vault (`manifest.sqlite`) and optional unique-OA PDF downloading.
- **SSD → 12 TB HDD Disaster Backup & Offline-First Restore (`scripts/backup_ssd_to_hdd.sh` + `--prefer-backup` / `--offline-only`):** Snapshots models, Lean 4 vaults, Qdrant DB, toolchains, `uv` envs, `conda-pack` tarballs, Docker `.tar.zst` mirrors, VS Code extensions, and APT `.deb` caches onto `/mnt/lab-hdd/lab-data/ssd_backup`. Re-running `setup_offgrid_postllm_lab.sh` after an OS wipe restores directly from the HDD first and falls back to the internet only if an item is missing.
- **Offline Kiwix ZIMs & DevDocs:** Wikipedia, StackOverflow, Math/Stats/CS StackExchange, ArchWiki, and offline API docs.
- **12 Runnable Mastery Labs (`labs/`) & Audit Suite (`audits/`):** 6 ICLR/NeurIPS ML/DL labs + 6 Lean 4 infrastructure & theory-design labs with immutable evaluation scripts, matched-FLOPs/bootstrap CI harnesses, Lean axiom/sorry auditors, and GitHub Actions CI.

---

## Repository Structure

```text
offgrid-postllm-research-lab/
├── README.md                              # Project documentation & quickstart
├── LICENSE                                # MIT License + third-party archive license notice
├── CONTRIBUTING.md                        # Contribution & offline-compatibility rules
├── .github/workflows/ci.yml               # GitHub Actions CI (provisioner + Lean + ML audits)
├── scripts/
│   ├── setup_offgrid_postllm_lab.sh       # Unified 25-stage provisioner (v42: GPU auto-detect + 2 storage profiles + HDD backup fallback)
│   ├── backup_ssd_to_hdd.sh               # Snapshots SSD toolchains, models, Lean 4, Qdrant, Conda packs & dotfiles to 12 TB HDD
│   ├── harvest_journals_catalog.py        # Stage 25: 171-journal volume/release OA & paywalled DOI harvester w/ arXiv dedup
│   ├── journals_list.json                 # Curated 171-journal catalog across all 4 research domains
│   └── setup_12tb_hdd.sh                  # 7-gate safety-checked secondary HDD formatter & systemd mounter
├── labs/                                  # Complete 12-Lab Mastery Suite (6 ML/DL + 6 Lean 4)
│   ├── README.md                          # Curriculum overview & walkthrough
│   ├── AGENTS_MASTER_PLAYBOOK.md          # Kilo Code + local LLM multi-mode research playbook
│   ├── deploy_to_offgrid_lab.sh           # One-command deployer into /srv/lab/workspace/
│   ├── run_all_smoke_tests.sh             # End-to-end smoke test & audit runner (--compile-lean optional)
│   ├── ml_labs/                           # lab01_sequence_probing .. lab06_capstone_audit_lean
│   ├── lean_labs/                         # lean_lab01_infra_mcp_loogle_repl .. lean_lab06_frontier_theory_capstone
│   └── shared/                            # Shared ML & Lean harnesses bundled for deployment
├── audits/                                # Standalone verification & reproducibility audit suite
│   ├── README.md                          # Audit documentation
│   ├── audit_provisioner.py               # Static & unit-test auditor for provisioner, profiles, GPUs & parsers
│   ├── ml_harness/                        # compute_audit.py, repro_utils.py, stats_eval.py, REPRO_CHECKLIST.md
│   └── lean_harness/                      # audit_lean_theory.py, blueprint_dag.py, oracle_bridge.py, THEORY_DESIGN_RUBRIC.md
└── docs/
    ├── ARCHITECTURE.md                    # Storage profiles, GPU matrix, Qdrant & MCP topology
    └── STAGE_REFERENCE.md                 # All 25 stages, sub-toggles & storage budgets
```

---

## Quickstart

### 1. Choose Your Storage Profile & Provision the Workstation

#### Option A — Interactive Prior Step (Recommended)
Run the provisioner as your normal Ubuntu user (with `sudo` access). As the very first step, it prompts you to pick **Profile 1 (Dual-Drive SSD + HDD, default)** or **Profile 2 (Single-Disk Unified)**, and automatically detects your **AMD** or **NVIDIA** GPU(s):

```bash
chmod +x scripts/setup_offgrid_postllm_lab.sh scripts/setup_12tb_hdd.sh

# (Profile 1 Dual-Drive only) Format & mount your secondary bulk HDD safely first:
sudo ./scripts/setup_12tb_hdd.sh                   # Read-only disk discovery
sudo ./scripts/setup_12tb_hdd.sh --device /dev/sdX --dry-run
sudo ./scripts/setup_12tb_hdd.sh --device /dev/sdX # Mounts via systemd at /mnt/lab-hdd

# Run the unified provisioner (asks Storage Profile 1 vs 2 first, auto-detects AMD/NVIDIA GPU):
./scripts/setup_offgrid_postllm_lab.sh
```

#### Option B — Non-Interactive CLI Flags (Ideal for `tmux` / Automation)

```bash
# Profile 1 (Dual-Drive Default) + Auto GPU Detection (defaults to AMD Radeon AI PRO R9700 / gfx1201):
./scripts/setup_offgrid_postllm_lab.sh --profile dual-drive --gpu auto

# Profile 2 (Single-Disk All-in-One) + Auto GPU Detection (e.g., NVIDIA CUDA workstation):
./scripts/setup_offgrid_postllm_lab.sh --profile single-disk --single-root /srv/lab --gpu auto

# Profile 2 on a smaller 1–2 TB SSD (Pass 1 toolchains, Lean 4, models & 12 labs only — skip multi-TB datasets):
STAGE_KNOWLEDGE_BASE=0 STAGE_DATASETS=0 STAGE_ICLR_NEURIPS_ARCHIVE=0 STAGE_REPRO_DATASETS=0 STAGE_PHYSICS_MATH_ARCHIVE=0 STAGE_VISION_3D_COMBINATORIAL=0   ./scripts/setup_offgrid_postllm_lab.sh --profile single-disk --gpu auto
```

*(Override GPU detection manually anytime via `--gpu amd`, `--gpu nvidia`, or `--gpu cpu`, or set `PYTORCH_WHEEL_INDEX` / `AMD_GFX_TARGET`.)*

### 2. Compile `llama.cpp` for Your Detected GPU & Launch Services

```bash
# Compiles llama-server with -DGGML_HIP=ON (AMD) or -DGGML_CUDA=ON (NVIDIA)
/srv/lab/scripts/build-llama-cpp-gpu.sh

# Start loopback Qdrant (:6333), Kiwix (:8088), DevDocs (:9292), and MLflow (:5000)
/srv/lab/scripts/start-local-services.sh

# Start local LLM inference (Profile A: 100% VRAM, or Profile B: Q8 + Vision + RAM offload)
/srv/lab/scripts/start-nemochonk-profile-A-vram.sh high
```

### 3. Deploy & Verify All 12 Mastery Labs and Audits

```bash
# 1. Audit the provisioner script, storage profiles, GPU detection & parsers
python3 audits/audit_provisioner.py

# 2. Deploy all 12 labs (6 ML + 6 Lean 4) into /srv/lab/workspace/
./labs/deploy_to_offgrid_lab.sh

# 3. Smoke-test all 12 labs end-to-end (add --compile-lean to compile every Lean solution via Lake)
conda activate lab-rocm-torch
./labs/run_all_smoke_tests.sh --workspace /srv/lab/workspace --compile-lean

# 4. Verify Qdrant collections, CPU-pinned RAG MCP, and llama-server endpoint
/srv/lab/scripts/verify-offline-search-stack.sh
```

### 4. Seal for Permanent Air-Gap Operation

Once all desired stages and smoke tests pass, seal Conda, Cargo, Cabal, `pnpm`, `npm`, Hugging Face, and `ufw` (loopback-only outbound firewall) for a 48-hour dry run before disconnecting Ethernet:

```bash
/srv/lab/scripts/seal-airgap-offline.sh
```

---

## Documentation & References

- **[Architecture & Hardware Matrix](docs/ARCHITECTURE.md):** Dual-drive vs. single-disk layout, AMD ROCm vs. NVIDIA CUDA settings, and zero-VRAM MCP topology.
- **[25-Stage Reference & Toggle Guide](docs/STAGE_REFERENCE.md):** Complete stage list, incremental resume flags, and disk footprints.
- **[12-Lab Mastery Curriculum](labs/README.md):** Detailed syllabus for ML Labs 01–06 and Lean 4 Labs 01–06.
- **[Audit & Reproducibility Suite](audits/README.md):** Provisioner CI auditor, ML matched-FLOPs/bootstrap CI harness, and Lean 4 axiom/DAG auditors.

---

## Publishing to GitHub

After extracting this archive locally:

```bash
unzip offgrid-postllm-research-lab.zip
cd offgrid-postllm-research-lab
git init -b main
git add .
git commit -m "Initial release: Off-Grid Post-LLM & Formal Math Research Lab (v42)"
git remote add origin git@github.com:<your-username>/offgrid-postllm-research-lab.git
git push -u origin main
```
