import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import motionkit.kinematics.IkTolerance;
import motionkit.path.PoseMath;
import robotkit.collision.CollisionSceneBuilder;
import robotkit.collision.CollisionSceneBuilder.CollisionOwner;
import robotkit.manipulation.Manipulator;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.bytes.Bytes;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

private typedef RegisteredPiece = {
  var name:String;
  var vertices:Array<Float>;
  var frame:AssemblyFrame;
}
private typedef RegisteredTarget = {
  var name:String;
  var frame:AssemblyFrame;
}
private typedef RegisteredPose = {
  var name:String;
  var channel:String;
  var q:Null<Array<Float>>;
  var reason:String;
  var witness:JsonValue;
  var yawRad:Float;
}

/** A continuous review of one path in every world: where it first failed, if it did. */
typedef CurveProof = {
  var clear:Bool;
  var queries:Int;
  var failedWorld:Int;
  var failedSpan:Int;
  var violation:Null<robotkit.manipulation.ClearanceViolation>;
  var error:Null<String>;
}

private typedef RegisteredCandidate = {
  var baseWorldMetres:AssemblyFrame;
  var poses:Array<RegisteredPose>;
  var routes:Array<JsonObject>;
  var rigidGraspContacts:Array<JsonObject>;
  var portalWaypoints:Null<JsonObject>;
  var outfeedBranchReviews:Array<JsonObject>;
  var clearPoses:Int;
  var totalPoses:Int;
  var reviewedRoutes:Int;
}

private class RegisteredRouteSpace implements motionkit.planner.PlannerSpace {
  final arm:Manipulator;
  final worlds:Array<robotkit.collision.CollisionClearance>;
  public function new(arm:Manipulator, worlds:Array<robotkit.collision.CollisionClearance>) {
    this.arm = arm;
    this.worlds = worlds;
  }
  public function dimension():Int return arm.group.count();
  public function lower():Array<Float> return [for (i in 0...dimension()) arm.group.limitsOf(i).lower];
  public function upper():Array<Float> return [for (i in 0...dimension()) arm.group.limitsOf(i).upper];
  public function invalid(q:Array<Float>):Null<String> {
    for (i in 0...dimension()) {
      if (q[i] < arm.group.limitsOf(i).lower
        || q[i] > arm.group.limitsOf(i).upper) {
        return "Joint limit";
      }
    }
    for (world in worlds) {
      var found = world.violation(q);
      if (found != null) return found.a + " / " + found.b;
    }
    return null;
  }
  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> {
    var n = dimension();
    return [for (edge in 0...count) {
      var start = [for (j in 0...n) edges[(edge * 2) * n + j]], end = [for (j in 0...n) edges[(edge * 2 + 1) * n + j]];
      CellRegistration.curveReview(worlds, [start, end]).clear;
    }];
  }
}

/** Candidate CAD cell registration, separate from the generic-arm reach certificate. */
class CellRegistration {
  static final ROOT = ReferenceAssetLocation.DIRECTORY + "/cell-registration";
  public static function readFrame(raw:JsonObject):AssemblyFrame {
    function n(key:String):Float {
      var value = raw.number(key);
      if (value == null || !Math.isFinite(value)) throw "Nonfinite registration frame " + key;
      return value;
    }
    return new AssemblyFrame(n("x"), n("y"), n("z"), n("qx"), n("qy"), n("qz"), n("qw"));
  }
  static function frameOf(source:JsonObject, name:String):AssemblyFrame
    return readFrame(StudyInput.object(source, name));
  static function json(value:Null<Any>):JsonValue return cadkit.parametric.DocumentCodec.toJsonValue(value);
  /** Whether a route record holds a continuous proof that found it clear. */
  static function continuouslyClear(route:JsonObject):Bool
    return route.object("continuous")?.bool("clear") == true;
  static function digest(bytes:Bytes):String {
    var hash = std.crypto.Sha256.digest(bytes), hex = new StringBuilder();
    for (i in 0...hash.length) hex.append(std.text.Format.hex(hash.get(i), 2));
    return hex.toString();
  }
  static function scaled(f:AssemblyFrame, s:Float):AssemblyFrame return new AssemblyFrame(f.x * s, f.y * s, f.z * s,
    f.qx, f.qy, f.qz, f.qw);
  static function transform(f:AssemblyFrame):Transform3 return Transform3.from(new Vec3(f.x, f.y, f.z),
    new Quat(f.qx, f.qy, f.qz, f.qw));
  static function pose(f:AssemblyFrame):Transform3 return new Transform3(f.x, f.y, f.z, f.qx,
    f.qy, f.qz, f.qw);
  static function pieces(scene:SceneArtifactData, ?overrideDoor:Bool):Array<RegisteredPiece> {
    var definition:AssemblyDefinition = AssemblyDefinitionFlattener.flatten(SceneDefinitions.of(scene));
    var state = new cadkit.modeling.AssemblyState(SceneDefinitions.of(scene), scene.assemblyState);
    if (overrideDoor != null && !overrideDoor) state.setJoint("door", 0);
    var physical = AssemblyPhysicalPartView.fromSceneArtifact(scene);
    var result:Array<RegisteredPiece> = [];
    for (o in definition.occurrences) {
      var component = [for (d in definition.definitions) if (d.id == o.definition) d][0];
      var part = [for (p in physical.parts) if (p.id == o.definition) p][0];
      var hulls = component.collisionHulls;
      if (hulls == null || hulls.length == 0) {
        var hull = part.collisionHull;
        if (hull == null) throw "Registered part has no collision hull: " + part.id;
        hulls = [hull];
      }
      for (i in 0...hulls.length) {
        result.push({
          name: o.id + (hulls.length > 1 ? '/piece$i' : ''),
          vertices: [for (value in hulls[i]) value * scene.metresPerUnit],
          frame: scaled(state.worldPose(o.id), scene.metresPerUnit)
        });
      }
    }
    return result;
  }
  static function box(w:Float, d:Float, h:Float):Array<Float> {
    var result:Array<Float> = [];
    for (x in [-w / 2, w / 2]) {
      for (y in [-d / 2, d / 2]) {
        for (z in [0.0, h]) {
          result.push(x);
          result.push(y);
          result.push(z);
        }
      }
    }
    return result;
  }
  static function readScene(file:String, expected:String):SceneArtifactData {
    var bytes = std.fs.Files.read(ROOT + "/" + file).unwrap();
    if (digest(bytes) != expected) throw "Changed registered fixture artifact: " + file;
    return SceneArtifact.decode(bytes);
  }
  public static function properties():Void {
    var raw = std.fs.Files.readText(ROOT + "/fixtures.json").unwrap(),
      data = StudyInput.parse(raw);
    var states = StudyInput.rows(data, "toolStates"), output:Array<JsonObject> = [];
    for (entry in states) {
      var scene = readScene(StudyInput.text(entry, "file"), StudyInput.text(entry, "sha256"));
      var physical = AssemblyPhysicalPartView.fromSceneArtifact(scene);
      var state = new cadkit.modeling.AssemblyState(SceneDefinitions.of(scene), scene.assemblyState);
      var definition = AssemblyDefinitionFlattener.flatten(SceneDefinitions.of(scene)), rows:Array<JsonObject> = [];
      for (o in definition.occurrences) {
        if (o.id.startsWith("tool/")) {
          var part = [for (p in physical.parts) if (p.id == o.definition) p][0];
          var scale = scene.metresPerUnit, baseMass = part.volume * part.density * Math.pow(scale, 3);
          var mass:Float = part.physicalMassKg ?? baseMass;
          var inertia = part.physicalInertiaKgM2;
          if (inertia == null) {
            inertia = [for (v in part.inertia) v * part.density * Math.pow(scale,
              5) * mass / baseMass];
          }
          rows.push(StudyReport.row([
            "id" => o.id,
            "massKg" => mass,
            "centerLocalMetres" => [for (v in part.centerOfMass) v * scale],
            "inertiaLocalKgM2" => inertia,
            "frameMetres" => scaled(state.worldPose(o.id), scale),
            "declaredMass" => part.physicalMassDeclared
          ]));
        }
      }
      output.push(StudyReport.row([
        "holding" => entry.field("holding"),
        "artifactSha256" => entry.field("sha256"),
        "parts" => rows
      ]));
    }
    var mill = readScene("mill.mtrg", StudyInput.text(data, "millArtifactSha256"));
    var stock = [for (p in AssemblyPhysicalPartView.fromSceneArtifact(mill).parts) if (p.id == "mill/stock") p][0];
    var unit = mill.metresPerUnit, geometricMass = stock.volume * stock.density * Math.pow(unit, 3);
    var stockMass:Float = stock.physicalMassKg ?? geometricMass;
    var stockInertia = stock.physicalInertiaKgM2;
    if (stockInertia == null) {
      stockInertia = [for (v in stock.inertia) v * stock.density * Math.pow(unit,
        5) * stockMass / geometricMass];
    }
    std.fs.Files.writeText(ROOT + "/tool-properties.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        fixtureSha256: std.crypto.Sha256.digest(Bytes.ofString(raw)).toHex(),
        states: output,
        stock: {
          massKg: stockMass,
          centerLocalMetres: [for (v in stock.centerOfMass) v * unit],
          inertiaLocalKgM2: stockInertia
        },
        scope: "Component declared/CAD masses and inertias; external air supply excluded; unmeasured hardware"
      }),
      "  ")).unwrap();
    println("Exported carried dual-tool component mass/inertia in all four jaw states");
  }
  public static function previews():Void {
    var fixtureText = std.fs.Files.readText(ROOT + "/fixtures.json").unwrap(),
      data = StudyInput.parse(fixtureText);
    var configText =
      std.fs.Files.readText(ReferenceAssetLocation.DIRECTORY + "/../tending-registration-config.json").unwrap(),
      config = StudyInput.parse(configText);
    var prefix = std.process.Environment.arguments().contains("--original-reference")
      ? "original-" : std.process.Environment.arguments().contains("--unrestricted-modified-reference")
      ? "unrestricted-" : "";
    var report = StudyInput.read(ROOT + "/" + prefix + "registration-planned.json");
    if (report.string("fixtureSha256") != std.crypto.Sha256.digest(Bytes.ofString(fixtureText)).toHex()
      || report.string("configSha256") != std.crypto.Sha256.digest(Bytes.ofString(configText)).toHex()) {
      throw "Stale registered cell review";
    }
    var models = StudyInput.rows(report, "models"),
      seats = StudyInput.rows(data, "traySeats"),
      frames = StudyInput.object(data, "frames");
    for (model in models) {
      var id = StudyInput.text(model, "model");
      if (model.string("sourceFingerprint")
        != ComparisonReview.fingerprint(ComparisonProject.source(id))) {
        throw "Changed registered arm";
      }
      var candidate = StudyInput.rows(model, "candidates")[0], poses = StudyInput.rows(candidate, "poses");
      var stage = [for (p in poses) if (p.string("name") == "outside staging"
        && p.string("channel") == "A" && StudyInput.has(p, "q")) p];
      var staged = stage.length > 0 ? StudyInput.numbers(stage[0], "q") : null;
      var q = staged ?? (id.startsWith("zeroerr") ? [
        0.2,
        -0.8,
        1.0,
        0.1,
        -0.6,
        0.2
      ] : [
        0.0,
        -1.0,
        1.3,
        -1.5,
        -1.0,
        0.0
      ]);
      RegisteredCellPreview.save(id,
        frameOf(candidate, "baseWorldMetres"),
        q,
        frameOf(frames, "toolMountZ"),
        frameOf(frames, "toolA"),
        StudyInput.number(config, "pedestalWidthMm") / 1000,
        seats);
    }
  }
  static function channel(value:String):String {
    if (value.contains("gripperA/")) return "A";
    if (value.contains("gripperB/")) return "B";
    if (value.endsWith("A") || value.endsWith("a")) return "A";
    if (value.endsWith("B") || value.endsWith("b")) return "B";
    throw "Unknown tending tool channel " + value;
  }
  public static function curveReview(worlds:Array<robotkit.collision.CollisionClearance>,
      path:Array<Array<Float>>):CurveProof {
    var knots = [for (i in 0...path.length) i * 1.0], zeros = [for (q in path) [for (_ in q) 0.0]];
    var curve = new motionkit.planner.JointPathSamples(knots, path, zeros, zeros), queries = 0;
    for (index in 0...worlds.length) {
      var proof:Null<motionkit.robot.JointCurveClearance> = null;
      try {
        proof = new motionkit.robot.JointCurveClearance(worlds[index],
          curve,
          [for (_ in 0...curve.jointCount) 1e-6],
          false);
        var clear = proof.check();
        queries += proof.queries;
        if (!clear) {
          return {
            clear: false,
            queries: queries,
            failedWorld: index,
            failedSpan: proof.failedSpan,
            violation: proof.failure,
            error: null
          };
        }
      } catch (error:Exception) return {
        clear: false,
        queries: queries,
        failedWorld: index,
        failedSpan: proof?.failedSpan ?? -1,
        violation: null,
        error: '$error'
      };
    }
    return {clear: true, queries: queries, failedWorld: -1, failedSpan: -1, violation: null, error: null};
  }
  public static function run():Void {
    var original = std.process.Environment.arguments().contains("--original-reference");
    var refining = std.process.Environment.arguments().contains("--refine-routes");
    if (refining && !original) throw "Route refinement is isolated to the original reference";
    var unrestricted = std.process.Environment.arguments().contains("--unrestricted-modified-reference");
    var numericOnly = std.process.Environment.arguments().contains("--numeric-only");
    var candidateIndex:Null<Int> = null;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--plan-candidate-index=")) {
        candidateIndex = (switch Int.parse(arg.substr(23).trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (candidateIndex == null
          || candidateIndex < 0 || candidateIndex > 8 || !original) {
          throw "Original candidate index must be 0..8";
        }
      }
    }
    if (numericOnly && !original) throw "Numeric control is isolated to the original reference";
    if (original && unrestricted) throw "Choose one isolated reference study";
    var reportStem = original ? (numericOnly ? "/original-numeric-registration"
      : "/original-registration") : unrestricted ? "/unrestricted-registration" : "/registration";
    var rawText = std.fs.Files.readText(ROOT + "/fixtures.json").unwrap(),
      data = StudyInput.parse(rawText);
    var configText =
      std.fs.Files.readText(ReferenceAssetLocation.DIRECTORY + "/../tending-registration-config.json").unwrap();
    if (data.string("configSha256")
      != std.crypto.Sha256.digest(Bytes.ofString(configText)).toHex()) {
      throw "Changed candidate registration inputs; rerun fixture export";
    }
    var config = StudyInput.parse(configText);
    var planning = std.process.Environment.arguments().contains("--plan-transfers") || refining;
    if (refining && (numericOnly || candidateIndex != null)) throw "Refine the selected original base only";
    if (candidateIndex != null
      && (!planning || numericOnly)) {
      throw "Candidate workers require ordinary original transfer planning";
    }
    var candidateCount = 1;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--plan-candidate-count=")) {
        var parsed = (switch Int.parse(arg.substr(23).trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (parsed == null || parsed < 1 || parsed > 9) throw "Planning candidate count must be 1..9";
        candidateCount = parsed;
      }
    }
    var selected:Null<String> = null, reused:Null<JsonObject> = null;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--registration-model=")) {
        selected =
          arg.substr(21);
      }
    }
    if (selected != null) {
      if (original || unrestricted) throw "Reference studies use isolated reports; omit --registration-model";
      if ((switch selected {
        case "zeroerr" | "ur5e" | "fairino5_v6": false;
        default: true;
      })) {
        throw "Unknown registration model";
      }
      reused = StudyInput.read(ROOT + (planning ? "/registration-planned.json" : "/registration-review.json"));
      if (reused.string("fixtureSha256") != std.crypto.Sha256.digest(Bytes.ofString(rawText)).toHex()
        || reused.string("configSha256") != std.crypto.Sha256
        .digest(Bytes.ofString(configText)).toHex()) {
        throw "Cannot reuse registration results with changed fixtures/configuration";
      }
    }
    var previous:Null<JsonObject> = null;
    if (planning) {
      previous = StudyInput.read(ROOT + reportStem + (refining ? "-planned.json" : "-review.json"));
      if (previous.string("fixtureSha256") != std.crypto.Sha256.digest(Bytes.ofString(rawText)).toHex()
        || previous.string("configSha256") != std.crypto.Sha256.digest(Bytes.ofString(configText)).toHex()) {
        throw "Run the current candidate registration scan before transfer planning";
      }
    }
    var mill = readScene("mill.mtrg", StudyInput.text(data, "millArtifactSha256"));
    var trays = readScene("trays.mtrg", StudyInput.text(data, "trayArtifactSha256"));
    var toolStates = StudyInput.rows(data, "toolStates"), frames = StudyInput.object(data, "frames");
    var tools:Map<String, Array<RegisteredPiece>> = [];
    for (entry in toolStates) {
      tools.set(StudyInput.text(entry, "holding"),
        [for (p in pieces(readScene(StudyInput.text(entry, "file"), StudyInput.text(entry, "sha256"))))
        if (p.name.startsWith("tool/"))
        p]);
    }
    var mount = frameOf(frames, "toolMountZ");
    var inverseMount = AssemblyFrames.inverse(scaled(mount, 0.001));
    var frameA = frameOf(frames, "toolA"), frameB = frameOf(frames, "toolB");
    var tcp:Map<String, AssemblyFrame> = [];
    function tcpOf(channel:String):AssemblyFrame {
      var frame = tcp.get(channel);
      if (frame == null) throw "No tool centre point for channel " + channel;
      return frame;
    }
    tcp.set("A", AssemblyFrames.compose(inverseMount, scaled(frameA, 0.001)));
    tcp.set("B", AssemblyFrames.compose(inverseMount, scaled(frameB, 0.001)));
    var graspLocal = frameOf(data, "graspLocal");
    var grasp = scaled(graspLocal, 0.001), inverseGrasp = AssemblyFrames.inverse(grasp);
    var approachMm = StudyInput.number(config, "approachMm"),
      clearanceLiftMm = StudyInput.number(config, "clearanceLiftMm"),
      pedestalWidthMm = StudyInput.number(config, "pedestalWidthMm");
    var seats = StudyInput.rows(data, "traySeats");
    var targets:Array<RegisteredTarget> = [];
    for (entry in seats) {
      var seat = frameOf(entry, "frame");
      var target = AssemblyFrames.compose(scaled(seat, 0.001), grasp);
      for (suffix in ["", "-approach", "-clearance"]) {
        var lift:Float = suffix == "" ? 0 : suffix == "-approach" ? approachMm : clearanceLiftMm;
        var lifted = AssemblyFrames.compose(AssemblyFrames.translation(0, 0, lift / 1000), target);
        targets.push({name: StudyInput.text(entry, "name") + suffix, frame: lifted});
      }
    }
    var load = frameOf(frames, "millLoad");
    var stock = frameOf(frames, "stock");
    for (station in ["vise", "vise-load"]) {
      var target = AssemblyFrames.compose(scaled(station == "vise" ? stock : load, 0.001), grasp);
      for (suffix in ["", "-approach"]) {
        var lift:Float = suffix == "" ? 0 : approachMm;
        targets.push({
          name: station + suffix,
          frame: AssemblyFrames.compose(AssemblyFrames.translation(0, 0, lift / 1000), target)
        });
      }
    }
    var staging = StudyInput.numbers(config, "stagingMm");
    var stageFrame = new AssemblyFrame(staging[0] / 1000, staging[1] / 1000, staging[2] / 1000, grasp.qx, grasp.qy,
      grasp.qz, grasp.qw);
    targets.push({name: "outside staging", frame: stageFrame});
    var environmentOpen = pieces(mill, true), environmentClosed = pieces(mill, false), trayGeometry = pieces(trays);
    var stockPiece = [for (p in environmentOpen) if (p.name == "mill/stock") p][0];
    var candidates = StudyInput.table(config, "baseCandidatesMm");
    var transfers = StudyInput.rows(data, "transfers");
    var reports:Array<JsonObject> = [];
    for (id in (original ? ["zeroerr-original"] : unrestricted ? ["zeroerr-unrestricted"] : [
      "zeroerr",
      "ur5e",
      "fairino5_v6"
    ])) {
      var source = ComparisonProject.source(id), sourceHash = ComparisonReview.fingerprint(source);
      if ((original || unrestricted) && candidateIndex == null
        && !refining) {
        std.fs.Files.write(ROOT + "/" + id + "-study-source.mtrg",
          SceneArtifact.encode(source)).unwrap();
      }
      if (reused != null && selected != id) {
        var oldModels = StudyInput.rows(reused, "models");
        var old = [for (m in oldModels) if (m.string("model") == id) m];
        if (old.length != 1
          || old[0].string("sourceFingerprint") != sourceHash) {
          throw "Cannot reuse changed model: " + id;
        }
        reports.push(old[0]);
        continue;
      }
      var converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(source),
        AssemblyPhysicalPartView.fromSceneArtifact(source));
      var flange = [for (f in converted.model.frames) if (f.name.endsWith(" robot flange")) f][0];
      for (joint in converted.model.joints) {
        if (joint.limits.lower < -1e8 || joint.limits.upper > 1e8) {
          joint.limits.lower = -Math.PI;
          joint.limits.upper = Math.PI;
        }
      }
      var flangePose:AssemblyFrame = new AssemblyFrame(flange.position[0], flange.position[1], flange.position[2],
        flange.rotation[0], flange.rotation[1], flange.rotation[2], flange.rotation[3]);
      var arms:Map<String, Manipulator> = [], solvers:Map<String, ReferenceKinematics> = [];
      var numerical:Map<String, motionkit.robot.ManipulatorKinematics> = [];
      for (c in ["A", "B"]) {
        var arm = new Manipulator(converted.model, converted.model.links[0].id, flange.id, transform(tcpOf(c)));
        arms.set(c, arm);
        solvers.set(c, new ReferenceKinematics(arm));
        if (numericOnly) numerical.set(c, new motionkit.robot.ManipulatorKinematics(arm));
      }
      var modelReports:Array<RegisteredCandidate> = [];
      var scanCandidates = candidates;
      if (previous != null) {
        var models = StudyInput.rows(previous, "models");
        var model = [for (m in models) if (m.string("model") == id) m][0];
        if (model.string("sourceFingerprint") != sourceHash) throw "Changed arm since candidate scan";
        var choices = StudyInput.rows(model, "candidates");
        function score(choice:JsonObject):Int {
          var clear = 0;
          for (route in StudyInput.rows(choice, "routes")) {
            var states = StudyInput.rows(route, "states");
            if (states.length == 4 && [for (s in states) if (s.bool("clear") == true) s].length == 4) clear++;
          }
          return clear * 1000 + StudyInput.number(choice, "clearPoses").toInt();
        }
        if (!refining) choices.sort((a, b) -> score(b) - score(a));
        scanCandidates = [];
        var first = candidateIndex ?? 0;
        for (choice in choices.slice(first, candidateIndex == null ? candidateCount : first + 1)) {
          var base = frameOf(choice, "baseWorldMetres");
          scanCandidates.push([base.x * 1000, base.y * 1000, base.z * 1000]);
        }
      }
      var roadmap = new OriginalRouteRefinement();
      for (candidate in scanCandidates) {
        var yaw = StudyInput.number(config, "baseYawRad");
        var base = new AssemblyFrame(candidate[0] / 1000, candidate[1] / 1000, candidate[2] / 1000, 0.0, 0.0,
          Math.sin(yaw / 2), Math.cos(yaw / 2));
        var baseInverse = AssemblyFrames.inverse(base);
        var reference = id.startsWith("zeroerr") ? [0.2, -0.8, 1.0, 0.1, -0.6, 0.2] : [
          0.0,
          -1.0,
          1.3,
          -1.5,
          -1.0,
          0.0
        ];
        var worlds:Map<String, robotkit.collision.CollisionClearance> = [];
        var rigidContacts:Array<JsonObject> = [];
        // Physical worlds include open/loaded jaws, both possible payloads, and
        // all other tray pockets occupied as a conservative inventory envelope.
        function world(door:String, holding:String):robotkit.collision.CollisionClearance {
          var key = door + "/" + holding, existing = worlds.get(key);
          if (existing != null) return existing;
          var arm = arms.get("A"), held = tools.get(holding);
          if (arm == null || held == null) throw "No registered arm or tool state for holding " + holding;
          var builder = new CollisionSceneBuilder(arm,
            reference,
            id,
            StudyInput.number(config, "collisionMarginMetres"));
          var geometry = (door == "Open" ? environmentOpen : environmentClosed).concat(trayGeometry);
          for (piece in geometry) {
            if (piece.name != "mill/stock") {
              builder.add("fixture/" + piece.name,
                Fixture,
                piece.vertices,
                transform(AssemblyFrames.compose(baseInverse, piece.frame)));
            }
          }
          builder.add("seated/mill-stock",
            Loose,
            stockPiece.vertices,
            transform(AssemblyFrames.compose(baseInverse, stockPiece.frame)));
          for (piece in held) {
            var local = AssemblyFrames.compose(flangePose, AssemblyFrames.compose(inverseMount, piece.frame));
            var member = piece.name.contains("gripperA/finger") ? "fingers/A" : piece.name.contains("gripperB/finger")
              ? "fingers/B" : "dual-tool";
            builder.add("dual/" + piece.name,
              Mechanism(id, flange.link.id),
              piece.vertices,
              transform(local),
              true,
              member);
          }
          for (c in ["A", "B"]) {
            if (holding.contains(c)) {
              var local = AssemblyFrames.compose(flangePose, AssemblyFrames.compose(tcpOf(c), inverseGrasp));
              builder.add("held/" + c,
                Held(id, flange.link.id),
                stockPiece.vertices,
                transform(local),
                false,
                "held/" + c);
              var fingers = [for (object in builder.description.objects)
                if (object.name.startsWith("dual/tool/gripper" + c + "/finger")) object.name];
              builder.payload("held/" + c,
                fingers,
                collisionkit.CollisionPairRule.Touch,
                collisionkit.CollisionPairStatus.DeclaredContact,
                0);
            }
          }
          for (entry in seats) {
            var frame = frameOf(entry, "frame");
            builder.add("seated/" + StudyInput.text(entry, "name"),
              Loose,
              stockPiece.vertices,
              transform(AssemblyFrames.compose(baseInverse, scaled(frame, 0.001))));
          }
          builder.add("pedestal",
            Fixture,
            box(pedestalWidthMm / 1000, pedestalWidthMm / 1000, candidate[2] / 1000),
            transform(AssemblyFrames.compose(baseInverse,
            new AssemblyFrame(base.x, base.y, 0.0, 0.0, 0.0, 0.0, 1.0))));
          var result = builder.clearance(() -> new collisionkit.native.NativeCollisionWorld());
          for (c in ["A", "B"]) {
            if (holding.contains(c)) {
              var contacts = [for (object in builder.description.objects) if (object.member
                == "fingers/" + c) object.name];
              if (contacts.length < 2) throw "Rigid grasp needs both modelled fingers";
              var distances:Array<Float> = [];
              for (contact in contacts) {
                var distance = result.distanceBetween(reference, "held/" + c, contact);
                if (distance < -1e-8 || distance > 1e-6) {
                  throw "Held blank does not touch its intended rigid finger: "
                    + contact + " distance=" + distance;
                }
                distances.push(distance);
              }
              // Both groups have constant offsets on the same flange link. Their
              // relative transform is invariant for every arm configuration and
              // every lowered arm trajectory. Validate contact once, then exempt
              // exactly these finger/blank pairs from independent motion inflation.
              result.apply(robotkit.manipulation.ClearanceChange.OpenWindow("held/" + c,
                "fingers/" + c, null), reference);
              rigidContacts.push(StudyReport.row([
                "world" => key,
                "holding" => holding,
                "channel" => c,
                "carrier" => flange.link.id,
                "contacts" => contacts,
                "distancesMetres" => distances,
                "reason"
                  => "Validated zero-penetration contacts at invariant relative transforms; ideal rigid grasp assumption"
              ]));
            }
          }
          worlds.set(key, result);
          return result;
        }
        var baseline = (refining
          && previous != null) ? StudyInput.rows(StudyInput.rows(previous, "models")[0], "candidates")[0] : null;
        var solved:Array<RegisteredPose> = [];
        if (baseline != null) {
          for (p in StudyInput.rows(baseline, "poses")) {
            solved.push({
              name: StudyInput.text(p, "name"),
              channel: StudyInput.text(p, "channel"),
              q: StudyInput.optionalNumbers(p, "q"),
              reason: StudyInput.text(p, "reason"),
              witness: p.field("witness") ?? JsonValue.Null,
              yawRad: StudyInput.number(p, "yawRad")
            });
          }
        }
        if (!refining) {
          for (target in targets) {
            for (c in ["A", "B"]) {
              var available = solvers.get(c);
              if (available == null) throw "No solver for channel " + c;
              var solver:Null<motionkit.robot.ManipulatorKinematics> = numericOnly ? numerical.get(c) : available;
              if (solver == null) throw "No numerical solver for channel " + c;
              var exact:Null<motionkit.robot.EaikKinematics> = numericOnly ? null : available.exact;
              var solution:Null<Array<Float>> = null, reason = "unreachable_from_study_seeds", witness = JsonValue.Null;
              var solutionYaw = 0.0;
              for (roll in [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2]) {
                var orientation = AssemblyFrames.compose(new AssemblyFrame(0.0, 0.0, 0.0, 0.0, 0.0, Math.sin(roll / 2),
                  Math.cos(roll / 2)),
                  new AssemblyFrame(0.0, 0.0, 0.0, target.frame.qx, target.frame.qy, target.frame.qz, target.frame.qw));
                var rolled = new AssemblyFrame(target.frame.x, target.frame.y, target.frame.z, orientation.qx,
                  orientation.qy, orientation.qz, orientation.qw);
                var wanted = pose(AssemblyFrames.compose(baseInverse, rolled));
                var tolerance = new IkTolerance(1e-6, 1e-6, 400, 0.005);
                var options:Array<Array<Float>> = exact == null ? solver.sampleCandidates(wanted,
                  8, tolerance) : [for (branch in exact.branches(wanted,
                  reference)) branch.q];
                if (options.length == 0) {
                  for (seed in [
                    reference,
                    [1.7, 0.6, 0.5, 2.6, -1.57, 1.4],
                    [-1.7, 0.6, 0.5, 2.6, -1.57, -1.4]
                  ]) {
                    var q = solver.solvePose(wanted, seed, tolerance);
                    if (q != null) options.push(q);
                  }
                }
                var freeTransfer = target.name.endsWith("-approach") || target.name.endsWith("-clearance")
                  || target.name == "outside staging";
                for (q in options) {
                  var actual = solver.forward(q);
                  if (PoseMath.distance(actual,
                    wanted) > 1e-6 || PoseMath.angle(actual, wanted) > 1e-6) {
                    throw "Registered IK residual";
                  }
                  var clear = true;
                  for (holding in (freeTransfer ? ["empty", "A", "B", "AB"] : ["empty"])) {
                    var found = world(target.name.startsWith("vise") ? "Open" : "Closed", holding).violation(q);
                    if (found != null) {
                      clear = false;
                      reason = "collision";
                      witness = JsonValue.Object(StudyReport.row([
                        "holding" => holding,
                        "a" => found.a,
                        "b" => found.b,
                        "distance" => found.distance,
                        "required" => found.required
                      ]));
                      break;
                    }
                  }
                  if (clear) {
                    solution = q;
                    solutionYaw = roll;
                    reason = freeTransfer ? "all_holding_states_clear" : "empty_tool_contact_pose_clear";
                    break;
                  }
                }
                if (solution != null) break;
              }
              solved.push({
                name: target.name,
                channel: c,
                q: solution,
                reason: reason,
                witness: witness,
                yawRad: solutionYaw
              });
            }
          }
        }
        var waypointPool:Array<Array<Float>> = [], portal:Null<JsonObject> = null, branchReviews:Array<JsonObject> = [];
        if (baseline != null) {
          for (spec in [
            {station: "outfeed-0-1", channel: "B", from: "A"},
            {station: "outfeed-0-2", channel: "A", from: "B"}
          ]) {
            var upper = [for (p in solved) if (p.name == spec.station + "-clearance"
              && p.channel == spec.channel) p][0];
            var lower = [for (p in solved) if (p.name == spec.station + "-approach" && p.channel == spec.channel) p][0];
            var stage = [for (p in solved) if (p.name == "outside staging" && p.channel == spec.from) p][0];
            var upperQ = upper.q, lowerQ = lower.q, stageQ = stage.q, solver = solvers.get(spec.channel);
            if (upperQ == null || lowerQ == null || stageQ == null || solver == null)
              throw "Outfeed refinement needs solved poses for " + spec.station;
            var oldUpper = upperQ.copy(), oldLower = lowerQ.copy();
            var selection = OriginalOutfeedBranches.select(solver,
              stageQ,
              upperQ,
              lowerQ,
              [for (holding in ["empty", "A", "B", "AB"]) world("Closed", holding)]);
            var chosen = selection.clearance;
            if (chosen != null) {
              upper.q = chosen;
              lower.q = selection.approach;
            }
            branchReviews.push(StudyReport.row([
              "station" => spec.station,
              "channel" => spec.channel,
              "originalClearance" => oldUpper,
              "originalApproach" => oldLower,
              "selection" => selection.report
            ]));
            println("Original outfeed branch selection " + spec.station + ": " + (selection.clearance
              != null ? "both segments clear" : "unproven"));
            _ = std.io.Stdio.stdout().flush();
          }
          for (p in solved) {
            if (p.name.endsWith("-approach") || p.name.endsWith("-clearance")
              || p.name == "outside staging") {
              var q = p.q;
              if (q != null) waypointPool.push(q);
            }
          }
          var goals:Map<String, Array<Float>> = [];
          for (p in solved) {
            if (p.name == "vise-approach" && p.q != null) goals.set(p.channel, p.q);
          }
          var generated = OriginalPortalWaypoints.generate(solvers,
            goals,
            base,
            [for (holding in ["empty", "A", "B", "AB"]) world("Open", holding)]);
          portal = generated.report;
          for (q in generated.points) waypointPool.push(q);
          println("Original front-entry waypoint IK: " + generated.points.length + " clear configurations");
          _ = std.io.Stdio.stdout().flush();
          for (r in StudyInput.rows(baseline, "routes")) {
            if (continuouslyClear(r)) {
              for (q in StudyInput.table(r, "path")) waypointPool.push(q);
            }
          }
        }
        var routes:Array<JsonObject> = [];
        for (request in transfers) {
          var c = channel(StudyInput.text(request, "tool")), fromC = channel(StudyInput.text(request, "fromTool"));
          var fromName = StudyInput.text(request, "fromPose"),
            toName = StudyInput.text(request, "toPose"),
            door = StudyInput.text(request, "door");
          var from = [for (p in solved) if (p.name == fromName && p.channel == fromC) p];
          var to = [for (p in solved) if (p.name == toName && p.channel == c) p];
          var parked = [for (p in solved) if (p.name == "outside staging" && p.channel == fromC) p];
          var start:Null<Array<Float>> = fromName == "ready" ? (parked.length == 0 ? null : parked[0].q) : from.length
            == 0 ? null : from[0].q;
          var end:Null<Array<Float>> = to.length == 0 ? null : to[0].q;
          var states:Array<JsonObject> = [];
          if (!refining && start != null && end != null) {
            for (holding in ["empty", "A", "B", "AB"]) {
              var clearance = world(door, holding), violation:Null<JsonObject> = null;
              for (index in 0...33) {
                var u = index / 32.0, blend = 10 * u * u * u - 15 * u * u * u * u + 6 * u * u * u * u * u;
                var q = [for (j in 0...6) start[j] + blend * (end[j] - start[j])];
                var found = clearance.violation(q);
                if (found != null) {
                  violation = StudyReport.row([
                    "sample" => index,
                    "a" => found.a,
                    "b" => found.b,
                    "distance" => found.distance,
                    "required" => found.required
                  ]);
                  break;
                }
              }
              states.push(StudyReport.row(["holding" => holding, "clear" => violation == null,
                "violation" => violation]));
            }
          }
          var routePath:Null<Array<Array<Float>>> = null, proof = JsonValue.Null, planner:Null<JsonObject> = null;
          if (baseline != null) {
            var old = StudyInput.rows(baseline, "routes")[routes.length];
            states = StudyInput.rows(old, "states");
            var checks = [for (holding in ["empty", "A", "B", "AB"]) world(door, holding)];
            if (continuouslyClear(old)) {
              if (start == null || end == null) throw "Previously clear original route lost an endpoint pose";
              routePath = StudyInput.table(old, "path");
              routePath[0] = start;
              routePath[routePath.length - 1] = end;
              var review = curveReview(checks, routePath);
              proof = json(review);
              if (!review.clear) throw "Previously clear original route failed fresh review";
              planner = StudyReport.row(["method" => "baseline_path_freshly_rechecked"]);
            } else if (start != null && end != null) {
              routePath = [start, end];
              var review = curveReview(checks, routePath);
              proof = json(review);
              if (review.clear) {
                planner = StudyReport.row(["method" => "compatible_endpoint_branches"]);
              }
              else {
                var improved = roadmap.refine(door, checks, start, end, waypointPool);
                routePath = improved.path;
                proof = improved.continuous == null ? old.field("continuous") ?? JsonValue.Null
                  : json(improved.continuous);
                planner = improved.planner;
              }
            }
            println("Original route " + routes.length + ": " + (proof.field("clear")?.asBool()
              == true ? "continuously clear" : "unproven") + "; " + roadmap.edgeChecks + " distinct roadmap edges");
            _ = std.io.Stdio.stdout().flush();
          }
          if (planning && !refining && start != null && end != null) {
            var checks = [for (holding in ["empty", "A", "B", "AB"]) world(door, holding)];
            var arm = arms.get("A");
            if (arm == null) throw "No registered arm for channel A";
            var space = new RegisteredRouteSpace(arm, checks);
            if (space.invalid(start) == null && space.invalid(end) == null) {
              routePath = [start, end];
              var review = curveReview(checks, routePath);
              proof = json(review);
              if (!review.clear) {
                var search = new motionkit.planner.RrtConnect(space, 20261016 + routes.length) {
                  maxIterations = 256,
                  shortcutRounds = 16,
                  visibilityCheckLimit = 128
                };
                var result = search.plan(start, end);
                planner = StudyReport.row([
                  "iterations" => result.iterations,
                  "nodes" => result.nodes,
                  "edgeChecks" => result.edgeChecks,
                  "failure" => result.failure
                ]);
                routePath = result.waypoints;
                if (routePath != null) proof = json(curveReview(checks, routePath));
              }
            } else {
              proof = JsonValue.Object(StudyReport.row([
                "clear" => false,
                "error" => "A selected endpoint fails one required physical state"
              ]));
            }
          }
          routes.push(StudyReport.row([
            "station" => request.field("station"),
            "tool" => c,
            "fromTool" => fromC,
            "fromPose" => fromName,
            "toPose" => toName,
            "door" => door,
            "status" => start == null || end == null ? "endpoint_unproven" : "sampled_joint_route_reviewed",
            "states" => states,
            "path" => routePath,
            "continuous" => proof,
            "planner" => planner
          ]));
          if (refining) {
            std.fs.Files.writeText(ROOT + "/original-refinement-progress.json",
              std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
                routes: routes,
                edgeChecks: roadmap.edgeChecks,
                cacheHits: roadmap.cacheHits
              }),
              "  ")).unwrap();
          }
        }
        for (value in worlds) value.world.dispose();
        var report:RegisteredCandidate = {
          baseWorldMetres: base,
          poses: solved,
          routes: routes,
          rigidGraspContacts: rigidContacts,
          portalWaypoints: portal,
          outfeedBranchReviews: branchReviews,
          clearPoses: [for (p in solved) if (p.q != null) p].length,
          totalPoses: solved.length,
          reviewedRoutes: [for (r in routes) if (r.string("status") == "sampled_joint_route_reviewed") r].length
        };
        modelReports.push(report);
        std.fs.Files.writeText(ROOT + "/" + id + (refining ? "-refinement" : "") + (numericOnly ? "-numeric" : "")
          + (candidateIndex == null
          ? "" : "-candidate" + candidateIndex) + (planning ? "-planned-progress.json" : "-registration-progress.json"),
          std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
            model: id,
            sourceFingerprint: sourceHash,
            fixtureSha256: std.crypto.Sha256.digest(Bytes.ofString(rawText)).toHex(),
            configSha256: std.crypto.Sha256.digest(Bytes.ofString(configText)).toHex(),
            candidates: modelReports
          }),
          "  ")).unwrap();
        println(id + " registration base " + candidate + ": " + report.clearPoses + "/"
          + report.totalPoses + " target poses; " + report.reviewedRoutes + "/" + routes.length + " sampled routes");
        _ = std.io.Stdio.stdout().flush();
      }
      var examined:Array<JsonObject> = [];
      if (planning) {
        function continuousCount(candidate:RegisteredCandidate):Int
          return [for (route in candidate.routes) if (continuouslyClear(route)) route].length;
        examined = [for (candidate in modelReports) StudyReport.row([
          "baseWorldMetres" => candidate.baseWorldMetres, "continuousRoutes" => continuousCount(candidate),
          "clearPoses" => candidate.clearPoses, "reviewedRoutes" => candidate.reviewedRoutes
        ])];
        modelReports.sort((a,
          b) -> (continuousCount(b) - continuousCount(a)) * 1000 + b.clearPoses
          - a.clearPoses);
        modelReports = [modelReports[0]];
        var best = modelReports[0];
        var stage = [for (p in best.poses) if (p.name == "outside staging" && p.channel == "A" && p.q != null) p];
        var staged = stage.length > 0 ? stage[0].q : null;
        var visible = staged ?? (id.startsWith("zeroerr") ? [
          0.2,
          -0.8,
          1.0,
          0.1,
          -0.6,
          0.2
        ] : [
          0.0,
          -1.0,
          1.3,
          -1.5,
          -1.0,
          0.0
        ]);
        if (candidateIndex == null && !refining) {
          RegisteredCellPreview.save(id,
            best.baseWorldMetres,
            visible,
            mount,
            frameA,
            pedestalWidthMm / 1000,
            seats);
        }
      }
      var selectedSolver = solvers.get("A");
      if (selectedSolver == null) throw "No solver for channel A";
      reports.push(StudyReport.row([
        "model" => id,
        "sourceFingerprint" => sourceHash,
        "candidates" => modelReports,
        "examinedCandidates" => examined,
        "solverMode" => numericOnly
          ? "numeric_only_control" : selectedSolver.exact == null
          ? "numeric_fallback" : "analytic_with_numeric_fallback",
        "unsupportedDiagnostic" => selectedSolver.unsupportedDiagnostic
      ]));
    }
    std.fs.Files.writeText(ROOT + reportStem + (refining ? "-refinement" : "") + (candidateIndex
      == null ? "" : "-candidate" + candidateIndex) + (planning ? "-planned.json" : "-review.json"),
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        status: "candidate_review_not_cell_certificate",
        fixtureSha256: std.crypto.Sha256.digest(Bytes.ofString(rawText)).toHex(),
        configSha256: std.crypto.Sha256.digest(Bytes.ofString(configText)).toHex(),
        models: reports,
        baselineSha256: refining
          ? digest(std.fs.Files.read(ROOT + "/original-registration-planned.json").unwrap()) : null,
        refinementProducerSha256: refining
          ? digest(std.fs.Files.read(ReferenceAssetLocation.DIRECTORY + "/../OriginalRouteRefinement.hx").unwrap())
          : null,
        outfeedProducerSha256: refining
          ? digest(std.fs.Files.read(ReferenceAssetLocation.DIRECTORY + "/../OriginalOutfeedBranches.hx").unwrap())
          : null,
        portalProducerSha256: refining
          ? digest(std.fs.Files.read(ReferenceAssetLocation.DIRECTORY + "/../OriginalPortalWaypoints.hx").unwrap())
          : null,
        registrationProducerSha256: refining
          ? digest(std.fs.Files.read(ReferenceAssetLocation.DIRECTORY + "/../CellRegistration.hx").unwrap()) : null,
        scope: "Current CAD fixtures and dual gripper; nine proposed bases, or best per model for planning; source 23 transfer requests; empty/A/B/AB jaw and payload states. 33 quintic route samples; optional continuous proof and bounded RRT. Standard articulation exclusions. All tray pockets and mill stock conservatively present. No physical mount qualification, contact insertion, thermal or hardware qualification."
      }),
      "  ")).unwrap();
  }
}
