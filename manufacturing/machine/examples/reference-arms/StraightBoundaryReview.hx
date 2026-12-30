import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.project.SceneArtifact;
import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.manipulation.Manipulator;
import std.json.JsonObject;
import std.text.StringBuilder;

private typedef BoundaryObservation = {
  var joints:Array<Float>;
  var clear:Bool;
  var pairs:Array<JsonObject>;
}

private typedef BoundarySample = {
  var angleDeg:Float;
  var observation:BoundaryObservation;
}

/** Fast conservative map; exact CAD diagnostic checks remain independent. */
class StraightBoundaryReview {
  static function digest(bytes:std.bytes.Bytes):String {
    final hash = std.crypto.Sha256.digest(bytes);
    final out = StringBuilder();
    for (i in 0...hash.length) out.append(std.text.Format.hex(hash.get(i), 2));
    return out.toString();
  }
  public static function run():Void {
    final directory = ReferenceAssetLocation.DIRECTORY + "/../../zeroerr-arm";
    final configPath = directory + "/clearance-review-config.json";
    final config = StudyInput.read(configPath);
    var label = "revised";
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--review-label=")) label = arg.removePrefix("--review-label=");
    }
    if ((switch label {
      case "baseline" | "revised": false;
      default: true;
    })) {
      throw "Unknown boundary review label";
    }
    final stem = directory + "/build/straight/" + (label == "baseline"
      ? "clearance-baseline/" : "") + "zeroerr5-straight80" + (label == "baseline" ? "" : "-geometry") + ".mtrg";
    final bytes = std.fs.Files.read(stem).unwrap();
    if (label == "baseline" && digest(bytes) != config.string("baselineArtifactSha256")) throw "Changed baseline arm";
    final scene = SceneArtifact.decode(bytes);
    final definition:materia.assembly.AssemblyDefinition = SceneDefinitions.of(scene);
    final current = StudyInput.read(directory + "/build/straight/current.json");
    final layoutHash = label == "baseline" ? StudyInput.text(config, "baselineLayoutSha256")
      : std.crypto.Sha256
      .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(StudyInput.text(current, "layoutPath")).unwrap())).toHex();
    // Mapping probes deliberately extend outside the proposed planning window.
    for (joint in definition.joints) {
      if (joint.type == "revolute") {
        joint.limits.lower = null;
        joint.limits.upper = null;
      }
    }
    final converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(scene),
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    final frames = [for (f in converted.model.frames) if (f.name == "toolFlange robot flange") f];
    if (frames.length != 1) throw "Missing semantic flange";
    final arm = Manipulator(converted.model, converted.model.links[0].id, frames[0].id);
    if (arm.group.count() != 6) throw "Expected six joints";
    final marginMm = StudyInput.number(config, "marginMm");
    final coarseStepDeg = StudyInput.number(config, "coarseStepDeg");
    final boundaryToleranceDeg = StudyInput.number(config, "boundaryToleranceDeg");
    final builder = CollisionSceneBuilder(arm, [for (_ in 0...6) 0.0], "arm", marginMm / 1000);
    final clearance = builder.clearance(() -> materia.collision.native.NativeCollisionWorld());
    final scans:Array<JsonObject> = [];
    var queries = 0;
    {
      defer clearance.world.dispose();
      final definitions = StudyInput.rows(config, "scans");
      for (scan in definitions) {
        final seed = StudyInput.numbers(scan, "seedRad");
        final linkPairs = StudyInput.textTable(scan, "pairs");
        final index = StudyInput.integer(scan, "joint");
        final samples:Array<BoundarySample> = [];
        final boundaries:Array<JsonObject> = [];
        final cache:Map<String, BoundaryObservation> = [];
        function at(angle:Float):BoundaryObservation {
          final key = '$angle';
          final known = cache.get(key);
          if (known != null) return known;
          final q = seed.copy();
          q[index] = angle * Math.PI / 180;
          final observations:Array<JsonObject> = [];
          var clear = true;
          for (pair in linkPairs) {
            final distance = clearance.distanceBetween(q, "arm/" + pair[0], "arm/" + pair[1]) * 1000;
            if (!Math.isFinite(distance)) throw "Invalid hull distance";
            observations.push(StudyReport.row(["a" => pair[0], "b" => pair[1], "distanceMm" => distance]));
            if (distance < marginMm) clear = false;
          }
          queries++;
          final row:BoundaryObservation = {joints: q, clear: clear, pairs: observations};
          cache.set(key, row);
          return row;
        }
        final range = StudyInput.numbers(config, "rangeDeg");
        final count = Math.round((range[1] - range[0]) / coarseStepDeg);
        for (i in 0...count + 1) {
          final angle = range[0] + i * coarseStepDeg;
          final row = at(angle);
          samples.push({angleDeg: angle, observation: row});
          if (i > 0 && row.clear != samples[i - 1].observation.clear) {
            var low = samples[i - 1].angleDeg;
            var high = angle;
            final lowClear = samples[i - 1].observation.clear;
            while (high - low > boundaryToleranceDeg) {
              final mid = (low + high) / 2;
              if (at(mid).clear == lowClear) low = mid;
              else high = mid;
            }
            boundaries.push(StudyReport.row(["lowDeg" => low, "highDeg" => high, "low" => at(low),
              "high" => at(high)]));
          }
        }
        scans.push(StudyReport.row([
          "id" => scan.field("id"),
          "joint" => index + 1,
          "seedRad" => seed,
          "pairs" => linkPairs,
          "samples" => samples,
          "boundaries" => boundaries
        ]));
        println('Hull slice ${scan.string("id")}: ${boundaries.length} clearance transitions');
        _ = std.io.Stdio.stdout().flush();
      }
    }
    final report = {
      status: "conditional_slices_checked",
      method: "enclosing_visual_hulls",
      layoutSha256: layoutHash,
      artifactSha256: digest(bytes),
      configSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(configPath).unwrap()))
        .toHex(),
      producerSha256: std.crypto.Sha256
        .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(ReferenceAssetLocation.DIRECTORY
        + "/../StraightBoundaryReview.hx").unwrap())).toHex(),
      marginMm: config.field("marginMm"),
      coarseStepDeg: config.field("coarseStepDeg"),
      boundaryToleranceDeg: config.field("boundaryToleranceDeg"),
      uniqueQueries: queries,
      scope: config.field("scope"),
      hardwareQualified: false,
      scans: scans
    };
    std.fs.Files.writeText(directory + "/build/straight/clearance-boundaries-" + label + ".json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
  }
}
