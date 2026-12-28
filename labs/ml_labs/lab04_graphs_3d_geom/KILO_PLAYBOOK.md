# Kilo Code Playbook — Lab 04 (Combinatorial Graphs & 3D Geometry)

1. **Run Reference Solution:**
   ```bash
   conda activate lab-post-llm
   python src/solution.py --smoke
   python src/solution.py
   ```
2. **Mode 1 (`theorist`) — Extend to BREC (400 Non-Isomorphic Pairs) & Kreuzer-Skarke 4D Polytopes:**
   > "Query `duckdb-datasets` over `/mnt/lab-hdd/lab-data/datasets/12_vision_3d_geom_graphs/03_combinatorial_geometry/polytopes-4d/*.parquet` to sample 1,000 reflexive 4D polytopes by Hodge numbers $(h^{1,1}, h^{2,1})$, and design a GNN predicting Hodge numbers from vertex incidence graphs."
3. **Mode 2 (`lab-runner`) — Run Gauss-Bonnet & GUDHI Persistence over Real `Thingi10K` `.stl` Meshes:**
   > "Load 200 meshes from `/srv/lab/datasets/12_vision_3d_geom_graphs/02_3d_meshes_cad_scenes/Thingi10K` with `trimesh`, run `verify_discrete_gauss_bonnet`, and visualize outliers in a Three.js app via `/srv/lab/scripts/new-offline-threejs-lab.sh`."
