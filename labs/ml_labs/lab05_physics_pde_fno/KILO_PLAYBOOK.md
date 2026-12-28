# Kilo Code Playbook — Lab 05 (Scientific ML: The Well PDEs & OGBench)

1. **Run Reference Solution:**
   ```bash
   conda activate lab-rocm-torch
   python src/solution.py --smoke
   python src/solution.py
   ```
2. **Mode 1 (`lab-runner`) — Swap In Real `The Well` HDF5 Shards:**
   > "Replace `simulate_gray_scott_batch` with `the_well.data.WellDataset` pointing to `/srv/lab/datasets/08_science_graphs/the_well/gray_scott_reaction_diffusion`, keeping `eval/immutable_eval.py::evaluate_rollout_vrmse` locked. Inspect the HDF5 fields in VS Code using the `H5Web` extension."
3. **Mode 2 (`theorist`) — Add Spectral Energy Conservation Diagnostics:**
   > "Add radially averaged power-spectral error $E(k)$ across rollout steps $t=1\dots 10$ to diagnose high-frequency dissipation in FNO2d vs. Local CNN."
