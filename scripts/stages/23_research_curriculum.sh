#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 23: ICLR/NEURIPS ML RESEARCHER PEDAGOGICAL TRACK & REPRODUCIBILITY HARNESS
#   Closes the remaining gap for publication-grade offline ML/DL experimentation:
#     23A. Installs missing ICLR/NeurIPS methodology packages into BOTH `lab-rocm-torch`
#          and `ml-core` (+ caches wheels to HDD): hydra-core, omegaconf, tyro, pydantic,
#          rliable, torchinfo, fvcore, calflops, SciencePlots, pingouin, pyinstrument, tabulate
#     23B. Caches official ICLR 2026 (`ICLR/Master-Template`) & NeurIPS 2026 LaTeX
#          author kits offline into `$CURRICULUM_ROOT/templates/`
#     23C. Writes the reusable ICLR/NeurIPS Repro Harness (`repro_utils.py`,
#          `compute_audit.py`, `stats_eval.py`, `REPRO_CHECKLIST.md`), 6 progressive
#          reproduction lab briefs (`01`..`06`), and `/srv/lab/scripts/new-repro-lab.sh`
# ==============================================================================
if [[ "$STAGE_RESEARCH_CURRICULUM" -eq 1 ]]; then
  echo ">>> [Stage 23/23] Installing ICLR/NeurIPS reproducibility packages, LaTeX templates & 6-lab curriculum..."

  # --- 23A. Missing Experiment-Config, Matched-FLOPs, Profiling & Statistical Rigor Packages ---
  if [[ "$STAGE_23A_REPRO_PACKAGES" -eq 1 ]]; then
    echo "    [Stage 23A] Installing hydra-core, tyro, rliable, torchinfo, fvcore, calflops, SciencePlots, pingouin, pyinstrument..."
    REPRO_PKGS=(
      hydra-core
      omegaconf
      tyro
      pydantic
      rliable
      torchinfo
      fvcore
      calflops
      SciencePlots
      pingouin
      pyinstrument
      tabulate
    )
    if [[ -x "$ANACONDA_DIR/bin/conda" ]] && "$ANACONDA_DIR/bin/conda" env list | grep -q "^lab-rocm-torch "; then
      load_conda
      conda run -n lab-rocm-torch pip install --cache-dir "$PIP_CACHE_DIR" "${REPRO_PKGS[@]}" || true
    fi
    if [[ -d "$SSD_ROOT/envs/ml-core" ]]; then
      uv pip install --python "$SSD_ROOT/envs/ml-core/bin/python" "${REPRO_PKGS[@]}" || true
      "$SSD_ROOT/envs/ml-core/bin/pip" download -d "$CACHE_ROOT/wheels" "${REPRO_PKGS[@]}" || true
    fi
  else
    echo "    [Stage 23A] Skipped (STAGE_23A_REPRO_PACKAGES=0)"
  fi

  # --- 23B. Official ICLR 2026 & NeurIPS 2026 LaTeX Author Kits (Cached Offline) ---
  if [[ "$STAGE_23B_PAPER_TEMPLATES" -eq 1 ]]; then
    echo "    [Stage 23B] Caching official ICLR 2026 & NeurIPS 2026 LaTeX templates -> $CURRICULUM_ROOT/templates..."
    cd "$CURRICULUM_ROOT/templates"

    # Official ICLR Master-Template (includes iclr2026/iclr2026_conference.sty, .bst, math_commands.tex)
    [[ -d ICLR-Master-Template ]] || git clone --depth 1 https://github.com/ICLR/Master-Template.git ICLR-Master-Template || true

    # Dynamically locate & download official NeurIPS 2026 LaTeX style kit from neurips.cc CallForPapers
    mkdir -p neurips_2026
    if [[ ! -f "$CURRICULUM_ROOT/templates/neurips_2026/neurips_2026.sty" ]]; then
      NEURIPS_ZIP_URL="$(curl -fsSL --connect-timeout 15 "https://neurips.cc/Conferences/2026/CallForPapers" 2>/dev/null \
        | grep -oE 'https://[^"]+NeurIPS[^"]*2026[^"]*\.zip|https://media\.neurips\.cc/[^"]+\.zip' \
        | head -n 1 || true)"
      if [[ -n "$NEURIPS_ZIP_URL" ]]; then
        echo "      Downloading official NeurIPS 2026 LaTeX kit: $NEURIPS_ZIP_URL"
        curl -fsSL "$NEURIPS_ZIP_URL" -o "$CURRICULUM_ROOT/templates/neurips_2026.zip" && \
          unzip -q -o "$CURRICULUM_ROOT/templates/neurips_2026.zip" -d "$CURRICULUM_ROOT/templates/neurips_2026" || true
      else
        echo "      [INFO] Could not auto-scrape NeurIPS 2026 zip URL; check https://neurips.cc/Conferences/2026/CallForPapers if needed."
      fi
    fi
  else
    echo "    [Stage 23B] Skipped (STAGE_23B_PAPER_TEMPLATES=0)"
  fi

  # --- 23C. Reusable ICLR/NeurIPS Repro Harness, 6 Lab Briefs & Scaffolder ---
  if [[ "$STAGE_23C_CURRICULUM_LABS" -eq 1 ]]; then
    echo "    [Stage 23C] Writing ICLR/NeurIPS reproducibility harness & 6-lab curriculum -> $CURRICULUM_ROOT..."
    TPL="$CURRICULUM_ROOT/repro_template"
    mkdir -p "$TPL"/{configs,src,eval,paper} "$CURRICULUM_ROOT/labs"

    install_python_asset "curriculum/repro_utils.py" "$TPL/src/repro_utils.py"

    install_python_asset "curriculum/compute_audit.py" "$TPL/src/compute_audit.py"

    install_python_asset "curriculum/stats_eval.py" "$TPL/src/stats_eval.py"

    cat << 'EOF' > "$TPL/REPRO_CHECKLIST.md"
# ICLR / NeurIPS Reproduction & Audit Checklist

Before marking a lab reproduction **Verified**, **Falsified**, or **Inconclusive**, confirm every item:

1. **Claim Extraction:** Quote the exact Table/Figure number, metric, dataset split, and baseline from the local PDF/LaTeX (`local-research-library` MCP).
2. **Environment & Hardware Lock:** Record `git rev-parse HEAD`, Python/PyTorch/ROCm versions, GPU count (`1x` or `2x R9700`), and exact Hydra YAML config in MLflow.
3. **Immutable Evaluation:** Place dataset splits and metric evaluators inside `eval/` and NEVER modify them while tuning models.
4. **Matched-Compute Audit:** Run `src/compute_audit.py` on both your method and the baseline (verify parameter count, forward FLOPs, and wall-clock step time on `gfx1201`).
5. **Multi-Seed Statistical Rigor:** Run at least 3–5 seeds (or report exact compute budget if scaled down). Report Mean ± Std, IQM, and 95% stratified bootstrap CIs via `src/stats_eval.py`.
6. **Failure Logs & Honest Scale Disclosure:** Keep failed runs in MLflow (do not delete them) and explicitly disclose any batch-size, step-count, or dataset-scale differences from the paper.
7. **Adversarial Audit Pass:** Switch Kilo Code to `adversarial-reviewer` mode to audit train/val leakage, silent broadcasting bugs, seed cherry-picking, and unfair baseline hyperparameters.
8. **Own-Words Takeaway & LaTeX Report:** Compile a 2–4 page report in `paper/` using the offline ICLR 2026 or NeurIPS 2026 template, writing the final takeaway in your own words.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/README.md"
# Off-Grid ML/DL Researcher Mastery Track (ICLR / NeurIPS Standard)

Six progressive, hands-on reproduction labs designed specifically for your dual-R9700 workstation,
offline research library, datasets on `/mnt/lab-hdd`, and Kilo Code + NemoChonk 95B multi-mode workflow.

| Lab | Theme & ICLR/NeurIPS Pillar | Local Datasets & Repos | Primary Kilo Code Modes |
| :--- | :--- | :--- | :--- |
| **Lab 01** | **Tool Mastery & Mechanistic Sequence Probing** (MQAR / MAD: Attention vs. Mamba/SSM) | `11_repro_labs/01_arch_probing/{zoology,mad-lab}` | `theorist` -> `lab-runner` -> `adversarial-reviewer` |
| **Lab 02** | **Matched-FLOPs Pretraining & Custom ROCm/Triton Kernel** (nanoGPT vs. Mamba/GLA on FineWeb-Edu) | `01_proto/{TinyStories,fineweb-edu-10BT}`, `agents/repos/nanoGPT` | `kernel-smith` -> `lab-runner` -> `adversarial-reviewer` |
| **Lab 03** | **LRM Post-Training & RLVR Reproduction** (s1 / LIMO / GRPO / DAPO test-time scaling) | `04b_lrm_rlvr/{s1K,LIMO,DAPO-Math-17k,Big-Math-RL-Verified}`, `library/repos/{s1,LIMO,open-r1,verl}` | `theorist` -> `lab-runner` -> `adversarial-reviewer` |
| **Lab 04** | **Geometric, Graph & 3D Deep Learning** (Beyond-1-WL GNNs on BREC/LRGB + 3D Mesh Geometry on Thingi10K/Objaverse) | `11_repro_labs/03_algo_graphs/LRGB`, `12_vision_3d_geom_graphs/{04_graph_structures/BREC,02_3d_meshes_cad_scenes/Thingi10K}` | `theorist` -> `lab-runner` (Three.js 3D viz) |
| **Lab 05** | **Scientific ML & Physics PDE / Offline World Models** (Neural Operators on The Well OR OGBench 1M) | `08_science_graphs/the_well`, `11_repro_labs/04_rl_world_models/ogbench_data` | `theorist` -> `kernel-smith` -> `lab-runner` |
| **Lab 06** | **Full End-to-End ICLR/NeurIPS Paper Reproduction + Adversarial Falsification + Formal Lemma** | Any paper from `search_conferences` (ICLR/NeurIPS 2022–2026) + `Lean 4` master workspace | All 5 modes (`theorist`, `kernel-smith`, `lab-runner`, `adversarial-reviewer`, `lean-prover`) |

## Quickstart
Spawn any lab into `/srv/lab/workspace/` with full MCP, MLflow, statistical eval, and LaTeX report scaffolding:
```bash
/srv/lab/scripts/new-repro-lab.sh lab01_sequence_probing /srv/lab/workspace/lab01_sequence_probing
```
EOF

    # Write the 6 detailed Lab Briefs
    cat << 'EOF' > "$CURRICULUM_ROOT/labs/01_sequence_probing_mad_zoology.md"
# Lab 01 — Off-Grid Stack Mastery & Sequence Architecture Probing (MAD / Zoology)
- **Target Duration:** 2–3 days (fast iterations, minutes per run on 1x R9700).
- **Local References:** Call `search_papers("Mamba structured state space duality")` and `search_conferences("Zoology recall associative memory")`. Repos: `/srv/lab/datasets/11_repro_labs/01_arch_probing/{zoology,mad-lab}`.
- **Goal:** Reproduce the Multi-Query Associative Recall (MQAR) scaling gap between standard causal Attention, Hyena/Conv, and State-Space Models across sequence lengths 64 -> 512 and state dimensions 64 -> 256.
- **System Skills Mastered:**
  1. Launch `start-local-services.sh`, `start-nemochonk-profile-A-vram.sh high`, and `watch-agent-live.sh`.
  2. Query `local-research-library`, `duckdb-datasets`, `mlflow`, and `serena` MCP servers from Kilo Code.
  3. Enforce `eval/` immutability, run 5 seeds per configuration, verify matched parameters/FLOPs with `src/compute_audit.py`, and generate a 95% bootstrap CI table + figure with `src/stats_eval.py`.
  4. Run `adversarial-reviewer` mode to audit for train/val leakage and report Verdict (Verified / Falsified / Inconclusive).
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/02_matched_flops_pretraining_rocm.md"
# Lab 02 — Matched-FLOPs Language Modeling & ROCm/Triton Kernel Profiling
- **Target Duration:** 4–6 days (uses Mode B split-GPU overnight training or 2x R9700 DDP).
- **Local References:** `search_papers("Chinchilla scaling laws")`, `search_papers("FlashAttention-2")`, `search_papers("Mamba-2")`. Dataset: `/srv/lab/datasets/01_proto/TinyStories` (stage to `/srv/lab/scratch-ssd` via `stage-dataset-to-ssd.sh`), then `01_proto/fineweb-edu-10BT`. Codebase: `/srv/lab/agents/repos/nanoGPT` & `/srv/lab/library/repos/mamba`.
- **Goal:** Train two strictly FLOPs-matched ~50M–125M models (Transformer w/ RoPE+RMSNorm+SwiGLU vs. architectural modification of your choice: e.g., GQA, MLA, or SSM hybrid) on the same token budget.
- **System Skills Mastered:**
  1. Stage hot shards HDD -> SSD scratch and stream Parquet cleanly without CPU bottlenecks (`pyinstrument`).
  2. Profile GPU utilization on `gfx1201` with `src/compute_audit.py` (`profile_rocm_step`) and inspect bottlenecks.
  3. Use Kilo Code `kernel-smith` mode to implement and numerically verify (`fp64` reference test) one fused Triton or C++/HIP/nanobind operator (e.g., fused RMSNorm or RoPE).
  4. Log checkpoints to `/mnt/lab-hdd/lab-data/archives/checkpoints/` and compare validation perplexity vs. FLOPs & wall-clock time in MLflow.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/03_lrm_rlvr_post_training.md"
# Lab 03 — Large Reasoning Models (LRMs): s1/LIMO SFT & GRPO/DAPO RLVR
- **Target Duration:** 5–7 days.
- **Local References:** `search_papers("s1 simple test-time scaling")`, `search_papers("LIMO less is more")`, `search_papers("DAPO open-source RL")`, `search_papers("DeepSeek-R1")`. Repos: `/srv/lab/library/repos/{s1,LIMO,Logic-RL,open-r1,verl}`. Datasets: `/srv/lab/datasets/04b_lrm_rlvr/{s1K,LIMO,DAPO-Math-17k,Big-Math-RL-Verified}` + `11_repro_labs/02_formal_reasoning/{GSM-Symbolic,ZebraLogicBench,MathArena-aime_2026}`.
- **Goal:** Reproduce the test-time budget forcing curve (s1) or rule-based GRPO/DAPO reward dynamics on a small open base model, comparing pass@1 and pass@k on GSM-Symbolic (testing reasoning robustness under surface perturbations) vs. standard math benchmarks.
- **System Skills Mastered:**
  1. Conda `lab-lrm-rl` environment (`math-verify`, `trl`, `ray`, `peft`).
  2. Deterministic symbolic reward verification (no LLM-as-judge drift).
  3. Analyzing reward hacking, response-length collapse, and entropy trends in MLflow.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/04_geometric_graph_3d_learning.md"
# Lab 04 — Combinatorial Graphs (Beyond 1-WL) & 3D Geometric Deep Learning
- **Target Duration:** 5–7 days.
- **Local References:** `search_conferences("graph expressivity 1-WL BREC")` & `search_arxiv_domains("discrete differential geometry mesh neural", category="math.DG")`. Datasets: `/srv/lab/datasets/12_vision_3d_geom_graphs/04_graph_structures/{BREC,graphs-datasets/CSL,graphs-datasets/ZINC}`, `11_repro_labs/03_algo_graphs/LRGB`, `12_vision_3d_geom_graphs/02_3d_meshes_cad_scenes/Thingi10K`, `03_combinatorial_geometry/polytopes-4d`.
- **Goal:**
  - **Track A (Graphs):** Reproduce the expressivity ceiling of MPNN/GIN vs. subgraph/spectral/higher-order GNNs on `CSL` and `BREC` (400 non-isomorphic pairs), plus long-range propagation on `LRGB` (`Peptides-func`).
  - **Track B (3D/Combinatorial Geometry):** Compute topological & differential invariants (`GUDHI` persistence diagrams, `libigl`/`geometry-central` discrete curvature) on `Thingi10K` or `polytopes-4d` (via DuckDB + `CYTools`), train a geometric classifier/regressor, and visualize predictions interactively using `new-offline-threejs-lab.sh`.
- **System Skills Mastered:** Cross-language C++/Python (`nanobind` + `libigl`/`CGAL`), DuckDB querying over 474M Parquet rows, and interactive 3D Three.js visualization.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/05_physics_pde_and_world_models.md"
# Lab 05 — Scientific ML (The Well PDEs) & Offline Goal-Conditioned RL (OGBench)
- **Target Duration:** 5–7 days.
- **Local References:** `search_conferences("The Well physics benchmark")` & `search_conferences("OGBench offline goal-conditioned RL")`. Datasets: `/srv/lab/datasets/08_science_graphs/the_well/{gray_scott_reaction_diffusion,turbulent_radiative_layer_2D,shear_flow}` and `11_repro_labs/04_rl_world_models/ogbench_data`.
- **Goal:**
  - **Option A (Physics PDEs):** Reproduce FNO vs. U-Net/Transformer rollout stability on `gray_scott_reaction_diffusion` or `shear_flow` (leak-free v2.0), measuring VRMSE across rollout horizons and energy/spectral conservation. Inspect raw HDF5 tensors in VS Code with `H5Web`.
  - **Option B (Offline RL / World Models):** Reproduce IQL / HIQL / CRL baselines on 3 `OGBench` tasks (`pointmaze-medium`, `antmaze-medium`, `cube-single`) across 5 seeds and report IQM + 95% stratified bootstrap CIs via `rliable`.
EOF

    cat << 'EOF' > "$CURRICULUM_ROOT/labs/06_full_iclr_neurips_paper_repro_and_lean.md"
# Lab 06 — Capstone: End-to-End ICLR/NeurIPS Reproduction, Audit & Formal Verification
- **Target Duration:** 1–2 weeks.
- **Local References:** Pick ANY 2024–2026 ICLR or NeurIPS paper from your offline archive (`search_conferences`) that includes a cloned local GitHub repo (`local_repos`) and uses one of your offline datasets.
- **Goal:** Execute a complete, conference-grade scientific reproduction & extension:
  1. **Literature & Theory (`theorist` mode):** Read the paper PDF (`read_paper_pdf`) and OpenReview rebuttals; formalize and verify ONE core mathematical lemma or inequality from the paper in Lean 4 (`lean-prover` mode + `lean-lsp-mcp` + `search_lean_vault`).
  2. **Clean Re-Implementation (`lab-runner` + `kernel-smith`):** Reproduce the paper's main Table/Figure from its local repo (and/or clean re-implementation) across multiple seeds, logging every run to MLflow.
  3. **Stress-Test & Falsification (`adversarial-reviewer` mode):** Test one stress condition or ablation the authors omitted (e.g., matched-FLOPs baseline, OOD shift, hyperparameter sensitivity, or bug check).
  4. **Publication-Grade Artifact:** Compile a 4–8 page paper using your offline ICLR 2026 or NeurIPS 2026 LaTeX template (`$CURRICULUM_ROOT/templates/`), complete with `REPRO_CHECKLIST.md`, Claim-vs-Reproduced table, and honest Verdict.
EOF

    # Helper script to spawn a new ICLR/NeurIPS-grade reproduction lab wired to Kilo Code + MLflow + LaTeX
    cat << EOF > "$SSD_ROOT/scripts/new-repro-lab.sh"
#!/usr/bin/env bash
set -euo pipefail
LAB_NAME="\${1:?Usage: \$0 <lab_name> [/path/to/dest_dir]}"
DEST_DIR="\${2:-$SSD_ROOT/workspace/\$LAB_NAME}"
mkdir -p "\$DEST_DIR"
ABS_DEST="\$(readlink -f "\$DEST_DIR")"

rsync -a "$TPL/" "\$ABS_DEST/"
if [[ -d "$CURRICULUM_ROOT/templates/ICLR-Master-Template/iclr2026" ]]; then
  mkdir -p "\$ABS_DEST/paper/iclr2026"
  cp -r "$CURRICULUM_ROOT/templates/ICLR-Master-Template/iclr2026/." "\$ABS_DEST/paper/iclr2026/"
fi
if [[ -d "$CURRICULUM_ROOT/templates/neurips_2026" ]] && ls "$CURRICULUM_ROOT/templates/neurips_2026/"* >/dev/null 2>&1; then
  mkdir -p "\$ABS_DEST/paper/neurips2026"
  cp -r "$CURRICULUM_ROOT/templates/neurips_2026/." "\$ABS_DEST/paper/neurips2026/"
fi

# Initialize git repo so repro_utils.py records exact commit SHAs in MLflow
if [[ ! -d "\$ABS_DEST/.git" ]]; then
  (cd "\$ABS_DEST" && git init -q && git add -A && git commit -q -m "Init ICLR/NeurIPS repro lab: \$LAB_NAME" || true)
fi

# Wire Kilo Code & VS Code offline MCP configs (Serena, MLflow, DuckDB, Research Library, Qdrant, Git)
if [[ -x "$SSD_ROOT/scripts/init-experiment-repo.sh" ]]; then
  "$SSD_ROOT/scripts/init-experiment-repo.sh" "\$ABS_DEST"
fi

echo ">>> Created ICLR/NeurIPS reproduction lab at \$ABS_DEST"
echo ">>> Curriculum briefs live in: $CURRICULUM_ROOT/labs/"
echo ">>> Open \$ABS_DEST in VS Code / Kilo Code and start with 'theorist' mode!"
EOF
    chmod +x "$SSD_ROOT/scripts/new-repro-lab.sh"

    # Unpack & deploy the COMPLETE 12-Lab Mastery Suite (6 ML/DL ICLR-NeurIPS Labs + 6 Exhaustive Lean 4 Infra & Theory-Design Labs)
    echo "    [Stage 23C] Extracting & deploying all 12 Mastery Labs (6 ML + 6 Lean 4) -> $CURRICULUM_ROOT/offgrid_mastery_labs..."
    mkdir -p "$CURRICULUM_ROOT/offgrid_mastery_labs"
    if command -v rsync >/dev/null 2>&1; then
      rsync -a --exclude="__pycache__" --exclude="*.pyc" "$REPO_ROOT/labs/" "$CURRICULUM_ROOT/offgrid_mastery_labs/"
    else
      cp -r "$REPO_ROOT/labs/." "$CURRICULUM_ROOT/offgrid_mastery_labs/"
    fi
    SSD_ROOT="$SSD_ROOT" CURRICULUM_ROOT="$CURRICULUM_ROOT" WORKSPACE_ROOT="$SSD_ROOT/workspace" LEAN_ROOT="$LEAN_ROOT" \
      "$CURRICULUM_ROOT/offgrid_mastery_labs/deploy_to_offgrid_lab.sh"
    ln -sfn "$CURRICULUM_ROOT/offgrid_mastery_labs/deploy_to_offgrid_lab.sh" "$SSD_ROOT/scripts/deploy-mastery-labs.sh"
    ln -sfn "$CURRICULUM_ROOT/offgrid_mastery_labs/run_all_smoke_tests.sh" "$SSD_ROOT/scripts/verify-mastery-labs.sh"
  else
    echo "    [Stage 23C] Skipped (STAGE_23C_CURRICULUM_LABS=0)"
  fi
fi

