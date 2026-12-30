# Complete 25-Stage Provisioner Reference

Every stage in `scripts/setup_offgrid_postllm_lab.sh` can be toggled independently (`STAGE_*=0` or `1`) and resumed cleanly via SQLite WAL checkpoints or skip-if-exists logic.

## Pass 1 — Core Toolchains, Models, Agents & Lean 4 (Stages 1–15, ~390–440 GB)

| Stage | Toggle | Contents |
| :--- | :--- | :--- |
| **1** | `STAGE_SYSTEM_AND_CPP` | Ubuntu core, GCC/G++/GFortran/Clang, CMake/Ninja/Meson, 38 C++ numerical/geometry/optimization/HPC repos, `texlive-full`, Z3/CVC5, Docker, Node.js LTS, `uv`, `pixi`, offline APT `.deb` mirror. |
| **2** | `STAGE_GPU_CHECK` *(alias `STAGE_ROCM_CHECK`)* | Auto-verified GPU driver & SDK check (`rocm-smi`/`rocminfo`/`rocm-hip-sdk` for AMD; `nvidia-smi`/`nvcc` for NVIDIA). |
| **3** | `STAGE_ANACONDA_AND_ENVS` | Anaconda3 + 5 Conda envs (`lab-rocm-torch`, `lab-lrm-rl`, `lab-post-llm`, `lab-scicomp`, `lab-library-mcp`) + `conda-pack` tarballs. |
| **4** | `STAGE_LOCAL_CONDA_CHANNEL` | Indexed local offline Conda channel (`$DATA_ROOT/caches/conda-channel`) + `seal-conda-offline.sh`. |
| **5** | `STAGE_PYTHON_UV_AND_RUST_JULIA` | Relocatable Python 3.11/3.12/3.13 (`uv`), `ml-core` & `jax-core` venvs, Julia SciML + GPU package (`AMDGPU`/`CUDA`). |
| **5B** | `STAGE_RUST_FULL` | Rust `stable`+`nightly` (`miri`, `rust-analyzer`, WASM/musl), 20+ CLI tools, 4 starter templates (`num-viz`, `backend-infra`, `systems-lowlevel`, `ml-rust`), unified offline crate vendor vault. |
| **6** | `STAGE_HASKELL_FULL` | GHCup/GHC/Cabal/Stack/HLS, 92 core + 58 extended Hackage packages, `dear-imgui.hs`, frozen OpenGL 3.3 Core visualizer template. |
| **7** | `STAGE_JS_TS_THREEJS` | `pnpm` offline store, TypeScript, Vite, Biome, Three.js + React 19 + R3F + local Draco/KTX2 decoders. |
| **8** | `STAGE_AGENTS_AND_REPOS` | Kilo Code CLI, Serena LSP MCP, MLflow MCP, Jupyter MCP, DuckDB MCP, `lab_tools_mcp.py`, `local_docs_mcp.py`, `build-llama-cpp-gpu.sh`, `start-local-services.sh`, `autoresearch`, `nanoGPT`, `llama.cpp`, `ijepa`/`vjepa2`. |
| **9** | `STAGE_LOCAL_MODELS` | NemoChonk 95B GGUFs (Profile A `UD-Q4_K_XL` + Profile B `UD-Q8_K_XL` + `mmproj-BF16`), Qwen3-Coder-Next, DeepSeek-R1-Distill-70B, `BAAI/bge-m3`, `bge-reranker-v2-m3`, GPT-2/Mamba baselines. |
| **10** | `STAGE_LEAN_SOLVERS_AND_WORKSPACE` | `elan`, Zipperposition, Master Lean 4 + Mathlib4 + REPL workspace (`OffGridMathLab`). |
| **11** | `STAGE_LEAN_DOMAIN_VAULTS` | 21 Tier-1 prebuilt Lean 4 vaults (incl. `TauCeti`, `physlib`, `hilbert6`, `optlib`, `Stat-Lean`, `differential-geometry`, `carleson`, `cslib`, `leancert`, `duper`, `lean-smt`), 37 Tier-2 HDD vaults, 14 bare git mirrors, `new-offline-tauceti-project.sh`. |
| **12** | `STAGE_LEAN_MCP_AND_SEARCH` | `lean-lsp-mcp`, local Loogle cache, `lean-explore` local semantic DB. |
| **13** | `STAGE_RESEARCH_LIBRARY` (`13A`–`13D`) | 39 curated LLM/LRM papers (PDF + raw LaTeX), 13 repro repos, checkpointed BF16 Qdrant indexers (`index_library.py`, `index_lean_vault.py`), `research_library_mcp.py`, live trace proxy `watch-agent-live.sh`. |
| **14** | `STAGE_KILO_UNIFIED_CONFIG` | Unified `~/.config/kilo/kilo.jsonc`, workspace `.kilo`/`.vscode` MCP configs, 5 Kilo custom modes, `AGENTS.md`, `verify-offline-search-stack.sh`, `seal-airgap-offline.sh`. |
| **15** | `STAGE_OFFLINE_MIRRORS` | Zstd-compressed Docker images (auto-matched to AMD/NVIDIA PyTorch), Python wheelhouse, 49 offline VS Code extensions + air-gap `settings.json`. |

## Pass 2 — Bulk Knowledge, Datasets, Archives, GameDev, Labs & Books (Stages 16–25, ~5.5–7.5 TB)

| Stage | Toggle | Sub-Toggles & Est. Size |
| :--- | :--- | :--- |
| **16** | `STAGE_KNOWLEDGE_BASE` | Dynamically resolved latest Kiwix ZIMs (Wikipedia, StackOverflow, Math/Stats/CS SE, ArchWiki) (~175 GB). |
| **17** | `STAGE_DATASETS` | FineWeb-Edu (10BT + 350BT), Cosmopedia, FineMath, OpenWebMath, Proof-Pile-2, Lean-Workbook, ARC-AGI, SWE-bench, OpenMath/OpenCode/DAPO/s1K/LIMO/Big-Math, The Well PDEs, GiftEval, LeRobot (~2.83 TB). |
| **18** | `STAGE_ICLR_NEURIPS_ARCHIVE` | `18A_OPENREVIEW`, `18B_HISTORICAL`, `18C_FILES_REPOS`, `18D_INDEX_CONF`. Full-history **NeurIPS (1987–2026)** + **ICLR (2013–2026)** (~56.5K papers, PDFs + GitHub repos + checkpointed BF16 Qdrant index, ~0.63–1.32 TB). |
| **19** | `STAGE_REPRO_DATASETS` | MAD, Zoology, RULER, PutnamBench, GSM-Symbolic, ZebraLogic, HLE-Verified, CLRS, LRGB, OGBench, Objaverse shards, LiveCodeBench, SWE-smith, LeMat-Bulk, MPtrj (~220–265 GB). |
| **20** | `STAGE_PHYSICS_MATH_ARCHIVE` | `20A_REPOS`, `20B_TOOLS`, `20C_METADATA`, `20D_HARVEST_FILES`, `20E_INDEX_ARXIV`, `20F_REFRESH_LEAN`. Full **1991–2026 arXiv** across 43 math/physics/ML categories (incl. old-style pre-2007 IDs, LaTeX Parquet, GCS PDFs, dual-GPU BF16 Qdrant index) + Stacks/nLab/Lurie/HoTT (~1.6–2.8 TB). |
| **21** | `STAGE_VISION_3D_COMBINATORIAL` | `21A_2D_VISION`, `21B_3D_MESHES_SCENES`, `21C_COMBINATORIAL_GEOM`, `21D_GRAPHS_TOPOLOGY`. COCO, ADE20K-Camera, Geometry3K, MathVista, Thingi10K, GSO, CADBench, ScanNet-Depth, 474M Kreuzer-Skarke 4D polytopes, OGB, TUDataset, BREC (~250–515 GB). |
| **22** | `STAGE_GAMEDEV_UE5_BLENDER` | `22A_BLENDER_AND_MCP`, `22B_UE5_AND_MCP`, `22C_GAMEDEV_WORKSPACE`. Blender 5.2 LTS + offline `mcp-for-blender`, UE5 Linux runtime/extractor + Unreal MCP, `game-architect` mode. |
| **23** | `STAGE_RESEARCH_CURRICULUM` | `23A_REPRO_PACKAGES`, `23B_PAPER_TEMPLATES`, `23C_CURRICULUM_LABS`. Hydra/rliable/fvcore/calflops/SciencePlots, ICLR & NeurIPS 2026 LaTeX templates, all **12 Mastery Labs** (6 ML + 6 Lean 4). |
| **24** | `STAGE_SCIENTIFIC_BOOKS` | `24A_OPEN_ACCESS_BOOKS`, `24B_OAPEN_BULK`, `24D_MIT_OCW` (**all ~2,588 MIT OCW courses, no video**, ~65–85 GB), `24C_SYNC_AND_INDEX_BOOKS` (personal book drop-in + dual-GPU BF16 Qdrant indexing). |
| **25** | `STAGE_SCIENTIFIC_JOURNALS` | `25A_HARVEST_METADATA`, `25B_DOWNLOAD_OA_PDFS` (default `0`). Calls `scripts/harvest_journals_catalog.py` + `scripts/journals_list.json` (171 journals across all domains): All-time (`JOURNALS_YEAR_MIN=""`) OpenAlex/Crossref volume-by-volume OA URLs + per-journal paywalled lists (`paywalled_references.md/.csv/.bib`, ~1.4–3.3 GB metadata), local Stage-20 + global arXiv preprint rescue for paywalled papers, optional unique OA PDF downloads (~0.25–1.29 TB deduped), and `/srv/lab/scripts/harvest-journals.sh`. |
