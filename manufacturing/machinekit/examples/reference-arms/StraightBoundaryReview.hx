import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import materia.project.SceneArtifact;
import robotkit.collision.CollisionSceneBuilder;
import robotkit.manipulation.Manipulator;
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
    var hash = std.crypto.Sha256.digest(bytes), out = new StringBuilder();
    for (i in 0...hash.length) out.append(std.text.Format.hex(hash.get(i), 2));
    return out.toString();
  }
  public static function run():Void {
    var directory = ReferenceAssetLocation.DIRECTORY + "/../../zeroerr-arm";
    var configPath = directory + "/clearance-review-config.json";
    var config = StudyInput.read(configPath);
    var label = "revised";
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--review-label=")) label = arg.substr(15);
    }
    if ((switch label {
      case "baseline" | "revised": false;
      default: true;
    })) {
      throw "Unknown boundary review label";
    }
    var stem = directory + "/build/straight/" + (label == "baseline"
      ? "clearance-baseline/" : "") + "zeroerr5-straight80" + (label == "baseline" ? "" : "-geometry") + ".mtrg";
    var bytes = std.fs.Files.read(stem).unwrap();
    if (label == "baseline" && digest(bytes) != config.string("baselineArtifactSha256")) throw "Changed baseline arm";
    var scene = SceneArtifact.decode(bytes);
    var definition:materia.assembly.AssemblyDefinition = SceneDefinitions.of(scene);
    var current = StudyInput.read(directory + "/build/straight/current.json");
    var layoutHash = label == "baseline" ? StudyInput.text(config, "baselineLayoutSha256")
      : std.crypto.Sha256
      .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(StudyInput.text(current, "layoutPath")).unwrap())).toHex();
    // Mapping probes deliberately extend outside the proposed planning window.
    for (joint in definition.joints) {
      if (joint.type == "revolute") {
        joint.limits.lower = null;
        joint.limits.upper = null;
      }
    }
    var converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(scene),
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    var frames = [for (f in converted.model.frames) if (f.name == "toolFlange robot flange") f];
    if (frames.length != 1) throw "Missing semantic flange";
    var arm = new Manipulator(converted.model, converted.model.links[0].id, frames[0].id);
    if (arm.group.count() != 6) throw "Expected six joints";
    var marginMm = StudyInput.number(config, "marginMm"),
      coarseStepDeg = StudyInput.number(config, "coarseStepDeg"),
      boundaryToleranceDeg = StudyInput.number(config, "boundaryToleranceDeg");
    var builder = new CollisionSceneBuilder(arm, [for (_ in 0...6) 0.0], "arm", marginMm / 1000);
    var clearance = builder.clearance(() -> new collisionkit.native.NativeCollisionWorld());
    var scans:Array<JsonObject> = [], queries = 0;
    {
      defer clearance.world.dispose();
      var definitions = StudyInput.rows(config, "scans");
      for (scan in definitions) {
        var seed = StudyInput.numbers(scan, "seedRad"),
          linkPairs = StudyInput.textTable(scan, "pairs"),
          index = StudyInput.integer(scan, "joint");
        var samples:Array<BoundarySample> = [],
          boundaries:Array<JsonObject> = [],
          cache:Map<String, BoundaryObservation> = [];
        function at(angle:Float):BoundaryObservation {
          var key = '$angle', known = cache.get(key);
          if (known != null) return known;
          var q = seed.copy();
          q[index] = angle * Math.PI / 180;
          var observations:Array<JsonObject> = [], clear = true;
          for (pair in linkPairs) {
            var distance = clearance.distanceBetween(q, "arm/" + pair[0], "arm/" + pair[1]) * 1000;
            if (!Math.isFinite(distance)) throw "Invalid hull distance";
            observations.push(StudyReport.row(["a" => pair[0], "b" => pair[1], "distanceMm" => distance]));
            if (distance < marginMm) clear = false;
          }
          queries++;
          var row:BoundaryObservation = {joints: q, clear: clear, pairs: observations};
          cache.set(key, row);
          return row;
        }
        var range = StudyInput.numbers(config, "rangeDeg"),
          count = Math.round((range[1] - range[0]) / coarseStepDeg);
        for (i in 0...count + 1) {
          var angle = range[0] + i * coarseStepDeg, row = at(angle);
          samples.push({angleDeg: angle, observation: row});
          if (i > 0 && row.clear != samples[i - 1].observation.clear) {
            var low = samples[i - 1].angleDeg, high = angle, lowClear = samples[i - 1].observation.clear;
            while (high - low > boundaryToleranceDeg) {
              var mid = (low + high) / 2;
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
    var report = {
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
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
  }
}
