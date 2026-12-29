import materia.process.WeldCorner.WristLimits;
import materia.process.WeldPassPath;
import materia.process.WeldRunPlanner;
import materia.process.skill.WeldPlan;
import materia.process.skill.WeldPlan.WeldSegment;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class WeldRunTests {
  static var assertions = 0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function rejected(action:() -> Void):Bool {
    try action() catch (_:Exception) return true;
    return false;
  }

  public static function main():Void {
    var calls = 0;
    final initial = [0.0];
    final whole = WeldRunPlanner.partition(4, initial, (from, to, q) -> {
      calls++;
      return [4.0];
    });
    check(whole.length == 1 && whole[0].from == 0 && whole[0].to == 4 && calls == 1,
      "A checked continuous run stays whole with one ignition");
    final split = WeldRunPlanner.partition(4, initial, (from, to, q) -> {
      check(q[0] == from, "Each successor receives the checked preceding exit posture");
      if (to - from > 2) throw "Joined full pose is not reachable";
      return [to * 1.0];
    });
    check(split.length == 2 && split[0].to == 2 && split[1].from == 2 && split[1].to == 4,
      "A rejected join retains every seam with the fewest checked ignitions");
    final backtracked = WeldRunPlanner.partition(4, initial, (from, to, q) -> {
      if (from == 0 && to == 4) throw "No continuous route";
      if (from == 3) throw "Longest prefix leaves an unreachable successor";
      return [to * 1.0];
    });
    check(backtracked.length == 2 && backtracked[0].to == 2,
      "The search backtracks rather than accepting an unchecked greedy handoff");
    check(initial[0] == 0.0, "Planning does not replace the observed initial posture");
    check(rejected(() -> {
      WeldRunPlanner.partition(3, initial, (from, to, q) -> {
        if (from <= 1 && to > 1) throw "The middle seam is unreachable";
        return [to * 1.0];
      });
    }), "An unreachable individual seam fails the whole run without omission");
    check(rejected(() -> {
      WeldRunPlanner.partition(1, initial, (from, to, q) -> []);
    }), "A successful checker must return a compatible posture");
    check(rejected(() -> {
      WeldRunPlanner.partition(1, initial, (from, to, q) -> [Math.NaN]);
    }), "Nonfinite successor postures are rejected");
    check(rejected(() -> {
      WeldRunPlanner.partition(0, initial, (from, to, q) -> q);
    }), "Empty run specifications are rejected");

    final points = [
      Vec3(0.0, 0.0, 0.0),
      Vec3(0.04, 0.0, 0.0),
      Vec3(0.04, 0.04, 0.0),
      Vec3(0.0, 0.04, 0.0)
    ];
    final normals = [
      for (outward in [
        Vec3(0.0, -1.0, 0.0),
        Vec3(1.0, 0.0, 0.0),
        Vec3(0.0, 1.0, 0.0),
        Vec3(-1.0, 0.0, 0.0)
      ])
        [Vec3(0.0, 0.0, 1.0), outward]
    ];
    final segments = [
      for (index in 0...4) WeldSegment(Transform3.from(points[index], Quat.identity()),
        Transform3.from(points[(index + 1) % 4], Quat.identity()), 'side $index', Vec3(0.0, 0.0, 1.0),
        materia.process.WeldJointGeometry(points[index], points[(index + 1) % 4], normals[index][0], normals[index][1]))
    ];
    final offset = WeldPassPath.offset(segments, normals, 0.002, 0.003);
    final parameters:materia.process.skill.WeldPlan.WeldParameters = {
      wireSpeed: 8.0,
      voltage: 24.0,
      travelSpeed: 0.01,
      approach: 0.02,
      startDwell: 0.15,
      craterDwell: 0.1,
      burnback: 0.05,
      weave: materia.motion.path.WeaveProfile(materia.motion.path.WeavePattern.Sine, 0.001, 70.0, 0.01)
    };
    final pass = WeldPlan(offset, parameters);
    check(Math.abs(materia.process.WeldWireRate.forProgress(parameters, 0, parameters.travelSpeed, 1,
      0) - parameters.wireSpeed) < 1e-12,
      "Nominal seam progress retains the recipe's deposited area per length");
    check(Math.abs(materia.process.WeldWireRate.forProgress(parameters, 0, parameters.travelSpeed / 2, 1,
      0) - Math.max(materia.process.tool.WeldArcModel.MIN_WIRE_SPEED, parameters.wireSpeed / 2)) < 1e-12,
      "Checked deceleration reduces wire delivery with seam progress");
    check(materia.process.WeldWireRate.forProgress(parameters, 0.01, 0.01, 0.01, 0)
      == materia.process.tool.WeldArcModel.MIN_WIRE_SPEED,
      "Endpoint settling retains only the sustainable arc feed rather than full deposition");
    check(materia.process.WeldWireRate.forProgress(parameters, 0, parameters.travelSpeed, 1, 1)
      == materia.process.tool.WeldArcModel.MIN_WIRE_SPEED,
      "Recovery overlap retains minimum feed independently of the acceleration law");
    check(rejected(() -> {
      materia.process.WeldWireRate.forProgress(parameters, 0.01, 0, 0.01, 0);
    }), "Deposition rate rejects reversed seam progress");
    final contact = materia.process.WeldContactPath.interiorEnds(pass, 0.0012);
    check(contact.segments[0].joint == pass.segments[0].joint && contact.parameters == pass.parameters,
      "Interior wire centres retain the whole CAD joint and process recipe");
    final firstDirection = offset[0].stop.translation().sub(offset[0].start.translation()).normalized();
    final startInset = contact.start().translation().sub(pass.start().translation()).dot(firstDirection);
    check(startInset > 0 && startInset <= 0.0003 && Math.abs(contact.weaveStart - pass.weaveStart - startInset) < 1e-12,
      "Tracked entry inset comes from the projected CAD wire radius and preserves spatial weave phase");
    check(contact.weaveTotal == pass.weaveTotal
      && contact.segments[1].start.translation().sub(pass.segments[1].start.translation()).norm() < 1e-12,
      "Interior centre paths leave intermediate corners and complete-pass coordinates intact");
    check(contact.start().translation().sub(pass.start().translation()).norm() < 0.0006
      && contact.stop().translation().sub(pass.stop().translation()).norm() < 0.0006,
      "The projected wire contact footprint still covers both authored joint boundaries");
    check(rejected(() -> {
      materia.process.WeldContactPath.interiorEnds(pass, 0);
    }), "Tracked wire contact paths reject a missing physical diameter");
    final tiny = WeldPlan.straight(Transform3.identity(), Transform3.from(Vec3(0.0002, 0, 0), Quat.identity()),
      parameters);
    check(rejected(() -> {
      materia.process.WeldContactPath.interiorEnds(tiny, 0.0012);
    }), "A joint too short for interior contact centres is rejected explicitly");
    final push = 10 * Math.PI / 180;
    final rotation = Quat.fromAxisAngle(Vec3(0, 1, 0), push);
    final angled = WeldPlan.straight(Transform3.from(Vec3(), rotation),
      Transform3.from(Vec3(0.04, 0, 0), rotation), parameters);
    final centred = materia.process.WeldContactPath.interiorEnds(angled, 0.0012);
    check(Math.abs(centred.start().translation().x - 0.0003 * Math.cos(push)) < 1e-12
      && Math.abs(centred.stop().translation().x - (0.04 - 0.0003 * Math.cos(push))) < 1e-12,
      "Endpoint contact margins use the wire's actual inclination to the CAD travel direction");
    final portion = pass.portion(1, 3);
    check(portion.segments[0] == offset[1] && portion.segments[1] == offset[2],
      "Run cuts retain the original derived offset mitres exactly");
    check(portion.segments[0].joint == segments[1].joint && portion.parameters == parameters,
      "CAD root correspondence and process recipe survive run partitioning");
    check(Math.abs(portion.weaveStart - offset[0].length()) < 1e-12 && portion.weaveTotal == pass.length(),
      "Spatial weave progress remains in complete-pass coordinates");
    final reversed = portion.reversed();
    check(Math.abs(reversed.weaveStart - offset[3].length()) < 1e-12 && reversed.weaveTotal == pass.weaveTotal,
      "Reversed run progress matches the reversed complete pass");
    check(Math.abs(reversed.reversed().weaveStart - portion.weaveStart) < 1e-12,
      "Reversing twice restores the original spatial phase");
    final shifted = portion.transformed(Transform3.from(Vec3(0.2, 0.3, 0.4), Quat.identity())).rolled(Math.PI);
    check(shifted.weaveStart == portion.weaveStart && shifted.weaveTotal == portion.weaveTotal,
      "Work and optical viewing transforms preserve the partition's weave phase");
    check(rejected(() -> {
      pass.portion(2, 2);
    }) && rejected(() -> {
      pass.portion(0, 5);
    }), "Invalid run cuts cannot silently lose or duplicate segments");
    final wrist = WristLimits(3.0, 2.0);
    final fullPath = materia.motion.path.PosePath("task", materia.process.WeldingPlanRunner.pathOf(pass, 0.01, wrist, [
      0,
      0,
      0,
      0
    ]));
    final partPath = materia.motion.path.PosePath("task",
      materia.process.WeldingPlanRunner.pathOf(portion, 0.01, wrist, [0, 0]));
    final middle = offset[1].length() / 2;
    check(materia.motion.path.PoseMath.distance(fullPath.poseAt(offset[0].length() + middle), partPath.poseAt(middle))
      < 1e-10,
      "Actual derived weave geometry keeps its complete-pass phase after a cut");
    final fullBack = materia.motion.path.PosePath("task",
      materia.process.WeldingPlanRunner.pathOf(pass.reversed(), 0.01, wrist, [0, 0, 0, 0]));
    final partBack = materia.motion.path.PosePath("task",
      materia.process.WeldingPlanRunner.pathOf(reversed, 0.01, wrist, [0, 0]));
    final backMiddle = offset[2].length() / 2;
    check(materia.motion.path.PoseMath.distance(fullBack.poseAt(offset[3].length() + backMiddle),
      partBack.poseAt(backMiddle)) < 1e-10,
      "Reversed derived weave geometry matches the complete reversed pass");
    WeldPassPathTests.run();
    WeldWeaveTests.run();
    println('Weld run planning passed ($assertions assertions)');
  }
}
