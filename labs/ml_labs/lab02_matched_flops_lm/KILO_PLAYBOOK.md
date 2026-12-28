# Kilo Code Playbook — Lab 02 (Matched-FLOPs Pretraining & ROCm Kernel Audit)

1. **Stage TinyStories onto Fast SSD Scratch & Run Reference Solution:**
   ```bash
   /srv/lab/scripts/stage-dataset-to-ssd.sh 01_proto/TinyStories
   conda activate lab-rocm-torch
   python src/solution.py --smoke
   python src/solution.py --d-model 256 --n-layers 6 --steps 1000
   ```
2. **Mode 1 (`kernel-smith`) — Replace `CustomRMSNorm` with a Fused Triton / HIP Kernel:**
   > "Write a fused Triton RMSNorm forward+backward kernel targeting AMD RDNA 4 (`gfx1201`) in `src/triton_rmsnorm.py`. Verify it passes `eval/immutable_eval.py::verify_rmsnorm_against_fp64` and benchmark latency vs. PyTorch eager on batch=(32, 512, 1024)."
3. **Mode 2 (`lab-runner`) — Scale Up on Dual R9700s (DDP):**
   > "Adapt `src/solution.py` to `torchrun --nproc_per_node=2` on `01_proto/fineweb-edu-10BT` and save checkpoints strictly to `/mnt/lab-hdd/lab-data/archives/checkpoints/lab02/`."
