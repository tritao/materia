import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.motion.planner.JointPathSamples;
import materia.motion.robot.JointCurveClearance;
import materia.project.SceneArtifact;
import materia.robot.manipulation.Manipulator;
import std.text.StringBuilder;

/** Continuous synthetic-cycle hull review; no cell or cable qualification. */
class StraightCurveReview {
  static function digest(bytes:std.bytes.Bytes):String {
    final hashed = std.crypto.Sha256.digest(bytes);
    final result = StringBuilder();
    for (i in 0...hashed.length) result.append(std.text.Format.hex(hashed.get(i), 2));
    return result.toString();
  }
  public static function run():Void {
    final original = std.process.Environment.arguments().contains("--original-reference");
    final directory = ReferenceAssetLocation.DIRECTORY + "/../../zeroerr-arm/build" + (original ? "" : "/straight");
    final artifactPath = directory + (original ? "/zeroerr5.mtrg" : "/zeroerr5-straight80.mtrg");
    final bytes = std.fs.Files.read(artifactPath).unwrap();
    final scene = SceneArtifact.decode(bytes);
    // Omitting savedState deliberately compiles source-zero coordinates, matching
    // the load study. No powered actuator or commissioned joint limit is added.
    final converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(scene),
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    final frames = [for (frame in converted.model.frames) if (frame.name == "toolFlange robot flange") frame];
    if (frames.length != 1) throw "Straight arm needs one semantic flange frame";
    final arm = Manipulator(converted.model, converted.model.links[0].id, frames[0].id);
    if (arm.group.count() != 6) throw "Straight arm needs six joints";
    for (i in 0...6) {
      if (arm.group.jointIds[i] != 'j${i+1}') throw "Unexpected cycle joint order";
    }
    final configPath = original
      ? directory + "/../original-comparison-config.json" : directory + "/../../revised-engineering-config.json";
    final config = StudyInput.read(configPath);
    final application = StudyInput.object(config, "application");
    final rows = StudyInput.table(StudyInput.object(config, "missionStudy"), "waypointsRad");
    var speed = StudyInput.number(application, "jointSpeedDegS");
    var acceleration = StudyInput.number(application, "jointAccelerationDegS2");
    speed *= Math.PI / 180;
    acceleration *= Math.PI / 180;
    final knots = [0.0];
    for (i in 1...rows.length) {
      var delta = 0.0;
      for (j in 0...6) delta = Math.max(delta, Math.abs(rows[i][j] - rows[i - 1][j]));
      knots.push(knots[i - 1] + Math.max(1.0,
        Math.max(1.875 * delta / speed, Math.sqrt(5.773502691896258 * delta / acceleration))));
    }
    final zeros = [for (_ in rows) [for (_ in 0...6) 0.0]];
    final curve = JointPathSamples(knots, rows, zeros, zeros);
    final builder = materia.robot.collision.CollisionSceneBuilder(arm, rows[0], "straight-cycle", 0.0005);
    final clearance = builder.clearance(() -> materia.collision.native.NativeCollisionWorld());
    var proof:Null<JointCurveClearance> = null;
    var clear = false;
    var error:Null<String> = null;
    try {
      proof = JointCurveClearance(clearance, curve, [for (_ in 0...curve.jointCount) 1e-6], false);
      clear = proof.check();
    } catch (failure:Exception) {
      error = '$failure';
    }
    clearance.world.dispose();
    final report = {
      status: if (error != null) "indeterminate" else if (clear) "clear_within_stated_hull_policy"
        else "clearance_not_proven",
      artifactSha256: digest(bytes),
      configSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(configPath).unwrap()))
        .toHex(),
      waypoints: rows,
      knotsSeconds: knots,
      queries: proof?.queries ?? 0,
      failedSpan: proof?.failedSpan ?? -1,
      failure: proof?.failure,
      error: error,
      clearanceMetres: 0.0005,
      loweringToleranceRad: 1e-6,
      scope: "Continuous stop-to-stop quintic; enclosing visual hull per part; standard articulation exclusions (adjacent bodies); no tool body, fixtures, flexible cables or exact CAD swept proof",
      hardwareQualified: false
    };
    std.fs.Files.writeText(directory + "/continuous-clearance.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    println(materia.project.CanonicalJson.write(report));
    if (error != null) throw error;
  }
}
