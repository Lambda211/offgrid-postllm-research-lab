# Blueprint Dependency Plan: Perturbation Stability of Contractive Operator Orbits

| Order | Node ID | Kind | Lean Symbol | Dependencies | Status |
| :---: | :--- | :--- | :--- | :--- | :--- |
| 1 | `def:perturbed_orbit` | definition | `PerturbedContraction` | *(leaf)* | proved |
| 2 | `def:witness` | definition | `dampedPerturbedWitness` | def:perturbed_orbit | proved |
| 3 | `lem:one_step_error` | lemma | `one_step_perturbation_bound` | def:perturbed_orbit | proved |
| 4 | `lem:iter_inductive` | lemma | `perturbed_orbit_closed_form` | lem:one_step_error | proved |
| 5 | `thm:shadowing_bound` | theorem | `perturbed_orbit_stability` | lem:iter_inductive | proved |
