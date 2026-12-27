# SimKit follow-ups

- An object held by a robot link (`nksim_session_hold_object` with a link
  body as carrier) follows the link's state from the previous tick, so it
  trails a fast-moving gripper by one tick. Actor parts don't lag: their pose
  for the tick is known before the step. Driving held objects from the link
  pose the step will produce needs the carrier's pose inside the host step.
- **1D physical plant networks (DAE / co-simulation):** unify Materia's
  one-off pneumatic/hydraulic, thermal, and power-bus simulators
  (`SimulatedFluidSupplies`, `VirtualHeaters`, `BatterySimulator`, and offline
  drive studies) into a small deterministic `SimSession` participant backed by
  a permissive C/WASM solver (SUNDIALS `IDA`/`CVODE` + Eigen), with optional
  FMI 2.0/3.0 co-simulation for external OpenModelica/vendor models. See
  [plans/PLANT_NETWORKS.md](plans/PLANT_NETWORKS.md).
