import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.SceneArtifactWelding.SceneArtifactWeldPass;
import materia.process.WeldPassPath;
import materia.process.skill.WeldPlan.WeldSegment;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class WeldPassPathTests {
  static var checks:Int = 0;
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
  static function point(x:Float, y:Float):Transform3 return Transform3.from(Vec3(x, y, 0), Quat.identity());
  public static function run():Void {
    final corners = [point(0, 0), point(0.04, 0), point(0.04, 0.04), point(0, 0.04)];
    final faces = [for (outward in [Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(-1, 0, 0)]) [
      Vec3(0, 0, 1),
      outward
    ]];
    final segments = [for (index in 0...4) WeldSegment(corners[index],
      corners[(index + 1) % 4],
      'side $index',
      Vec3(0, 0, 1),
      materia.process.WeldJointGeometry(corners[index].translation(), corners[(index + 1) % 4].translation(),
      faces[index][0], faces[index][1]))];
    check(WeldPassPath.offset(segments, faces, 0, 0) == segments, "zero offset preserves exact path");
    final shifted = WeldPassPath.offset(segments, faces, 0.002, 0.003);
    for (index in 0...4) {
      final segment = shifted[index];
      final next = shifted[(index + 1) % 4];
      check(segment.stop.translation().sub(next.start.translation()).norm() < 1e-10, "offset loop remains connected");
      check(Math.abs(segment.length() - 0.046) < 1e-10, "outward face offset expands perimeter by derived mitres");
      check(Math.abs(segment.start.translation().z - 0.002) < 1e-10, "first face offset lifts every corner");
      check(segment.joint == segments[index].joint, "pass offset preserves the original CAD joint prior");
      check(segment.name == segments[index].name && segment.open == segments[index].open,
        "CAD seam metadata is retained");
    }
    var rejected = false;
    try WeldPassPath.offset(segments, faces, 0.002, 0.025) catch (_:Exception) rejected = true;
    check(rejected, "offset that consumes a corner is rejected");
    final open = WeldPassPath.offset([segments[0]], [faces[0]], 0.002, 0.003);
    check(open[0].length() == segments[0].length(), "one straight pass retains authored progress length");
    final plan = materia.process.skill.WeldPlan(segments, {
      wireSpeed: 8.0,
      voltage: 24.0,
      travelSpeed: 0.01,
      approach: 0.02,
      startDwell: 0.15,
      craterDwell: 0.1,
      burnback: 0.05
    });
    final frame = Transform3.from(Vec3(0.2, 0.3, 0.4), Quat.fromAxisAngle(Vec3(0, 0, 1), 0.4));
    final transformed = plan.transformed(frame);
    final prior:materia.process.WeldJointGeometry = transformed.segments[0].joint
      ?? throw Exception("Missing prior joint");
    final original:materia.process.WeldJointGeometry = segments[0].joint ?? throw Exception("Missing original joint");
    check(prior.start.sub(frame.transformPointVec(original.start)).norm() < 1e-12,
      "frame transforms preserve the root point");
    check(prior.faceA.sub(frame.transformVectorVec(original.faceA)).norm() < 1e-12,
      "frame transforms preserve CAD correspondence normals");
    final reversed = plan.reversed();
    final last:materia.process.WeldJointGeometry = segments[3].joint ?? throw Exception("Missing last joint");
    final first:materia.process.WeldJointGeometry = reversed.segments[0].joint
      ?? throw Exception("Missing first joint");
    check(first.start.sub(last.stop).norm() < 1e-12 && first.stop.sub(last.start).norm() < 1e-12,
      "reversed travel reverses the joint prior while preserving face correspondence");
    final savedPass:SceneArtifactWeldPass = {
      name: "fill",
      offset: [0.002, 0.003],
      process: {
        wireSpeed: 8.0,
        voltage: 24.0,
        travelSpeed: 0.01,
        approach: 0.02,
        startDwell: 0.15,
        craterDwell: 0.1,
        burnback: 0.05
      },
      interpassDwell: 0.0
    };
    final saved:SceneArtifactWeld = {
      frame: "work",
      metal: "bead",
      legSize: 0.005,
      passes: [savedPass],
      path: [{
        kind: "line",
        seam: "CAD joint",
        joint: "fillet",
        faces: [
          {member: "a", face: "f0"},
          {member: "b", face: "f1"}
        ],
        start: {position: [0.0, 0.0, 0.0], rotation: [0.0, 0.0, 0.0, 1.0]},
        stop: {position: [0.04, 0.0, 0.0], rotation: [0.0, 0.0, 0.0, 1.0]},
        normals: [[0.0, 0.0, 1.0], [0.0, -1.0, 0.0]]
      }]
    };
    final interpreted = materia.process.WeldScenePlan.pass(saved, savedPass, frame);
    final savedPrior:materia.process.WeldJointGeometry = interpreted.segments[0].joint
      ?? throw Exception("Missing saved prior");
    check(savedPrior.start.sub(frame.transformPointVec(Vec3(0, 0, 0))).norm() < 1e-12,
      "saved CAD root remains independent of the interpreted pass offset");
    check(savedPrior.faceB.sub(frame.transformVectorVec(Vec3(0, -1, 0))).norm() < 1e-12,
      "saved CAD face correspondence is transformed into the execution frame");
    check(Math.abs(interpreted.start().translation().sub(savedPrior.start).norm()
      - Math.sqrt(0.002 * 0.002 + 0.003 * 0.003)) < 1e-12,
      "interpreted torch path carries the face offset separately from the measured root prior");
    println('Weld pass path tests passed: $checks assertions');
  }
}
