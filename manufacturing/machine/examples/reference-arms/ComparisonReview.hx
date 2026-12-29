import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.motion.kinematics.IkTolerance;
import materia.motion.path.PoseMath;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Reproducible shared task, geometry/frame checks and portable scene exports. */
class ComparisonReview {
  static final IDS = ["zeroerr", "ur5e", "fairino5_v6"];
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  public static function fingerprint(scene:SceneArtifactData):String return SceneArtifact.digest(scene);
  static function task(id:String):Void {
    final scene = ComparisonProject.source(id);
    final sourceHash = fingerprint(scene);
    ComparisonProject.withTool(scene);
    final converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(scene),
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    final frames = [for (frame in converted.model.frames) if (frame.name.endsWith(" robot flange")) frame];
    check(frames.length == 1, "One flange per source arm");
    final windows:Array<String> = [];
    for (joint in converted.model.joints) {
      if (joint.limits.lower < -1e8 || joint.limits.upper > 1e8) {
        joint.limits.lower = -Math.PI;
        joint.limits.upper = Math.PI;
        windows.push(joint.id);
      }
    }
    final arm = Manipulator(converted.model,
      converted.model.links[0].id,
      frames[0].id,
      Transform3.from(Vec3(0, 0, 0.15), Quat.identity()));
    check(arm.group.count() == 6, "Six joints per comparison arm");
    final solver = ReferenceKinematics(arm);
    final tolerance = IkTolerance(1e-6, 1e-6, 500, 0.005);
    final target = Transform3(0.45, 0.15, 0.45, 1, 0, 0, 0);
    var initial:Null<Array<Float>> = null;
    for (seed in [
      [0.2, -0.8, 1.0, 0.1, -0.6, 0.2],
      [0.0, -1.0, 1.3, -1.5, -1.0, 0.0],
      [1.0, 1.0, -1.0, 0.0, 1.0, 0.0],
      [-1.0, -1.0, 1.0, 0.0, -1.0, 0.0]
    ]) {
      initial = solver.solvePose(target, seed, tolerance);
      if (initial != null) break;
    }
    if (initial == null) throw id + " cannot reach comparison task";
    final samples:Array<Array<Float>> = [];
    var maxPosition = 0.0;
    var maxAngle = 0.0;
    var maxJump = 0.0;
    for (i in 0...21) {
      final wanted = Transform3(0.45 + 0.001 * i, 0.15, 0.45, 1, 0, 0, 0);
      final q = solver.solvePose(wanted, i == 0 ? initial : samples[i - 1], tolerance);
      if (q == null) throw id + " lost Cartesian sample " + i;
      final actual = solver.forward(q);
      maxPosition = Math.max(maxPosition, PoseMath.distance(wanted, actual));
      maxAngle = Math.max(maxAngle, PoseMath.angle(wanted, actual));
      check(maxPosition <= 1e-6 && maxAngle <= 1e-6, id + " Cartesian residual");
      for (j in 0...6) {
        final limits = arm.group.limitsOf(j);
        check(q[j] >= limits.lower - 1e-8 && q[j] <= limits.upper + 1e-8, id + " joint limit");
        if (i > 0) maxJump = Math.max(maxJump, Math.abs(q[j] - samples[i - 1][j]));
      }
      samples.push(q);
    }
    check(maxJump < 0.1, id + " Cartesian branch jump");
    final builder = materia.robot.collision.CollisionSceneBuilder(arm, samples[0], id, 0.0005);
    final world = builder.clearance(() -> materia.collision.native.NativeCollisionWorld());
    final violations:Array<std.json.JsonObject> = [];
    {
      defer world.world.dispose();
      for (i in 0...samples.length) {
        final found = world.violation(samples[i]);
        if (found != null) {
          violations.push(StudyReport.row([
            "sample" => i,
            "a" => found.a,
            "b" => found.b,
            "distance" => found.distance,
            "required" => found.required
          ]));
        }
      }
    }
    final output = {
      model: id,
      sourceFingerprint: sourceHash,
      samples: samples,
      planningWindows: windows,
      jointOrder: [for (j in arm.group.jointIds) '$j'],
      maxPositionError: maxPosition,
      maxOrientationError: maxAngle,
      maxJointJump: maxJump,
      numericFallbacks: solver.numericFallbacks,
      collisionViolations: violations,
      tool: {lengthMetres: 0.15, widthMetres: 0.04, massKg: 1.0, centerOfMassLocalMetres: [0.0, 0.0, 0.075]},
      task: "Common base-relative TCP (0.45 to 0.47, 0.15, 0.45)m, downward orientation",
      scope: "Sampled source collision hulls plus physical tool envelope; standard articulation exclusions; no fixture or hardware qualification"
    };
    std.fs.Files.writeText(ComparisonProject.ROOT + "/comparison/" + id + "-task.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(output), "  ")).unwrap();
    println(id
      + " common-tool task: " + samples.length + " samples, " + violations.length + " sampled hull violations");
  }
  static function meshExport(scene:SceneArtifactData, stem:String):Void {
    final state = materia.cad.modeling.AssemblyState(SceneDefinitions.of(scene), scene.assemblyState);
    final entries:Array<std.json.JsonObject> = [];
    for (part in scene.parts) {
      std.fs.Files.write(stem + "/" + part.id.split("/").join("_") + ".vertices", part.vertices).unwrap();
      std.fs.Files.write(stem + "/" + part.id.split("/").join("_") + ".indices", part.indices).unwrap();
    }
    for (occurrence in SceneDefinitions.of(scene).occurrences) {
      final part = [for (p in scene.parts) if (p.id == occurrence.definition) p][0];
      check(part != null, "Comparison occurrence lacks geometry");
      entries.push(StudyReport.row([
        "id" => occurrence.id,
        "stem" => part.id.split("/").join("_"),
        "color" => [part.red, part.green, part.blue],
        "pose" => state.worldPose(occurrence.id)
      ]));
    }
    std.fs.Files.writeText(stem + "/meshes.json", materia.project.CanonicalJson.write(entries)).unwrap();
  }
  static function validate(scene:SceneArtifactData, mounting:String):Void {
    // Validate the saved binary, rather than only the in-memory construction.
    final decoded = SceneArtifact.decode(SceneArtifact.encode(scene));
    final state = materia.cad.modeling.AssemblyState(SceneDefinitions.of(decoded), decoded.assemblyState);
    for (id in IDS) {
      final source = ComparisonProject.withTool(ComparisonProject.source(id));
      final original = materia.cad.modeling.AssemblyState(SceneDefinitions.of(source));
      final moving = [for (j in SceneDefinitions.of(source).joints) if (j.type != "fixed") j];
      for (sample in [0, 20]) {
        final q = ComparisonProject.taskSamples(id)[sample];
        for (i in 0...moving.length) original.setJoint(moving[i].id, q[i]);
        for (i in 0...moving.length) state.setJoint(id + "/" + moving[i].id, q[i]);
        final incoming:Map<String, Bool> = [];
        for (joint in SceneDefinitions.of(source).joints) incoming.set(joint.child, true);
        final roots =
          [for (o in SceneDefinitions.of(source).occurrences) if (!incoming.exists(o.id)) o];
        check(roots.length == 1, "Comparison source must have one tree root");
        final root = roots[0];
        final rootPose = state.worldPose(id + "/" + root.id);
        final sourceRoot = original.worldPose(root.id);
        final scaledRoot = AssemblyFrame(sourceRoot.x * source.metresPerUnit, sourceRoot.y * source.metresPerUnit,
          sourceRoot.z * source.metresPerUnit, sourceRoot.qx, sourceRoot.qy, sourceRoot.qz, sourceRoot.qw);
        // Independent fixture specification: display stations along global X.
        final station = IDS.indexOf(id) - 1;
        final mount = switch mounting {
          case "floor":
            AssemblyFrame(station * 1.2, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0);
          case "wall":
            AssemblyFrame(station * 1.2, 0.0, 1.1, Math.sqrt(0.5), 0.0, 0.0, Math.sqrt(0.5));
          case "ceiling":
            AssemblyFrame(station * 1.2, 0.0, 1.5, 1.0, 0.0, 0.0, 0.0);
          default:
            throw "Unknown mounting";
        };
        final expectedRoot = AssemblyFrames.compose(mount, scaledRoot);
        check(Math.abs(rootPose.x - expectedRoot.x) < 1e-9
          && Math.abs(rootPose.y - expectedRoot.y) < 1e-9 && Math.abs(rootPose.z - expectedRoot.z) < 1e-9,
          "Root mounting translation");
        final tip = AssemblyFrames.transformPoint(state.worldPose(id + "/comparison-tool"), 0, 0, 0.15);
        final wantedTip = AssemblyFrames.transformPoint(mount, 0.45 + 0.001 * sample, 0.15, 0.45);
        check(Math.abs(tip.x - wantedTip.x) < 1e-6
          && Math.abs(tip.y - wantedTip.y) < 1e-6 && Math.abs(tip.z - wantedTip.z) < 1e-6,
          "Saved common TCP placement " + id);
        for (o in SceneDefinitions.of(source).occurrences) {
          final before = original.worldPose(o.id);
          final scaled = AssemblyFrame(before.x * source.metresPerUnit, before.y * source.metresPerUnit,
            before.z * source.metresPerUnit, before.qx, before.qy, before.qz, before.qw);
          final expected = AssemblyFrames.compose(mount, scaled);
          final actual = state.worldPose(id + "/" + o.id);
          final a = AssemblyFrames.transformPoint(actual, 0.017, -0.011, 0.007);
          final b = AssemblyFrames.transformPoint(expected,
            0.017,
            -0.011,
            0.007);
          check(Math.abs(a.x - b.x) < 1e-8 && Math.abs(a.y - b.y) < 1e-8 && Math.abs(a.z - b.z) < 1e-8,
            mounting + " merged pose " + o.id);
          final ar = AssemblyFrames.toRotationMatrix(actual);
          final br = AssemblyFrames.toRotationMatrix(expected);
          for (i in 0...9) check(Math.abs(ar[i] - br[i]) < 1e-8, "Merged orientation differs");
        }
      }
      for (part in source.parts) {
        final matches = [for (p in decoded.parts) if (p.id == id + "/" + part.id) p];
        check(matches.length == 1, "Missing saved geometry " + id + "/" + part.id);
        final merged = matches[0];
        check(part.vertices.length == part.vertexCount * 24 && merged.vertices.length == merged.vertexCount * 24,
          "Unexpected mesh stream size for " + part.id);
        check(part.vertexCount > 0, "Empty source geometry " + part.id);
        for (vertex in [0, (part.vertexCount / 2).toInt(), part.vertexCount - 1]) {
          for (axis in 0...3) {
            check(Math.abs(merged.vertices.getDouble(vertex
              * 24 + axis * 8) - part.vertices.getDouble(vertex * 24 + axis * 8) * source.metresPerUnit) < 1e-10,
              "Merged mesh scale");
          }
        }
        if (part.physicalMassKg != null) {
          check(merged.physicalMassKg == part.physicalMassKg,
            "Merged physical mass " + part.id);
        }
      }
    }
  }
  public static function run():Void {
    final directory = ComparisonProject.ROOT + "/comparison";
    std.fs.Files.createDirectory(directory).unwrap();
    for (id in IDS) task(id);
    for (mounting in ["floor", "wall", "ceiling"]) {
      final scene = ComparisonProject.scene(mounting);
      final occurrences = SceneDefinitions.of(scene).occurrences.length;
      check(scene.parts.length == 82 && occurrences == 137,
        'Unexpected combined geometry count: ${scene.parts.length} parts and $occurrences occurrences, expected 82 and 137');
      check([for (j in SceneDefinitions.of(scene).joints) if (j.type != "fixed") j].length
        == 18,
        "Unexpected combined joint count");
      validate(scene, mounting);
      std.fs.Files.write(directory + "/" + mounting + ".mtrg", SceneArtifact.encode(scene)).unwrap();
      final meshDirectory = directory + "/" + mounting;
      std.fs.Files.createDirectory(meshDirectory).unwrap();
      meshExport(scene, meshDirectory);
      println(mounting + ": saved and checked " + scene.parts.length
        + " geometries, " + SceneDefinitions.of(scene).occurrences.length + " occurrences");
    }
    std.fs.Files.writeText(directory + "/validation.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "passed",
        mountings: ["floor",
          "wall", "ceiling"],
        models: IDS,
        geometries: 82,
        occurrences: 137,
        movingJoints: 18,
        checks: [
          "Saved binary reconstruction",
          "All occurrence positions and rotations versus separate source scenes at both task endpoints",
          "Independent mounting transforms and common TCP placement",
          "Mesh metre scaling and declared SI masses"
        ],
        scope: "Static geometry and common-task kinematics; sampled hull checks include the tool envelope; no cell or dynamic qualification"
      }),
      "  ")).unwrap();
  }
}
