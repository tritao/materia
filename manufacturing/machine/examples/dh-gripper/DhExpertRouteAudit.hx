import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.robotics.CobotArm;
import materia.project.SceneArtifact;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

/** Exact static service CAD at previously solved tending joint configurations.
    Does not inherit their collision verdicts or claim a new reach certificate. */
class DhExpertRouteAudit {
  static var boundsCache:Map<Shape, {low:Vector, high:Vector}> = Map();
  static function bounds(s:Shape):{low:Vector, high:Vector} {
    var b = boundsCache.get(s);
    if (b != null) return b;
    final raw = s.bounds();
    b = {low: Vector.fromNative(raw.get_min()), high: Vector.fromNative(raw.get_max())};
    boundsCache.set(s, b);
    return b;
  }
  static function bound(a:Shape, b:Shape):Float {
    final x = bounds(a);
    final y = bounds(b);
    final dx = Math.max(0, Math.max(x.low.x - y.high.x, y.low.x - x.high.x));
    final dy = Math.max(0,
      Math.max(x.low.y - y.high.y, y.low.y - x.high.y));
    final dz = Math.max(0,
      Math.max(x.low.z - y.high.z, y.low.z - x.high.z));
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }
  static function hashFile(path:String):String {
    final bytes = std.crypto.Sha256.digest(std.fs.Files.read(path).unwrap());
    final out = StringBuilder();
    for (i in 0...bytes.length) out.append(std.text.Format.hex(bytes.get(i), 2));
    return out.toString();
  }
  static function n(v:Null<JsonValue>):Float return v == null ? Float.NaN : v.asNumber() ?? Float.NaN;
  static function f(v:Null<JsonObject>):AssemblyFrame {
    if (v == null) throw "Access report is missing a pose";
    return AssemblyFrame(n(v.field("x")), n(v.field("y")), n(v.field("z")), n(v.field("qx")), n(v.field("qy")),
      n(v.field("qz")), n(v.field("qw")));
  }
  static function place(s:Shape, p:AssemblyFrame):Shape {
    final r = AssemblyFrames.toRotationMatrix(p);
    final result = Location(Plane(Vector(p.x, p.y, p.z),
      Vector(r[0], r[3], r[6]),
      Vector(r[2], r[5], r[8]))).apply(s);
    final b = bounds(s);
    var low = Vector(Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY);
    var high = Vector(Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY);
    for (x in [b.low.x, b.high.x]) {
      for (y in [b.low.y, b.high.y]) {
        for (z in [b.low.z, b.high.z]) {
          final v = AssemblyFrames.transformPoint(p, x, y, z);
          low = Vector(Math.min(low.x, v.x), Math.min(low.y, v.y), Math.min(low.z, v.z));
          high = Vector(Math.max(high.x, v.x), Math.max(high.y, v.y), Math.max(high.z, v.z));
        }
      }
    }
    boundsCache.set(result, {low: low, high: high});
    return result;
  }
  public static function main():Void {
    final directory = DhGripperPreview.directory() + "/build/expert";
    final viseAccess = std.process.Environment.arguments().contains("--vise-access");
    final currentAccess = viseAccess || std.process.Environment.arguments().contains("--current-access");
    final sourceReport = DhGripperPreview.directory() + "/../../tests/machine-tending/build/" + (if (viseAccess)
      "electric-expert-vise" else if (currentAccess) "electric-expert-access" else "electric-access") + "/report.json";
    final armDirectory = if (viseAccess) "robot-source-vise" else if (currentAccess) "robot-source-current"
      else "robot-source";
    final text = std.fs.Files.readText(sourceReport).unwrap();
    final report = materia.cad.parametric.DocumentCodec.parseJsonObject(text);
    final rows = report.array("results");
    if (rows == null) throw "Access report has no results";
    if (currentAccess && std.process.Environment.arguments().contains("--approved-only")) {
      final provenance = report.object("provenance");
      if (provenance == null || provenance.string("toolSha256") != hashFile(directory
        + "/dual-expert-tool.mtrg")) {
        throw "Access approvals were computed for different tool geometry; rerun Expert access study";
      }
    }
    final arm = CobotArm(Reach1300);
    final model = AssemblyModel("mm");
    arm.addTo(model, "");
    final state = model.initialState("expert-service-audit");
    final placement = f(report.object("armPlacement"));
    final services:Array<{id:String, shape:Shape}> = [];
    final sourceHashes:Array<{id:String, sha256:String}> = [];
    for (file in [for (_e in std.fs.Files.list(directory).unwrap()) _e.name]) {
      if (file.endsWith(".step")) {
        services.push({id: file.removeSuffix(".step"), shape: Shape.importStep(directory + "/" + file)});
        sourceHashes.push({id: file, sha256: hashFile(directory + "/" + file)});
      }
    }
    final checks:Array<{
      pose:String,
      service:String,
      arm:String,
      distanceMm:Float,
      distanceKind:String,
      overlapMm3:Float
    }> = [];
    if (std.process.Environment.arguments().contains("--poses-only")) {
      final prior =
        materia.cad.parametric.DocumentCodec
        .parseJsonObject(std.fs.Files.readText(directory + "/tool-cad-audit.json").unwrap());
      if (prior.string("sourceSceneSha256") != hashFile(directory
        + "/dual-expert-tool.mtrg")) {
        throw "Retained tool audit does not match current Expert scene";
      }
    } else {
      // Independently check the installed service against actual retained tool CAD at three jaw openings.
      final toolScene = SceneArtifact.decode(std.fs.Files.read(directory + "/dual-expert-tool.mtrg").unwrap());
      final toolDefinition = toolScene.assemblyDefinition;
      if (toolDefinition == null) throw "Retained Expert scene is missing assembly definition";
      final ts = AssemblyState(toolDefinition, toolScene.assemblyState);
      final toolCad = Map<String, Shape>();
      final toolChecks:Array<{
        openingMm:Float,
        service:String,
        tool:String,
        distanceMm:Float,
        distanceKind:String,
        overlapMm3:Float
      }> = [];
      for (opening in [0.0, 17.0, 25.0]) {
        println("Checking retained tool at opening " + opening);
        _ = std.io.Stdio.stdout().flush();
        ts.setJoint("a-" + DhGripperJaws.MASTER, opening);
        ts.setJoint("b-" + DhGripperJaws.MASTER, opening);
        for (o in toolDefinition.occurrences) {
          if (opening > 0
            && (o.id == "adapter" || o.id.endsWith("pgc-140-50") || o.id.endsWith("blank-60"))) {
            continue;
          }
          var file = o.id == "adapter" ? "/build/dual/adapter.step" : "";
          if (o.id.startsWith("a-") || o.id.startsWith("b-")) {
            final local = o.id.startsWith("a-") ? o.id.removePrefix("a-") : o.id.removePrefix("b-");
            if (local == "blank-60") file = "/build/blank-60-local.step";
            if (local == "pgc-140-50") file = "/build/pgc-140-50-local.step";
            if (local == "jaw-left" || local == "jaw-right") file = "/build/" + local + ".step";
            if (local == "finger-left" || local == "finger-right") file = "/build/cnc-aluminium/" + local + ".step";
          }
          if (file == "") continue;
          var raw = toolCad.get(file);
          if (raw == null) {
            raw = Shape.importStep(DhGripperPreview.directory() + file);
            toolCad.set(file, raw);
          }
          final target = place(raw, ts.worldPose(o.id));
          for (s in services) {
            final lower = bound(s.shape, target);
            final gap = lower > 5 ? lower : s.shape.distance(target);
            var volume = 0.0;
            if (gap < 0.01) {
              final c = s.shape.common(target);
              if (c.subshapeCount(CadKit.ShapeKind.Solid) > 0) volume = c.volume();
              c.close();
            }
            toolChecks.push({
              openingMm: opening,
              service: s.id,
              tool: o.id,
              distanceMm: gap,
              distanceKind: lower > 5 ? "bounds lower limit" : "exact CAD",
              overlapMm3: volume
            });
          }
          target.close();
        }
      }
      for (raw in toolCad) raw.close();
      std.fs.Files.writeText(directory + "/tool-cad-audit.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          sourceSceneSha256: hashFile(directory + "/dual-expert-tool.mtrg"),
          scope: "Retained tool CAD at three jaw openings; supplier housing is a surface reference",
          checks: toolChecks
        }),
        "  ")).unwrap();
    }
    if (std.process.Environment.arguments().contains("--tool-only")) {
      for (s in services) s.shape.close();
      println("Retained tool CAD audit complete");
      return;
    }
    final armParts:Array<{id:String, shape:Shape}> = [];
    final armHashes:Array<{id:String, sha256:String}> = [];
    std.fs.Files.createDirectory(directory + "/" + armDirectory).unwrap();
    for (e in arm.components()) {
      if (e.id != "powerSupply" && !e.id.startsWith("driver")) {
        final p = e.component.geometry();
        std.fs.Files
          .createDirectory(({final _p = std.fs.Path.of(directory + "/" + armDirectory + "/" + e.id + ".step").parent();
        _p?.toString() ?? "";
        })).unwrap();
        p.exportStep(directory + "/" + armDirectory + "/" + e.id + ".step");
        armHashes.push({id: e.id, sha256: hashFile(directory + "/" + armDirectory + "/" + e.id + ".step")});
        armParts.push({id: e.id, shape: p.shape.cloneShape()});
        p.close();
      }
    }
    final used = Map<String, Bool>();
    var count = 0;
    final configurations:Array<{pose:String, q:Array<Float>, wrist:AssemblyFrame}> = [];
    for (rowValue in rows) {
      final row = rowValue.asObject();
      if (row == null) throw "Access report result is not an object";
      if (!std.process.Environment.arguments().contains("--all-profiles")
        && row.string("profile") != "tending-top-entry") {
        continue;
      }
      final q = row.array("q");
      if (q == null) throw "Access report result has no joints";
      if (q.length != 6) continue;
      if (std.process.Environment.arguments().contains("--approved-only")
        && (row.bool("geometricClear") != true
        || row.string("ikStatus") != "sampled route solved and clear")) {
        continue;
      }
      final key = materia.project.CanonicalJson.writeJson(JsonValue.List(q));
      if (used.exists(key)) continue;
      used.set(key, true);
      count++;
      for (i in 0...6) state.setJoint('j${i+1}', n(q[i]));
      final wrist = AssemblyFrames.compose(placement, state.worldPose("toolFlange"));
      if (currentAccess && std.process.Environment.arguments().contains("--approved-only")) {
        final wanted = f(row.object("wrist"));
        final dx = wrist.x - wanted.x;
        final dy = wrist.y - wanted.y;
        final dz = wrist.z - wanted.z;
        final dot = Math.abs(wrist.qx * wanted.qx + wrist.qy * wanted.qy + wrist.qz * wanted.qz + wrist.qw * wanted.qw);
        if (Math.sqrt(dx * dx + dy * dy + dz * dz) > 0.06 || 2 * Math.acos(Math.min(1,
          dot)) > 0.0003) {
          throw "Saved approved joints no longer reach the source wrist pose";
        }
      }
      final name = '${row.string("profile")}/${row.string("station")}/${row.string("side")}';
      configurations.push({pose: name, q: [for (v in q) n(v)], wrist: wrist});
      println("Expert service CAD check: " + name);
      _ = std.io.Stdio.stdout().flush();
      for (s in services) {
        final tool = place(s.shape, wrist);
        for (a in armParts) {
          final body = place(a.shape, AssemblyFrames.compose(placement, state.worldPose(a.id)));
          final lower = bound(tool, body);
          final gap = lower > 5 ? lower : tool.distance(body);
          var volume = 0.0;
          if (gap < 0.01) {
            final common = tool.common(body);
            if (common.subshapeCount(CadKit.ShapeKind.Solid) > 0) volume = common.volume();
            common.close();
          }
          checks.push({
            pose: name,
            service: s.id,
            arm: a.id,
            distanceMm: gap,
            distanceKind: lower > 5 ? "bounds lower limit" : "exact CAD",
            overlapMm3: volume
          });
          body.close();
        }
        tool.close();
      }
    }
    for (s in services) s.shape.close();
    for (a in armParts) a.shape.close();
    if (count == 0) throw "No solved tending poses to audit";
    std.fs.Files.writeText(directory + (if (viseAccess) "/vise-tending-pose-audit.json" else if (currentAccess)
      "/current-tending-pose-audit.json" else "/tending-pose-audit.json"),
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "CAD service checks at saved solved poses; bounds separation beyond 5 mm, exact CAD for closer pairs; no full-motion or flexible-cable certificate",
        approvedOnly: std.process.Environment.arguments().contains("--approved-only"),
        sourceReportPath: sourceReport,
        armSourceDirectory: armDirectory,
        configurations: configurations,
        armSources: armHashes,
        sources: sourceHashes,
        sourceSceneSha256: hashFile(directory + "/dual-expert-tool.mtrg"),
        sourceReportSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(text)).toHex(),
        profileSelection: !std.process.Environment.arguments().contains("--all-profiles")
          ? "tending-top-entry" : "all",
        uniquePoses: count,
        checks: checks
      }),
      "  ")).unwrap();
    println('Audited $count poses, ${checks.length} CAD pairs');
  }
}
