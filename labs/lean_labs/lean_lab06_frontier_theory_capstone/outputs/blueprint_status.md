# Blueprint Dependency Plan: Contractive Metric-Variational Operator Flows (Novel Theory Template)

| Order | Node ID | Kind | Lean Symbol | Dependencies | Status |
| :---: | :--- | :--- | :--- | :--- | :--- |
| 1 | `cex:sharp_k_eq_1` | counterexample | `nonexpansive_no_fixed_point_cex` | *(leaf)* | proved |
| 2 | `def:flow` | definition | `VariationalFlow` | *(leaf)* | proved |
| 3 | `def:witness` | definition | `quadraticDampedFlow` | def:flow | proved |
| 4 | `lem:energy_drop` | lemma | `iterate_energy_decay` | def:flow | proved |
| 5 | `lem:step_contract` | lemma | `iterate_dist_decay` | def:flow | proved |
| 6 | `thm:uniqueness` | theorem | `global_fixed_point_uniqueness` | def:flow | proved |
| 7 | `lem:cauchy_step` | lemma | `consecutive_step_decay` | lem:step_contract | proved |
| 8 | `thm:main_convergence` | theorem | `variational_flow_stability_theorem` | lem:step_contract, lem:energy_drop, thm:uniqueness | proved |
