package toolpathkit.motion;

import motionkit.kinematics.KinematicsSolver;
import motionkit.robot.KinematicReplaySample;
import nativekit.sim.SimulationFidelity;
import spatialkit.Vec3;
import std.Int64;
import toolpathkit.path.Provenance;

/** Same deposition model, fed from the compiler's solver and exact planned
 * filament state. Reports geometry, never measured nozzle error or heater state. */
class KinematicDeposition {
  public final fidelity:SimulationFidelity = SimulationFidelity.Kinematic;
  final stock:PrintingStock;
  final solver:KinematicsSolver;
  final extruder:Int;
  final gearRadius:Float;

  public function new(stock:PrintingStock, solver:KinematicsSolver, extruder:Int, gearRadius:Float) {
    if (extruder < 0 || extruder >= solver.jointCount() || !Math.isFinite(gearRadius) || gearRadius <= 0)
      throw "Invalid kinematic deposition binding";
    this.stock = stock;
    this.solver = solver;
    this.extruder = extruder;
    this.gearRadius = gearRadius;
  }

  public function follow(sample:KinematicReplaySample, height:Float, provenance:Provenance):Void {
    var q = sample.state.positions;
    if (q.length != solver.jointCount()) throw "Kinematic deposition joint count mismatch";
    var pose = solver.forward(q);
    stock.follow(new Vec3(pose.x, pose.y, pose.z),
      q[extruder] * gearRadius,
      height,
      Int64.toFloat(sample.elapsedNs) * 1e-9,
      sample.opIndex,
      provenance);
  }
}
