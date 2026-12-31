package materia.machine.process.printing;

import materia.motion.kinematics.KinematicsSolver;
import materia.motion.robot.KinematicReplaySample;
import materia.sim.SimulationFidelity;
import materia.spatial.Vec3;
import materia.toolpath.path.Provenance;
import std.Int64;

/** Same deposition model, fed from the compiler's solver and exact planned
 * filament state. Reports geometry, never measured nozzle error or heater state. */
class KinematicDeposition {
  public final fidelity:SimulationFidelity = SimulationFidelity.Kinematic;

  public function new(final stock:PrintingStock, final solver:KinematicsSolver, final extruder:Int,
      final gearRadius:Float) {
    if (extruder < 0 || extruder >= solver.jointCount() || !Math.isFinite(gearRadius) || gearRadius <= 0)
      throw "Invalid kinematic deposition binding";
  }

  public function follow(sample:KinematicReplaySample, height:Float, provenance:Provenance):Void {
    final q = sample.state.positions;
    if (q.length != solver.jointCount()) throw "Kinematic deposition joint count mismatch";
    final pose = solver.forward(q);
    stock.follow(Vec3(pose.x, pose.y, pose.z),
      q[extruder] * gearRadius,
      height,
      Int64.toFloat(sample.elapsedNs) * 1e-9,
      sample.opIndex,
      provenance);
  }
}
