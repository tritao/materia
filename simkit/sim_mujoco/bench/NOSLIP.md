# Fixed-state NoSlip comparison

`nativekit_sim_mujoco_noslip_probe` emits JSONL for 576 configurations and,
by default, 16 fixed states each. It exercises dense/sparse Jacobians,
pyramidal/elliptic six-dimensional contacts, free-joint friction, Newton/CG/PGS,
Euler/RK4/implicitfast/discrete, NoSlip 0/1/8, exact/approximate diagonals and
islands enabled/disabled. Every solve starts from explicitly assigned state
with warm starting disabled. It does not integrate trajectories.

Build the explicit target in two isolated SimKit build directories, using
`NK_MUJOCO_SOURCE_DIR` to select the engine checkout. Run:

```sh
REFERENCE_BUILD/sim_mujoco/nativekit_sim_mujoco_noslip_probe > reference.jsonl
CANDIDATE_BUILD/sim_mujoco/nativekit_sim_mujoco_noslip_probe > candidate.jsonl
python3 simkit/sim_mujoco/bench/compare_noslip.py reference.jsonl candidate.jsonl
```

The optional probe argument selects 1–256 states per configuration; pass the
same `--states` value to the comparator. The comparator requires the complete
matrix, identical inputs and constraint structure, finite outputs, and the
expected matrix allocations. Its default numerical gate is
`abs(a-b) <= 1e-9 + 1e-9 * max(abs(a),abs(b))`. Failed comparisons exit nonzero.
This is a diagnostic tolerance, not a physical fastening qualification.

## Isolated engine experiment

The original pinned engine is `b8f6aa6db35cc29358c801a9a17c3053bc970e63`.
Both original probe runs fail after 4,640 records with a sparse-Y row-count
mismatch on free-joint friction with exact diagonals. Allocation uses mass-row
patterns, whereas filling follows kinematic parents; simplified free-body
mass rows can differ from those chains. A common experimental correction fills
from the same mass patterns and checks capacity before writing. Both corrected
builds must use that correction before comparing the NoSlip optimization.

The candidate additionally enables `MUJOCO_FACTORIZED_NOSLIP`. It maintains
`g = Y' f` and evaluates NoSlip residuals and small contact blocks directly from
`Y = J M^-1/2`, avoiding the full constraint-space Gram matrix. The existing
force updates, friction law and cost checks remain. PGS retains its original
matrix path. The flag defaults off in the experimental engine; it is not a
production Materia option and the repository's engine pin is unchanged.

The first corrected comparison completes all 9,216 states but **fails the
strict numerical gate for 12 scalar values**. Maximum absolute differences:

| Output | Maximum difference |
|---|---:|
| Acceleration | 3.2572244e-6 |
| Generalized constraint force | 1.7033282e-9 |
| Constraint-row force | 3.0304716e-9 |

The largest acceleration difference occurs in sparse elliptic Newton,
NoSlip 8, approximate diagonals, sample 14. The reference sparse/dense results
differ by 3.2572271e-6 there; the candidate sparse/dense results differ by
2.9e-12. This is evidence of sensitivity in the original sparse arithmetic,
not permission to suppress failed comparisons. Keep the raw differences and
assess solver behavior before production adoption.

Fixed-state agreement alone does not establish integrated stability, thread
retention, lifecycle correctness, full-cabinet acceptance or useful runtime.
Those remain separate gates.
