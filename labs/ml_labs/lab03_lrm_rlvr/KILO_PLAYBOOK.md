# Kilo Code Playbook — Lab 03 (LRM Post-Training: GRPO vs DAPO RLVR)

1. **Run Reference Solution:**
   ```bash
   conda activate lab-lrm-rl
   python src/solution.py --smoke
   python src/solution.py
   ```
2. **Mode 1 (`theorist`) — Read DAPO & DeepSeekMath Equations:**
   > "Call `search_papers('DAPO clip-higher dynamic sampling token-level policy gradient')` and verify our DAPO loss in `src/solution.py` matches the paper's equations."
3. **Mode 2 (`lab-runner`) — Scale to Real Local Datasets (`s1K` / `DAPO-Math-17k` / `GSM-Symbolic`):**
   > "Using `/srv/lab/library/repos/open-r1` and `/srv/lab/datasets/04b_lrm_rlvr/DAPO-Math-17k`, wire `eval/immutable_eval.py::verify_symbolic_answer` into a real TRL `GRPOTrainer` run on a small local Hugging Face model in `lab-lrm-rl`."
