import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.PathRequest;
import materia.motion.path.PoseMath;
import materia.project.SceneArtifact;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Common synthetic TCP line: source frames, existing IK, no hardware performance claim. */
class ReferenceCartesianReview {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw message;
  }

  public static function run(id:String):Void {
    final directory = ReferenceAssetLocation.DIRECTORY + "/" + id;
    final source = ReferenceRobot(directory);
    final scene = ReferenceArmsProject.scene(id);
    final converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(scene),
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    final tip = [for (f in converted.model.frames) if (f.name == source.tipOccurrence + " robot flange") f][0];
    final arm = Manipulator(converted.model,
      converted.model.links[0].id,
      tip.id,
      Transform3.from(Vec3(0, 0, 0.15), Quat.identity()));
    final solver = ReferenceKinematics(arm);
    final tolerance = IkTolerance(1e-6, 1e-6, 400, 0.005);
    final start = Transform3(0.45, 0.15, 0.45, 1, 0, 0, 0);
    final initial = solver.solvePose(start, [0.2, -0.8, 1.0, 0.1, -0.6, 0.2], tolerance);
    if (initial == null) throw '$id cannot reach the common comparison start';
    final poses = [for (i in 0...21) Transform3(start.x + 0.001 * i,
      start.y,
      start.z,
      start.qx,
      start.qy,
      start.qz,
      start.qw)];
    final moving = [for (j in source.manifest.joints) if (j.type != "fixed") j];
    final velocity = [for (j in moving) j.limits.velocity ?? throw "Reference joint has no velocity limit: " + j.id];
    final request = PathRequest([for (i in 0...21) i * 0.001],
      poses,
      initial,
      tolerance,
      [for (_ in 0...6) 0.1],
      velocity);
    final path = solver.solvePath(request);
    final samples:Array<Array<Float>> = [];
    var positionError = 0.0;
    var angleError = 0.0;
    var maximumJump = 0.0;
    for (i in 0...path.length) {
      final q = path[i];
      if (q == null) throw '$id lost Cartesian sample $i';
      final actual = solver.forward(q);
      positionError = Math.max(positionError, PoseMath.distance(actual, poses[i]));
      angleError = Math.max(angleError, PoseMath.angle(actual, poses[i]));
      check(positionError <= 1e-6 && angleError <= 1e-6, "Cartesian FK residual exceeds tolerance");
      for (j in 0...6) {
        final limits = arm.group.limitsOf(j);
        check(q[j] >= limits.lower - 1e-8 && q[j] <= limits.upper + 1e-8, "Cartesian path exceeds limits");
        if (i > 0) maximumJump = Math.max(maximumJump, Math.abs(q[j] - samples[i - 1][j]));
      }
      samples.push(q.copy());
    }
    check(maximumJump <= 0.1, "Cartesian path changed branch discontinuously");
    final builder = materia.robot.collision.CollisionSceneBuilder(arm, initial, id, 0.0005);
    final clearance = builder.clearance(() -> materia.collision.native.NativeCollisionWorld());
    final violations:Array<{sample:Int, a:String, b:String, distance:Float, required:Float}> = [];
    {
      defer clearance.world.dispose();
      for (i in 0...samples.length) {
        final violation = clearance.violation(samples[i]);
        if (violation != null) {
          violations.push({
            sample: i,
            a: violation.a,
            b: violation.b,
            distance: violation.distance,
            required: violation.required
          });
        }
      }
    }
    final report = {
      model: id,
      task: "common 20 mm line, fixed downward TCP orientation",
      tcpOffsetMetres: 0.15,
      tipStatus: source.manifest.tipStatus,
      samples: samples,
      maxPositionError: positionError,
      maxOrientationError: angleError,
      maxJointJump: maximumJump,
      numericFallbacks: solver.numericFallbacks,
      collisionViolations: violations,
      clearanceScope: "sampled enclosing source collision hulls; articulation pair policy; no tool body, fixtures or swept proof",
      dynamicQualification: false
    };
    std.fs.Files.writeText(directory + "/cartesian-report.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    // A prebuilt review artifact plays the checked joint samples slowly. Linear
    // key playback is an illustration, not a jerk-limited hardware trajectory.
    final state = materia.cad.modeling.AssemblyState(SceneDefinitions.of(scene));
    for (j in 0...6) state.setJoint(moving[j].id, samples[0][j]);
    scene.assemblyState = state.record();
    final loop = samples.copy();
    for (i in 1...samples.length) loop.push(samples[samples.length - 1 - i].copy());
    scene.project = {
      dynamicParts: [],
      motions: [for (j in 0...6) {
        joint: moving[j].id, loop: true,
        // Application runtime coordinates are relative to the saved initial pose.
        keys: [for (i in 0...loop.length) {
          time: i * 0.3, position: loop[i][j] - samples[0][j]
        }]
      }]
    };
    std.fs.Files.write(directory + "/" + id + "-cartesian.mtrg", SceneArtifact.encode(scene)).unwrap();
    println('$id Cartesian review: ${samples.length} samples, position error=$positionError m, orientation error=$angleError rad, ${violations.length} sampled hull violations');
  }
}
