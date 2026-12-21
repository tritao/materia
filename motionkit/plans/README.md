# Motion stack plans

| File | What it is |
| --- | --- |
| `../IMPLEMENTATION_PLAN.md` | Completed foundation (P1–P11): native polynomial trajectories, validation, Ruckig, runtime execution sessions, native HOLD/RESUME/ABORT, plans over serial and robotd, model transmissions. Its decisions D1–D4 and ground rules still apply. |
| `ONLINE_MOTION.md` | Ruckig for free/reactive motion, TOPP-RA/TR3 for path stops, and jerk-constrained path timing as research; independent of simulation fidelity and pellet work. |
| `SIMPLIFICATION.md` | Removing the parallel generations left by earlier plans (S0–S5): J5 landing gates, one path-planning route, one way to move a machine, one path-timing abstraction and limits type, the `path.cpp` split, package and kinematics boundaries. Starts after jerk-timing lands. |
| `API_INVENTORY.md` | Current C API call-site inventory and proposed disposition for each exported MotionKit function, keyed to the simplification phases. |
| `CONTRACTS.md` | **Start here.** Shared contracts C1–C5 used by more than one lane, cross-lane rules, and §P0: the one session that lands the shared types before the lanes start. |
| `LANE_A_VIRTUAL_DEVICE.md` | RKD6 scheduled device protocol, virtual MCU, clock sync, device-side stop, step generation, SimKit loop, transmissions end to end, then retiring RKD5 in favour of a minimal RKD6 profile (A9). |
| `LANE_B_ARM_PROCESS.md` | Arm toolpaths as validated plans, path-synchronized process events, `ManipulatorMotion`, wall finishing and excavator migration, ProcessKit. |
| `LANE_C_PLANNING.md` | Native path trajectories and TOPP-RA timing, corner blending, OPW IK, configuration selection, CncKit, virtual CNC end to end. Its OPW IK (C4) and configuration selection (C5) are superseded by `PROCESS_PATH_PLANNING.md`. |
| `LANE_D_REDUNDANCY_SERVO.md` | Mink-shaped QP differential IK (ProxQP), 7-axis redundancy, live Cartesian servoing through the execution session, coordinated external axes: done (D1–D3, D5, D6). Its collision-avoidance limits (D4) are CL5 of the collision plan. |
| `PROCESS_PATH_PLANNING.md` | Process paths (welds, surface passes, handling, arm + track or positioner) planned as one ladder graph over analytic IK branches, external-axis and free-roll lattices, then refined; lazy collision; timed once. The default planner for every non-swivel arm group; replaces the numeric beam search (kept for 7-axis swivel arms) and the weld planner's generate-and-test. |
| `../../collisionkit/plans/COLLISION.md` | Collision world on coal, path validation, avoidance rows, collision-aware path search, and free-space planning (RRT-Connect, with OMPL as the reference). |

**Order:** §P0, merged to `main`, then Lanes A, B and C in parallel, each in
its own worktree.

**Cross-lane dependencies:**
- Lane A's A8 needs Lane B's B2.
- Lane B's B8 needs Lane C's C2.
- Lane C's C7 uses Lane A's A6 when it is available.

Everything is virtual: no hardware is required.
