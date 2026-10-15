# Cabinet integration with the shared screwdriver

Preparation while the screwdriver branch rebases and validates. This is an
integration plan, not an implemented adapter or qualification result. The
comparison used screwdriver commit `9bae25674` and cabinet commit `602d47192`;
recheck the merged implementation before changing APIs.

## Ownership

Reuse ProcessKit's screwdriver execution, device ownership, feeding, pickup,
entry search, recovery and identified attempt reports. Keep cabinet operation
dependencies and assembly evidence in MachineKit. Keep the engaged-fastener
native fixture as an isolated physics regression.

The cabinet `FasteningMonitor` currently combines a velocity request with
acceptance. Do not run it alongside the shared runner as a second actuator
owner. Extract or adapt its useful acceptance checks into the shared process
layer after reviewing the merged qualification logic. Recipe replay must use
the same acceptance rules as execution. Retire overlapping cabinet logic only
after equivalent regression coverage passes.

## Measurement mapping to resolve

| Cabinet observation | Shared screwdriver integration requirement |
| --- | --- |
| Fastener identity | Bind the actual installed occurrence from the attempt report to the cabinet connection. A replacement screw keeps its own identity. |
| Time and source clock | Preserve acquisition timestamps and clock provenance; validate freshness at receipt, and ordering/gaps during replay. Replay alone cannot establish live receipt freshness. |
| Unwrapped angle and angular speed | Confirm units, sign, reference and reset behavior for every acquisition and re-engagement. |
| Screw advance and axial speed | Measure screw motion relative to its threaded member. Tool feed stroke includes compliance and robot motion and cannot be substituted directly. |
| Torque | Preserve whether it is actuator torque, measured spindle torque or a process-model output. Compare like quantities against authored limits. |
| Clamp force | The existing seven-channel screwdriver contract has no clamp channel. Fixture head-contact force is available in simulation; hardware needs an appropriate measurement or a separately qualified acceptance method. Do not infer measured clamp from torque alone. |
| Drive stopped | Require measured rest and acknowledgement from the existing owner; sending zero or closing a connection does not establish physical stop. |

Unavailable measurements remain unavailable. Do not fill them with zero,
nominal values or the controller's OK result to satisfy cabinet evidence.
Hardware torque/angle acceptance and simulation clamp validation may require
different explicitly declared evidence requirements.

## Integration sequence after the merge

1. Bring the tested main changes into the cabinet branch and resolve scene,
   runtime and recipe compatibility. Preserve the existing placement evidence;
   rerun affected placement checks against the integrated runtime.
2. Map cabinet screw, threaded support, head-seat and approach frames into the
   shared CAD fastening model. Author cabinet-specific tool access and joint
   policies; the reference fixture's values are not cabinet specifications.
3. Execute one controller screw through the shared presenter/pickup, approach,
   entry, rundown, tightening, stop and release sequence. Record actual identity
   and measured observations with their provenance.
4. Add the independent acceptance checks and bridge the accepted report into
   the cabinet recipe. Keep the recipe gate closed for missing requirements.
5. Execute both controller screws after qualified placement. Check the module
   remains seated after tool withdrawal and invalidate dependent assembly
   records if either fastening needs rework.

## Validation gates

- Preserve the shared screwdriver's recovery and staged-tightening regressions.
- Port the cabinet fixture's nominal, missing, stripped, early-jam, wrong-lead,
  interrupted-drive, overload and cancellation cases without relaxing gates.
- Retain stale/changed-clock/wrong-identity rejection, uninterrupted settling
  intervals, clamp-loss-after-stop rejection and detached evidence snapshots.
- Exercise compliant feed with tool stroke differing from actual screw advance.
- Exercise replacement identity: accept the installed reserve against the right
  connection and refuse reuse of its trace for a different connection.
- Prove the cabinet operation cannot complete from a bare OK flag, incomplete
  stop/retention evidence or a fixture trace for an unrelated screw.

The screwdriver simulation already provides physical helical rundown. Its
seating handoff to a process model is the candidate improvement point for our
head-contact/thread-friction experiment. Replacing that handoff requires live
whole-tool comparison, stable stop/retention and recovery checks; the standalone
fixture is insufficient evidence. Neither model establishes geometric
cross-thread behavior or calibrated hardware preload.
