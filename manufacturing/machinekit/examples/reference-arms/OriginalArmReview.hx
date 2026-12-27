import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import materia.assembly.AssemblyDefinition;
import materia.project.SceneArtifact;
import robotkit.collision.CollisionSceneBuilder;
import robotkit.manipulation.Manipulator;
import std.json.JsonObject;

/** Equal-pose hull diagnostics; synthetic travel is not vendor commissioned travel. */
class OriginalArmReview {
  public static function run():Void {
    var root = ReferenceAssetLocation.DIRECTORY + "/../../zeroerr-arm";
    var probePath = root + "/build/straight/required-probes.json";
    var loadProbePath = root + "/build/original-evaluation/load-probes.json";
    function table(path:String,
        name:String):Array<Array<Float>> return StudyInput.tableOf(cadkit.parametric.DocumentCodec
      .parseJsonValue(std.fs.Files.readText(path).unwrap()), name);
    var probes = table(probePath, "probeData"), loadProbes = table(loadProbePath, "loadProbeData");
    var reports:Array<JsonObject> = [];
    for (id in ["zeroerr-original", "zeroerr"]) {
      var source = ComparisonProject.source(id), fingerprint = ComparisonReview.fingerprint(source);
      var definition:AssemblyDefinition = SceneDefinitions.of(source);
      var moving = [for (j in definition.joints) if (j.type == "revolute") j];
      if (moving.length != 6) throw "Expected six source joints";
      for (j in moving) {
        if (j.passive != true) throw "Reference arm must remain passive";
        if (id == "zeroerr-original" && (j.limits.lower != null
          || j.limits.upper != null)) {
          throw "Original reference inherited a synthetic restriction";
        }
        j.limits.lower = null;
        j.limits.upper = null;
      }
      var converted = AssemblySimulationBridge.toRobotModel(definition,
        AssemblyPhysicalPartView.fromSceneArtifact(source));
      var flange = [for (f in converted.model.frames) if (f.name == "toolFlange robot flange") f][0];
      var arm = new Manipulator(converted.model, converted.model.links[0].id, flange.id);
      var solver = new ReferenceKinematics(arm);
      var builder = new CollisionSceneBuilder(arm, probes[0], id, 0.0005);
      var clearance = builder.clearance(() -> new collisionkit.native.NativeCollisionWorld());
      var observations:Array<JsonObject> = [];
      var loadObservations:Array<JsonObject> = [];
      {
        defer clearance.world.dispose();
        for (q in probes) {
          var witness = clearance.violation(q);
          observations.push(StudyReport.row(["joints" => q, "clear" => witness == null, "witness" => witness]));
        }
        for (q in loadProbes) {
          var witness = clearance.violation(q);
          loadObservations.push(StudyReport.row(["joints" => q, "clear" => witness == null, "witness" => witness]));
        }
      }
      reports.push(StudyReport.row([
        "model" => id,
        "sourceFingerprint" => fingerprint,
        "poses" => observations.length,
        "ikBackend" => solver.exact == null ? "numeric_fallback" : "analytic_available",
        "unsupportedDiagnostic" => solver.unsupportedDiagnostic,
        "clearPoses" => [for (r in observations) if (r.bool("clear") == true) r].length,
        "observations" => observations,
        "loadObservations" => loadObservations
      ]));
    }
    var result = {
      status: "equal_pose_hull_diagnostics_not_hardware_limits",
      marginMetres: 0.0005,
      probeSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(probePath).unwrap()))
        .toHex(),
      models: reports,
      loadProbeSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(loadProbePath).unwrap()))
        .toHex(),
      producerSha256: std.crypto.Sha256
        .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(ReferenceAssetLocation.DIRECTORY
        + "/../OriginalArmReview.hx").unwrap())).toHex(),
      scope: "Same 60 source-zero joint configurations; enclosing visual hulls and standard adjacent-body exclusions. Modified-arm restrictions removed only for this diagnostic. No tool or fixtures."
    };
    std.fs.Files.writeText(root + "/build/original-evaluation/hull-comparison.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(result), "  ")).unwrap();
    for (r in reports) println('${r.string("model")}: ${r.int("clearPoses")}/${r.int("poses")} hull-clear poses');
  }
}
