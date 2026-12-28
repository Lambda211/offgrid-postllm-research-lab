# Kilo Code Playbook — Lab 06 Capstone (Full ICLR/NeurIPS Repro + Lean 4 + Audit)

1. **Run Empirical Solution + Compile Offline LaTeX Report:**
   ```bash
   conda activate lab-rocm-torch
   python src/solution.py --smoke
   python src/solution.py
   (cd paper && pdflatex -interaction=nonstopmode repro_report.tex)
   ```
2. **Verify the Formal Lean 4 Proof Offline (`lean-prover` mode):**
   ```bash
   (cd /srv/lab/lean/master-workspace && lake env lean /srv/lab/workspace/lab06_capstone_audit_lean/lean/LipschitzContractivity.lean)
   ```
   > Prompt in `lean-prover` mode: "Extend `LipschitzContractivity.lean` to prove the exact bound when each block has step size $\alpha > 0$: $x \mapsto x + \alpha f(x)$ has Lipschitz constant $(1 + \alpha K)^n$, and verify `#print axioms residual_stack_lipschitz` contains no `sorryAx`."
3. **Full Conference Paper Swap (`theorist` -> `lab-runner` -> `adversarial-reviewer`):**
   > "Call `search_conferences('spectral normalization Lipschitz residual', year_min=2023)`, read the top paper PDF via `read_paper_pdf`, and replace our concentric-rings benchmark with its exact dataset and Table 1 baseline."
