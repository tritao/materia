package toolpathkit.motion;

import motionkit.robot.WireAxisKinematics;
import toolpathkit.foam.HotWireMaterial;
import toolpathkit.foam.WireKerf;
import toolpathkit.foam.WireKerf.WireKerfRange;
import toolpathkit.foam.WireKerf.WireKerfSample;

struct WireStationKerf {
  public final springId:String;
  public final a:WireKerfSample;
  public final b:WireKerfSample;
  public final span:WireKerfRange;
  public final withinEnvelope:Bool;
}

/** Adapt an actual physical joint state to the shared kerf law. Accepts
    ExecutionPlan.evaluate state or simulated joints; never substitutes
    authored feed for velocity. Every installed wire uses its real guide
    offsets and its own effective cutting power per length. Results are
    point queries, not a continuous trajectory/thermal certificate.
    materialPlanes selects two machine-Y stock faces independently of the
    solver's task stations (which can be the guides in controller G-code).
    Without it, queries use the solver's declared station planes. */
class WireMotionKerf {
  public static function at(positions:Array<Float>, velocities:Array<Float>, solver:WireAxisKinematics,
      binding:WireBinding, material:HotWireMaterial, powerPerLength:Array<Float>,
      ?materialPlanes:Array<Float>):Array<WireStationKerf> {
    if (solver == null || binding == null || binding.process == null || velocities == null
      || velocities.length != solver.jointCount()) {
      throw "Motion kerf needs physical joint state, installed wire axes and a process envelope";
    }
    for (value in velocities) {
      if (!Math.isFinite(value)) throw "Wire joint velocities must be finite";
    }
    var q = solver.logical(positions),
      rates = [for (axis in solver.axes) velocities[axis.jointIndices[0]] / axis.jointScale(0)];
    var wires = WireTrajectoryChecks.installedWires(binding);
    if (powerPerLength == null || powerPerLength.length != wires.length)
      throw "Motion kerf needs one effective cutting power per installed wire";
    var process = binding.process;
    if (process == null) throw "Motion kerf needs its process envelope";
    var explicitPlanes = false, planeA = 0.0, planeB = 0.0;
    if (materialPlanes != null) {
      if (materialPlanes.length != 2 || !Math.isFinite(materialPlanes[0]) || !Math.isFinite(materialPlanes[1])
        || materialPlanes[0] == materialPlanes[1]) {
        throw "Motion kerf needs two distinct finite material planes";
      }
      explicitPlanes = true;
      planeA = materialPlanes[0];
      planeB = materialPlanes[1];
    }
    return [for (i in 0...wires.length) {
      var wire = wires[i], guides = wire.guides(q);
      var motion = new WireKerf(guides.left.concat(guides.right), [rates[0], 0, rates[1], rates[2], 0, rates[3]],
        [0, 1, 0]);
      var from = ((explicitPlanes ? planeA : wire.stationA) - wire.left.plane) / (wire.right.plane - wire.left.plane);
      var to = ((explicitPlanes ? planeB : wire.stationB) - wire.left.plane) / (wire.right.plane - wire.left.plane);
      var a = motion.at(from, material, powerPerLength[i], process.wireDiameter);
      var b = motion.at(to, material, powerPerLength[i], process.wireDiameter);
      var span = motion.range(Math.min(from, to), Math.max(from, to), material, powerPerLength[i],
        process.wireDiameter);
      new WireStationKerf(springId: wire.springId, a:, b:, span:,
        withinEnvelope: span.maxKerf <= process.maxKerf + 1e-12);
    }];
  }
}
