#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 11: LEAN 4 DOMAIN VAULTS (SSD) + BARE LOCAL GIT MIRRORS (12 TB HDD)
# ==============================================================================
if [[ "$STAGE_LEAN_DOMAIN_VAULTS" -eq 1 ]]; then
  echo ">>> [Stage 11/25] Restoring/cloning Lean 4 vaults (SSD) & bare git mirrors (HDD; backup-first)..."
  _LEAN11_RESTORED=0
  restore_from_backup "srv_lab/lean/libraries" "$LEAN_ROOT/libraries" "21 Tier-1 Prebuilt Lean 4 Vaults (incl. TauCeti)" && _LEAN11_RESTORED=1 || true
  cd "$LEAN_ROOT/libraries"
  if [[ "$_LEAN11_RESTORED" -eq 0 && "$OFFLINE_ONLY" -ne 1 ]]; then

  # Tier 1: 21 Flagship Cross-Field Lean 4 Vaults (Cloned + Prebuilt on 2 TB SSD for instant lake/MCP import)
  # Note: HEPLean/PhysLean officially migrated to leanprover-community/physlib (now bundles Physlib + PhyslibAlpha + QuantumInfo)
  VAULT_REPOS=(
    # Core CS, Certified Numerics, ATP & SMT Tactics (isolated toolchains so they never conflict with master-workspace Mathlib)
    "https://github.com/leanprover/cslib.git"
    "https://github.com/alerad/leancert.git"
    "https://github.com/leanprover-community/duper.git"
    "https://github.com/ufmg-smite/lean-smt.git"
    # Physics, QFT, AQFT & Scientific Computing
    "https://github.com/lecopivo/SciLean.git"
    "https://github.com/leanprover-community/physlib.git"
    "https://github.com/hilbert6/hilbert6.git"
    # Broad Research-Level Math Hub (Lean FRO / Mathlib Initiative: Schemes, Optimal Transport W2/KL/Fokker-Planck, Analysis, etc.)
    "https://github.com/TauCetiProject/TauCeti.git"
    # Optimization, Statistical Learning Theory, Probability, Statistics & Stochastic Processes
    "https://github.com/optsuite/optlib.git"
    "https://github.com/StatLean/Stat-Lean.git"
    "https://github.com/YuanheZ/lean-stat-learning-theory.git"
    "https://github.com/RemyDegenne/brownian-motion.git"
    # Differential Geometry, Geometric Analysis, Harmonic Analysis & Measure Theory
    "https://github.com/qinz1yang/differential-geometry.git"
    "https://github.com/fpvandoorn/carleson.git"
    # Mathematical Logic & Model Theory Foundations
    "https://github.com/FormalizedFormalLogic/Foundation.git"
    # Lean 4 Automation, ATP Hammers, Benchmarks & Doc Generation
    "https://github.com/JOSHCLUNE/LeanHammer.git"
    "https://github.com/leanprover-community/lean-auto.git"
    "https://github.com/google-deepmind/formal-conjectures.git"
    "https://github.com/centaur-ai/Pantograph.git"
    "https://github.com/lean-dojo/LeanDojo-v2.git"
    "https://github.com/leanprover/doc-gen4.git"
  )

  for url in "${VAULT_REPOS[@]}"; do
    repo="$(basename "$url" .git)"
    if [[ "$repo" == "TauCeti" ]]; then
      echo "    [Tier 1 SSD] Setting up TauCeti (audited snapshot + trusted prebuilt olean cache)..."
      RESOLVED_TC_TAG="$TAUCETI_TAG"
      if [[ "$RESOLVED_TC_TAG" == "latest" ]]; then
        RESOLVED_TC_TAG="$(git ls-remote --tags --refs "$url" 'v*' 2>/dev/null | awk '{print $2}' | sed 's|refs/tags/||' | sort -V | tail -n 1 || true)"
        RESOLVED_TC_TAG="${RESOLVED_TC_TAG:-v4.38.0-rc2}"
      fi
      if [[ ! -d "$repo" ]]; then
        echo "      Cloning TauCeti at audited tag: $RESOLVED_TC_TAG"
        git clone --depth 1 --branch "$RESOLVED_TC_TAG" "$url" "$repo" || \
          git clone --depth 1 "$url" "$repo" || { echo "!!! Clone failed: $url"; continue; }
      elif [[ "$TAUCETI_KEEP_BRANCH" -ne 1 ]]; then
        echo "      Ensuring existing TauCeti clone is on audited tag: $RESOLVED_TC_TAG (set TAUCETI_KEEP_BRANCH=1 to keep current branch)"
        (
          cd "$repo"
          git fetch --depth 1 origin "refs/tags/${RESOLVED_TC_TAG}:refs/tags/${RESOLVED_TC_TAG}" 2>/dev/null || \
            git fetch --depth 1 origin tag "$RESOLVED_TC_TAG" 2>/dev/null || true
          git checkout "$RESOLVED_TC_TAG" 2>/dev/null || echo "      [WARN] Could not checkout tag $RESOLVED_TC_TAG; staying on current HEAD."
        )
      fi
      (
        cd "$repo"
        if [[ -f "lean-toolchain" ]]; then
          TC="$(cat lean-toolchain)"
          echo "      Installing pinned toolchain for TauCeti: $TC"
          elan toolchain install "$TC" || true
          # Fetch BOTH Mathlib's cache AND TauCeti's own trusted prebuilt olean cache (avoids compiling ~20M lines on CPU!)
          lake exe cache get || true
          lake cache get --package=TauCeti || \
            lake cache get --service tauceti --repo TauCetiProject/TauCeti --package TauCeti || \
            echo "      [WARN] TauCeti cache pull had warnings — check network/tag ($RESOLVED_TC_TAG)."
          if [[ "$TAUCETI_SOURCE_BUILD" -eq 1 ]]; then
            echo "      TAUCETI_SOURCE_BUILD=1 set; running full incremental lake build..."
            lake build || echo "      [WARN] Partial source build for TauCeti."
          else
            echo "      Verifying TauCeti prebuilt cache with a fast single-module smoke import..."
            SAMPLE_TC_FILE="$(find TauCeti -maxdepth 4 -name '*.lean' 2>/dev/null | head -n 1 || true)"
            if [[ -n "$SAMPLE_TC_FILE" ]]; then
              SAMPLE_MOD="${SAMPLE_TC_FILE%.lean}"
              SAMPLE_MOD="${SAMPLE_MOD//\//.}"
              printf 'import %s\n' "$SAMPLE_MOD" | lake env lean -c /dev/null --stdin >/dev/null 2>&1 && \
                echo "      [OK] Verified instant offline TauCeti import: $SAMPLE_MOD" || \
                echo "      [INFO] Sample module check ($SAMPLE_MOD) needs cache or on-demand build; source files ready."
            fi
          fi
        fi
      )
      continue
    fi

    echo "    [Tier 1 SSD] Setting up & pre-building Lean vault: $repo"
    if [[ ! -d "$repo" ]]; then
      git clone --depth 1 "$url" "$repo" || { echo "!!! Clone failed: $url"; continue; }
    fi
    (
      cd "$repo"
      if [[ -f "lean-toolchain" ]]; then
        TC="$(cat lean-toolchain)"
        echo "      Installing pinned toolchain for $repo: $TC"
        elan toolchain install "$TC" || true
        lake exe cache get || lake exe get_cache || true
        lake build || echo "      [WARN] Partial build for $repo — inspect manually if needed."
      fi
    )
  done

  # Tier 2: 37 Specialized Domain Lean 4 Vaults (Cloned onto 12 TB HDD -> $LEAN_DOMAIN_VAULTS_HDD;
  # symlinked at $LEAN_ROOT/domain-vaults; indexed into Qdrant; optionally prebuilt if LEAN_BUILD_TIER2=1)
  cd "$LEAN_DOMAIN_VAULTS_HDD"
  TIER2_LEAN_REPOS=(
    # Cross-Field Roadmaps, Adversarial Review Rubrics & Millennium Statements
    "https://github.com/TauCetiProject/TauCetiRoadmap.git"
    "https://github.com/TauCetiProject/TauCetiReview.git"
    "https://github.com/lean-dojo/LeanMillenniumPrizeProblems.git"
    # Quantum Computing, Quantum Info, Classical Mechanics, Lattice QCD & Materials Science
    "https://github.com/Timeroot/Lean-QuantumInfo.git"
    "https://github.com/google-deepmind/formal-quantum-computation.git"
    "https://github.com/richardsondx/lean-classical-mechanics.git"
    "https://github.com/lluiseriksson/qcd-su3-gap-and-3d-monopole-crystal-lean4.git"
    "https://github.com/richardsondx/lean-materials.git"
    # Optimization, ML Theory & Control Theory
    "https://github.com/verified-optimization/CvxLean.git"
    "https://github.com/GasStationManager/ArtificialTheorems.git"
    "https://github.com/forgi86/control-theory-in-lean.git"
    # Stochastic Calculus, Probability & Information Theory
    "https://github.com/formal-applied-math/mathfinlib.git"
    "https://github.com/abhmul/weak-simplex-conjecture-lean.git"
    "https://github.com/teorth/pfr.git"
    "https://github.com/jzuiddam/GroupTheoreticShannonCapacity.git"
    "https://github.com/spectra-research/shannon-capacity-lean.git"
    # Symplectic, Categorical Differential, Algebraic & Real Algebraic Geometry + Differential Topology
    "https://github.com/FormalCommons/symplectic-geometry.git"
    "https://github.com/peabrainiac/lean-catdg.git"
    "https://github.com/leanprover-community/sphere-eversion.git"
    "https://github.com/YaelDillies/Toric.git"
    "https://github.com/a-dangelo/Lean-AG.git"
    "https://github.com/matematiflo/RealAlgebraicGeometry.git"
    "https://github.com/FormalCommons/plane-curves.git"
    # Higher Categories, Homotopy Hypothesis, Lean 4 HoTT, Knot Theory & Category Tactics
    "https://github.com/higher-category-formalization/synthetic-and-analytic-higher-categories.git"
    "https://github.com/cadamcat/homotopy-hypothesis-lean4.git"
    "https://github.com/forked-from-1kasper/ground_zero.git"
    "https://github.com/shua/leanknot.git"
    "https://github.com/fraware/lean-yo.git"
    # Real/Complex/Harmonic/Spectral/Numerical Analysis & Signal Processing
    "https://github.com/teorth/analysis.git"
    "https://github.com/SmaniaD/UnbalancedHaarWavelet.git"
    "https://github.com/TVSuchty/nyquist-lean4.git"
    "https://github.com/MColbrook/lean-spectral-regularisation.git"
    # Number Theory (PNT, 8D Sphere Packing, Langlands, Elliptic Curves) & Operator Algebra Audits
    "https://github.com/AlexKontorovich/PrimeNumberTheoremAnd.git"
    "https://github.com/thefundamentaltheor3m/Sphere-Packing-Lean.git"
    "https://github.com/tamnd/langlands-lean.git"
    "https://github.com/daira/CompElliptic.git"
    "https://github.com/Quantyra/connes-rigidity-lean.git"
  )

  for url in "${TIER2_LEAN_REPOS[@]}"; do
    repo="$(basename "$url" .git)"
    echo "    [Tier 2 HDD] Cloning Lean domain vault: $repo"
    if [[ ! -d "$repo" ]]; then
      git clone --depth 1 "$url" "$repo" || { echo "    [WARN] Clone failed: $url"; continue; }
    fi
    if [[ "$LEAN_BUILD_TIER2" -eq 1 && -f "$repo/lean-toolchain" ]]; then
      (
        cd "$repo"
        TC="$(cat lean-toolchain)"
        elan toolchain install "$TC" || true
        lake exe cache get || lake exe get_cache || true
        lake build || echo "      [WARN] Partial build for Tier-2 $repo"
      )
    fi
  done

  fi # end online Tier-1/Tier-2 Lean vault fallback

  # On-demand builder helper for any Tier-2 Lean vault (run while online before air-gap if you want .oleans cached)
  cat << EOF > "$SSD_ROOT/scripts/build-lean-vault.sh"
#!/usr/bin/env bash
set -euo pipefail
REPO_NAME="\${1:?Usage: \$0 <repo_name_under_domain-vaults> (e.g. CvxLean, symplectic-geometry, PrimeNumberTheoremAnd)}"
TARGET="$LEAN_DOMAIN_VAULTS_HDD/\$REPO_NAME"
if [[ ! -d "\$TARGET" ]]; then
  echo "!!! Vault not found at \$TARGET. Available Tier-2 vaults:"
  ls -1 "$LEAN_DOMAIN_VAULTS_HDD"
  exit 1
fi
cd "\$TARGET"
if [[ -f "lean-toolchain" ]]; then
  TC="\$(cat lean-toolchain)"
  echo ">>> Installing toolchain \$TC and fetching precompiled Mathlib cache for \$REPO_NAME..."
  elan toolchain install "\$TC"
fi
lake exe cache get || lake exe get_cache || true
lake build
echo ">>> Built \$REPO_NAME cleanly!"
EOF
  chmod +x "$SSD_ROOT/scripts/build-lean-vault.sh"

  # Bare git mirrors stored on the 12 TB HDD (symlinked at $LEAN_ROOT/git-mirrors)
  cd "$LEAN_GIT_MIRRORS"
  MIRRORS=(
    "https://github.com/leanprover-community/mathlib4.git"
    "https://github.com/leanprover-community/batteries.git"
    "https://github.com/leanprover-community/aesop.git"
    "https://github.com/leanprover-community/quote4.git"
    "https://github.com/leanprover-community/plausible.git"
    "https://github.com/leanprover-community/ProofWidgets4.git"
    "https://github.com/leanprover-community/repl.git"
    "https://github.com/leanprover-community/duper.git"
    "https://github.com/leanprover/cslib.git"
    "https://github.com/alerad/leancert.git"
    "https://github.com/ufmg-smite/lean-smt.git"
    "https://github.com/TauCetiProject/TauCeti.git"
    "https://github.com/TauCetiProject/TauCetiRoadmap.git"
    "https://github.com/TauCetiProject/TauCetiReview.git"
  )
  if [[ "$OFFLINE_ONLY" -ne 1 ]]; then
    for url in "${MIRRORS[@]}"; do
      name="$(basename "$url")"
      [[ -d "$name" ]] || git clone --mirror "$url" || true
    done
  fi

  cat << EOF > "$SSD_ROOT/scripts/new-offline-lean-project.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_project}"
mkdir -p "\$PROJ_DIR/.kilo" "\$PROJ_DIR/.kilocode" "\$PROJ_DIR/.vscode"
cp "$LEAN_ROOT/master-workspace/lean-toolchain" "\$PROJ_DIR/"
cp "$LEAN_ROOT/master-workspace/lakefile.toml" "\$PROJ_DIR/"
cp "$LEAN_ROOT/master-workspace/lake-manifest.json" "\$PROJ_DIR/"
cp -a --reflink=auto "$LEAN_ROOT/master-workspace/.lake" "\$PROJ_DIR/.lake"
[[ -f "$LEAN_ROOT/master-workspace/.kilocodemodes" ]] && cp "$LEAN_ROOT/master-workspace/.kilocodemodes" "\$PROJ_DIR/"
[[ -f "$LEAN_ROOT/master-workspace/AGENTS.md" ]] && cp "$LEAN_ROOT/master-workspace/AGENTS.md" "\$PROJ_DIR/"
if [[ -f "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$(readlink -f "\$PROJ_DIR")|g" "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" > "\$PROJ_DIR/.kilo/kilo.jsonc"
fi
if [[ -f "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$(readlink -f "\$PROJ_DIR")|g" "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" > "\$PROJ_DIR/.kilocode/mcp.json"
fi
if [[ -f "$LEAN_ROOT/master-workspace/.vscode/mcp.json" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$(readlink -f "\$PROJ_DIR")|g" "$LEAN_ROOT/master-workspace/.vscode/mcp.json" > "\$PROJ_DIR/.vscode/mcp.json"
fi
echo ">>> Created air-gapped Lean 4 project at \$PROJ_DIR with prebuilt Mathlib4 + Lean MCP configs!"
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-lean-project.sh"

  # Dedicated offline Tau Ceti downstream project scaffolder:
  # Pins TauCeti's exact lean-toolchain + local path dependency (WITHOUT a conflicting `require mathlib`),
  # links/copies prebuilt .lake/packages + wires lean-lsp-mcp & lean-explore-local for air-gapped proofs!
  cat << EOF > "$SSD_ROOT/scripts/new-offline-tauceti-project.sh"
#!/usr/bin/env bash
set -euo pipefail
PROJ_DIR="\${1:?Usage: \$0 /path/to/new_tauceti_project}"
TC_DIR="$LEAN_ROOT/libraries/TauCeti"

if [[ ! -d "\$TC_DIR" || ! -f "\$TC_DIR/lean-toolchain" ]]; then
  echo "!!! TauCeti vault not found at \$TC_DIR. Run Stage 11 (STAGE_LEAN_DOMAIN_VAULTS=1) first."
  exit 1
fi

mkdir -p "\$PROJ_DIR/OffGridTauCetiLab" "\$PROJ_DIR/.kilo" "\$PROJ_DIR/.kilocode" "\$PROJ_DIR/.vscode" "\$PROJ_DIR/.lake"
ABS_PROJ="\$(readlink -f "\$PROJ_DIR")"

cp "\$TC_DIR/lean-toolchain" "\$PROJ_DIR/"
[[ -f "\$TC_DIR/lake-manifest.json" ]] && cp "\$TC_DIR/lake-manifest.json" "\$PROJ_DIR/"
if [[ -d "\$TC_DIR/.lake/packages" ]]; then
  cp -a --reflink=auto "\$TC_DIR/.lake/packages" "\$PROJ_DIR/.lake/packages"
fi

# Note: Require TauCeti via local path ONLY -- do NOT add a separate 'require mathlib' (TauCeti pins its own Mathlib).
cat << 'LAKEEOF' > "\$PROJ_DIR/lakefile.toml"
name = "OffGridTauCetiLab"
version = "0.1.0"
defaultTargets = ["OffGridTauCetiLab"]

[[lean_lib]]
name = "OffGridTauCetiLab"

[[require]]
name = "TauCeti"
path = "$LEAN_ROOT/libraries/TauCeti"
LAKEEOF

cat << 'LEANEOF' > "\$PROJ_DIR/OffGridTauCetiLab.lean"
-- Import specific Tau Ceti modules on demand (do NOT import root TauCeti.lean):
-- Example:
-- import TauCeti.Analysis.Complex.Conformal.RiemannMapping.Existence
import Mathlib.Data.Nat.Basic

theorem tauceti_project_ready (a b : Nat) : a + b = b + a := Nat.add_comm a b
LEANEOF

[[ -f "$LEAN_ROOT/master-workspace/.kilocodemodes" ]] && cp "$LEAN_ROOT/master-workspace/.kilocodemodes" "\$PROJ_DIR/"
[[ -f "$LEAN_ROOT/master-workspace/AGENTS.md" ]] && cp "$LEAN_ROOT/master-workspace/AGENTS.md" "\$PROJ_DIR/"
if [[ -f "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$ABS_PROJ|g" "$LEAN_ROOT/master-workspace/.kilo/kilo.jsonc" > "\$PROJ_DIR/.kilo/kilo.jsonc"
fi
if [[ -f "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$ABS_PROJ|g" "$LEAN_ROOT/master-workspace/.kilocode/mcp.json" > "\$PROJ_DIR/.kilocode/mcp.json"
fi
if [[ -f "$LEAN_ROOT/master-workspace/.vscode/mcp.json" ]]; then
  sed "s|$LEAN_ROOT/master-workspace|\$ABS_PROJ|g" "$LEAN_ROOT/master-workspace/.vscode/mcp.json" > "\$PROJ_DIR/.vscode/mcp.json"
fi

echo ">>> Created air-gapped Tau Ceti Lean 4 project at \$ABS_PROJ"
echo ">>> Toolchain: \$(cat "\$PROJ_DIR/lean-toolchain")"
echo ">>> Open in VS Code / Kilo Code (lean-prover mode) and import specific TauCeti.<Area>.<Module> files directly."
echo ">>> Reference specs & adversarial review rubrics:"
echo "    Roadmap: $LEAN_DOMAIN_VAULTS_HDD/TauCetiRoadmap"
echo "    Review : $LEAN_DOMAIN_VAULTS_HDD/TauCetiReview"
EOF
  chmod +x "$SSD_ROOT/scripts/new-offline-tauceti-project.sh"
fi

