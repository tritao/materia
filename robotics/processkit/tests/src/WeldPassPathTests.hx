import processkit.WeldPassPath;
import processkit.skill.WeldPlan.WeldSegment;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

class WeldPassPathTests {
  static var checks:Int = 0;
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
  static function point(x:Float, y:Float):Transform3 return Transform3.from(new Vec3(x, y, 0), Quat.identity());
  public static function run():Void {
    var corners = [point(0, 0), point(0.04, 0), point(0.04, 0.04), point(0, 0.04)];
    var faces = [for (outward in [new Vec3(0, -1, 0), new Vec3(1, 0, 0), new Vec3(0, 1, 0), new Vec3(-1, 0, 0)]) [
      new Vec3(0, 0, 1),
      outward
    ]];
    var segments = [for (index in 0...4) new WeldSegment(corners[index],
      corners[(index + 1) % 4],
      'side $index',
      new Vec3(0, 0, 1),
      new processkit.WeldJointGeometry(corners[index].translation(), corners[(index + 1) % 4].translation(),
      faces[index][0], faces[index][1]))];
    check(WeldPassPath.offset(segments, faces, 0, 0) == segments, "zero offset preserves exact path");
    var shifted = WeldPassPath.offset(segments, faces, 0.002, 0.003);
    for (index in 0...4) {
      var segment = shifted[index], next = shifted[(index + 1) % 4];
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
    var open = WeldPassPath.offset([segments[0]], [faces[0]], 0.002, 0.003);
    check(open[0].length() == segments[0].length(), "one straight pass retains authored progress length");
    var plan = new processkit.skill.WeldPlan(segments, {
      wireSpeed: 8.0,
      voltage: 24.0,
      travelSpeed: 0.01,
      approach: 0.02,
      startDwell: 0.15,
      craterDwell: 0.1,
      burnback: 0.05
    });
    var frame = Transform3.from(new Vec3(0.2, 0.3, 0.4), Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.4));
    var transformed = plan.transformed(frame),
      prior:processkit.WeldJointGeometry = transformed.segments[0].joint ?? throw new Exception("Missing prior joint");
    var original:processkit.WeldJointGeometry = segments[0].joint ?? throw new Exception("Missing original joint");
    check(prior.start.sub(frame.transformPointVec(original.start)).norm() < 1e-12,
      "frame transforms preserve the root point");
    check(prior.faceA.sub(frame.transformVectorVec(original.faceA)).norm() < 1e-12,
      "frame transforms preserve CAD correspondence normals");
    var reversed = plan.reversed(),
      last:processkit.WeldJointGeometry = segments[3].joint ?? throw new Exception("Missing last joint");
    var first:processkit.WeldJointGeometry = reversed.segments[0].joint ?? throw new Exception("Missing first joint");
    check(first.start.sub(last.stop).norm() < 1e-12 && first.stop.sub(last.start).norm() < 1e-12,
      "reversed travel reverses the joint prior while preserving face correspondence");
    var savedPass:materia.project.SceneArtifact.SceneArtifactWeldPass = {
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
    var saved:materia.project.SceneArtifact.SceneArtifactWeld = {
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
    var interpreted = processkit.WeldScenePlan.pass(saved, savedPass, frame);
    var savedPrior:processkit.WeldJointGeometry = interpreted.segments[0].joint
      ?? throw new Exception("Missing saved prior");
    check(savedPrior.start.sub(frame.transformPointVec(new Vec3(0, 0, 0))).norm() < 1e-12,
      "saved CAD root remains independent of the interpreted pass offset");
    check(savedPrior.faceB.sub(frame.transformVectorVec(new Vec3(0, -1, 0))).norm() < 1e-12,
      "saved CAD face correspondence is transformed into the execution frame");
    check(Math.abs(interpreted.start().translation().sub(savedPrior.start).norm()
      - Math.sqrt(0.002 * 0.002 + 0.003 * 0.003)) < 1e-12,
      "interpreted torch path carries the face offset separately from the measured root prior");
    println('Weld pass path tests passed: $checks assertions');
  }
}
