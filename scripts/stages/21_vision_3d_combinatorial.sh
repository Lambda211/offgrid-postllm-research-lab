#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${_OFFGRID_COMMON_LOADED:-}" ]]; then
  _STAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck source=../lib/common.sh
  source "$_STAGE_DIR/../lib/common.sh"
  offgrid_init "$@"
fi

# ==============================================================================
# STAGE 21: FULL 2D VISION, 3D MESHES/CAD/SCENES, COMBINATORIAL GEOMETRY & GRAPHS
#   Stored strictly on 12 TB HDD ($DATASETS_DIR/12_vision_3d_geom_graphs)
#   All downloads are resumable per-file via hf download / git clone.
#   Tip: Export HF_TOKEN to also unlock gated ImageNet-1K (~150 GB) & ShapeNetCore (~40 GB).
# ==============================================================================
if [[ "$STAGE_VISION_3D_COMBINATORIAL" -eq 1 ]]; then
  echo ">>> [Stage 21/21] Downloading Full 2D Vision, 3D Geometry/CAD, Combinatorial Polytopes & Graph Structures -> 12 TB HDD..."
  # shellcheck disable=SC1091
  source "$SSD_ROOT/envs/ml-core/bin/activate"
  export HF_HUB_ENABLE_HF_TRANSFER=1
  export HF_XET_HIGH_PERFORMANCE=1
  export TMPDIR="$BULK_TMPDIR"

  V3D_DIR="$DATASETS_DIR/12_vision_3d_geom_graphs"

  # --- 21A. 2D Images, Camera Geometry, 2D Vector/CAD Sketches & Visual Geometry VQA ---
  if [[ "$STAGE_21A_2D_VISION" -eq 1 ]]; then
    echo "    [Stage 21A] Downloading 2D Vision, Camera Geometry, 2D CAD Sketches & Visual Math/Geometry..."
    cd "$V3D_DIR/01_2d_vision_sketches"

    # Multi-object natural scenes (COCO Karpathy split, ~20-25 GB)
    hf download --repo-type dataset yerevann/coco-karpathy \
      --local-dir "$V3D_DIR/01_2d_vision_sketches/coco-karpathy" || true

    # 27,574 indoor/outdoor images with exact monocular camera parameters (roll, pitch, FoV, up/latitude fields)
    hf download --repo-type dataset KangLiao/ADE20K-Camera \
      --local-dir "$V3D_DIR/01_2d_vision_sketches/ADE20K-Camera" || true

    # Visual Euclidean/plane geometry VQA & multimodal math diagrams (for NemoChonk Profile B vision)
    hf download --repo-type dataset hiyouga/geometry3k \
      --local-dir "$V3D_DIR/01_2d_vision_sketches/geometry3k" || true
    hf download --repo-type dataset AI4Math/MathVista \
      --local-dir "$V3D_DIR/01_2d_vision_sketches/MathVista" || true

    # 2D parametric CAD geometric constraint graphs (SketchGraphs repo + loader)
    [[ -d SketchGraphs ]] || git clone --depth 1 https://github.com/PrincetonLIPS/SketchGraphs.git || true

    # Gated: ImageNet-1K (~150 GB) — requires accepting license on HF & setting HF_TOKEN
    if [[ -n "$HF_TOKEN" ]]; then
      echo "    [Stage 21A] HF_TOKEN detected: downloading ILSVRC/imagenet-1k (~150 GB)..."
      hf download --repo-type dataset ILSVRC/imagenet-1k \
        --local-dir "$V3D_DIR/01_2d_vision_sketches/imagenet-1k" || true
    else
      echo "    [Stage 21A] Skipping gated ILSVRC/imagenet-1k (set HF_TOKEN after accepting license on HF to include)."
    fi
  else
    echo "    [Stage 21A] Skipped (STAGE_21A_2D_VISION=0)"
  fi

  # --- 21B. 3D Meshes, Exact CAD / B-Rep Programs & Calibrated 3D Scenes ---
  if [[ "$STAGE_21B_3D_MESHES_SCENES" -eq 1 ]]; then
    echo "    [Stage 21B] Downloading 3D Meshes (Thingi10K, GSO), CADBench, ShapeNetCore & ScanNet-Depth..."
    cd "$V3D_DIR/02_3d_meshes_cad_scenes"

    # Thingi10K: 10,000 real-world 3D-printing .stl meshes w/ topological quality annotations (~70.3 GB)
    hf download --repo-type dataset Thingi10K/Thingi10K \
      --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/Thingi10K" || true

    # Google Scanned Objects: 1,030 laser-scanned real objects in normalized .glb WebDataset shards (~12 GB)
    hf download --repo-type dataset hugging-3d/google-scanned-objects \
      --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/google-scanned-objects" || true

    # CADBench: 18,000 multimodal CAD program generation samples (DeepCAD/Fusion360/ABC/MCB/Objaverse, ~1.52 GB)
    hf download --repo-type dataset DeCoDELab/CADBench \
      --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/CADBench" || true

    # ScanNet-Depth-DA3-Aligned: ~1,468 indoor 3D scenes with scale-aligned float32 depth + camera poses (~80-150 GB)
    hf download --repo-type dataset KangLiao/ScanNet-Depth-DA3-Aligned \
      --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/ScanNet-Depth-DA3-Aligned" || true

    # Gated: ShapeNetCore (~35-40 GB) — requires accepting license on HF & setting HF_TOKEN
    if [[ -n "$HF_TOKEN" ]]; then
      echo "    [Stage 21B] HF_TOKEN detected: downloading ShapeNet/ShapeNetCore (~40 GB)..."
      hf download --repo-type dataset ShapeNet/ShapeNetCore \
        --local-dir "$V3D_DIR/02_3d_meshes_cad_scenes/ShapeNetCore" || true
    else
      echo "    [Stage 21B] Skipping gated ShapeNet/ShapeNetCore (set HF_TOKEN after accepting license on HF to include)."
    fi
  else
    echo "    [Stage 21B] Skipped (STAGE_21B_3D_MESHES_SCENES=0)"
  fi

  # --- 21C. Combinatorial & Mathematical Geometric Structures (Polytopes, 3-Spheres, Triangulations) ---
  if [[ "$STAGE_21C_COMBINATORIAL_GEOM" -eq 1 ]]; then
    echo "    [Stage 21C] Downloading 474M 4D Reflexive Polytopes (Kreuzer-Skarke) & Combinatorial Polytope/Sphere Data..."
    cd "$V3D_DIR/03_combinatorial_geometry"

    # Full Kreuzer-Skarke 4D reflexive lattice polytope database (474M rows in Parquet, queryable via DuckDB/CYTools)
    hf download --repo-type dataset calabi-yau-data/polytopes-4d \
      --local-dir "$V3D_DIR/03_combinatorial_geometry/polytopes-4d" || true

    # Complete classifications of combinatorial 3-spheres, 4-polytopes up to 9 vertices, and equiareal triangulations
    [[ -d polytope-data ]] || git clone --depth 1 https://github.com/mo271/polytope-data.git || true
  else
    echo "    [Stage 21C] Skipped (STAGE_21C_COMBINATORIAL_GEOM=0)"
  fi

  # --- 21D. Combinatorial & Geometric Graph Structures (OGB, TUDataset, 1-WL+ Expressivity) ---
  if [[ "$STAGE_21D_GRAPHS_TOPOLOGY" -eq 1 ]]; then
    echo "    [Stage 21D] Downloading Graph Structure Suites (OGB, graphs-datasets/TUDataset, BREC Expressivity)..."
    cd "$V3D_DIR/04_graph_structures"

    # Open Graph Benchmark (OGB) graph-level molecular, protein & AST code-graph benchmarks
    for ogb_ds in ogbg-molhiv ogbg-molpcba ogbg-ppa ogbg-code2; do
      hf download --repo-type dataset "OGB/${ogb_ds}" \
        --local-dir "$V3D_DIR/04_graph_structures/OGB/${ogb_ds}" || true
    done

    # Canonical combinatorial, structural, 2D superpixel & 3D molecular graph datasets (CSL, ZINC, PROTEINS, etc.)
    for g_ds in ZINC CSL MUTAG PROTEINS IMDB-BINARY AIDS AQSOL MNIST CIFAR10 reddit_threads twitch_egos; do
      hf download --repo-type dataset "graphs-datasets/${g_ds}" \
        --local-dir "$V3D_DIR/04_graph_structures/graphs-datasets/${g_ds}" || true
    done

    # BREC: 400 pairs of non-isomorphic graphs for testing GNN expressivity beyond 1-WL (regular, strongly regular, 4-vertex, CFI)
    [[ -d BREC ]] || git clone --depth 1 https://github.com/GraphPKU/BREC.git || true
  else
    echo "    [Stage 21D] Skipped (STAGE_21D_GRAPHS_TOPOLOGY=0)"
  fi

  deactivate
fi

