# Kilo Code Playbook — Lab 01 (MQAR Sequence Probing)

1. **Run the Reference Solution Immediately:**
   ```bash
   conda activate lab-rocm-torch
   python src/solution.py --smoke    # 3s verification
   python src/solution.py            # Full 3-seed R9700 run
   ```
2. **Mode 1 (`theorist`) — Extract the Paper's Exact Claim:**
   > "Use `search_conferences` for Zoology associative recall and `search_papers` for Mamba-2 SSD. Explain theoretically why fixed-size recurrent state $h_t \in \mathbb{R}^d$ hits an information-theoretic bottleneck when `num_kv_pairs` scales past $d$."
3. **Mode 2 (`lab-runner`) — Extend to a Full Scaling Grid:**
   > "Without editing `eval/immutable_eval.py`, add a sweep over `seq_len in [64, 128, 256]` and `d_model in [32, 64, 128]` into `src/sweep_mqar.py` and log every run to MLflow."
4. **Mode 3 (`adversarial-reviewer`) — Audit the Solution:**
   > "Audit `src/solution.py` and `eval/immutable_eval.py` for: (a) train/val KV-pair leakage, (b) unfair parameter advantage between `attention` and `diag_ssm`, and (c) whether learning-rate tuning changes the ordering."
