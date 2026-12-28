# Contributing to Off-Grid Post-LLM Research Lab

Contributions are welcome — especially new GPU backend profiles, reproducible ML/DL labs, Lean 4 formalization labs, dataset recipes, and audit checks.

## Before Opening a Pull Request

1. **Run the repository static & functional auditor:**
   ```bash
   python3 audits/audit_provisioner.py
   ```
2. **Run the 12-Lab smoke test suite:**
   ```bash
   ./labs/run_all_smoke_tests.sh
   ```
   *(If Lean 4 + Mathlib4 are installed locally, also pass `--compile-lean`.)*
3. **Preserve Air-Gap Guarantees:**
   - Every runtime script and MCP server must operate with zero outbound internet calls once provisioned.
   - All bulk download stages must remain resumable (SQLite WAL checkpoints or skip-if-exists) and respect both `dual-drive` and `single-disk` storage profiles.
   - All GPU code paths must respect `$GPU_VENDOR` (`amd`, `nvidia`, `cpu`), `$PYTORCH_WHEEL_INDEX`, and `$GPU_VISIBLE_VAR`.
4. **Never commit credentials, model weights, or copyrighted material.**
