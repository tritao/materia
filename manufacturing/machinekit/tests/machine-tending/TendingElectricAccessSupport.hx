import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Vector;
import materia.collision.CollisionGeometry;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.bytes.Bytes;
import std.text.StringBuilder;

typedef AccessStation = {
  var id:String;
  var pose:AssemblyFrame;
  var blank:Null<String>;
  var vise:Bool;
}

typedef AccessHit = {
  var first:String;
  var second:String;
  var distanceMm:Float;
}

typedef AccessResult = {
  var profile:String;
  var station:String;
  var side:String;
  var yawDegrees:Int;
  var geometricClear:Bool;
  var ikStatus:String;
  var samples:Int;
  var hits:Array<AccessHit>;
  var q:Array<Float>;
  var routeQ:Array<Array<Float>>;
  var wrist:AssemblyFrame;
  var path:Array<AssemblyFrame>;
  var blockedAt:Null<AssemblyFrame>;
  var openingAtSnapshot:Float;
  var geometryHits:Array<AccessHit>;
}

typedef AccessBody = {
  var id:String;
  var body:Int;
  var objects:Array<Int>;
}

/** Inputs for exporting a static scene snapshot with highlighted collision hits. */
typedef AccessSnapshotRequest = {
  var path:String;
  var fixtures:SceneArtifactData;
  var fs:AssemblyState;
  var arm:SceneArtifactData;
  var armState:AssemblyState;
  var placement:AssemblyFrame;
  var tool:SceneArtifactData;
  var ts:AssemblyState;
  var wrist:AssemblyFrame;
  var hits:Array<AccessHit>;
  var includeArm:Bool;
  var hidden:Null<String>;
  @:optional var work:TendingElectricApproach;
}

/** Shared frame, scene, snapshot and doorway-routing helpers for `TendingElectricAccess`. */
class TendingElectricAccessSupport {
  public static function digest(bytes:Bytes):String {
    final value = std.crypto.Sha256.digest(bytes);
    final out = StringBuilder();
    for (i in 0...value.length) out.append(std.text.Format.hex(value.get(i), 2));
    return out.toString();
  }

  public static function cp(f:AssemblyFrame):Transform3 return Transform3(f.x, f.y, f.z, f.qx, f.qy, f.qz, f.qw);

  public static function metric(f:AssemblyFrame):Transform3 return Transform3.from(Vec3(f.x / 1000,
    f.y / 1000,
    f.z / 1000),
    Quat(f.qx, f.qy, f.qz, f.qw));

  public static function yaw(a:Float):AssemblyFrame return AssemblyFrame(0, 0, 0, 0, 0, Math.sin(a / 2),
    Math.cos(a / 2));

  public static function shift(f:AssemblyFrame,
      x:Float,
      y:Float,
      z:Float):AssemblyFrame return AssemblyFrames.compose(AssemblyFrames.translation(x, y, z), f);

  public static function find(scene:SceneArtifactData, id:String):SceneArtifactPart {
    for (p in scene.parts) {
      if (p.id == id) return p;
    }
    throw 'Missing scene mesh $id';
  }

  public static function copyResult(r:AccessResult):AccessResult return {
    profile: r.profile,
    station: r.station,
    side: r.side,
    yawDegrees: r.yawDegrees,
    geometricClear: r.geometricClear,
    ikStatus: r.ikStatus,
    samples: r.samples,
    hits: r.hits,
    q: r.q,
    routeQ: r.routeQ,
    wrist: r.wrist,
    path: r.path,
    blockedAt: r.blockedAt,
    openingAtSnapshot: r.openingAtSnapshot,
    geometryHits: r.geometryHits
  };

  public static function requirePose(a:AssemblyFrame, b:AssemblyFrame, label:String):Void {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    final dz = a.z - b.z;
    final dot = Math.abs(a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw);
    final na = a.qx * a.qx + a.qy * a.qy + a.qz * a.qz + a.qw * a.qw;
    final nb = b.qx * b.qx + b.qy * b.qy + b.qz * b.qz + b.qw * b.qw;
    if (!(Math.abs(na - 1) < 0.000001
      && Math.abs(nb - 1) < 0.000001 && Math.sqrt(dx * dx + dy * dy + dz * dz) <= 0.06 && 2 * Math.acos(Math.min(1,
      dot)) <= 0.0003)) {
      throw 'Saved approach needs new IK: $label';
    }
  }

  public static function progress(s:String):Void {
    println(s);
    _ = std.io.Stdio.stdout().flush();
  }

  public static function nearSeat(a:AssemblyFrame, b:AssemblyFrame):Bool {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    final dz = a.z - b.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz) <= 20 + TendingElectricAccess.MARGIN;
  }

  public static function mechanical(id:String):Bool return id != "powerSupply" && !id.startsWith("driver");

  public static function mesh(p:SceneArtifactPart):CollisionGeometry {
    final vertices:Array<Float> = [];
    final indices:Array<Int> = [];
    for (i in 0...p.vertexCount * 3) vertices.push(p.vertices.getDouble(i * 8));
    for (i in 0...p.indexCount) indices.push(p.indices.getInt32(i * 4));
    return Mesh(vertices, indices);
  }

  public static function copyPart(p:SceneArtifactPart, id:String, name:String, red:Bool):SceneArtifactPart return {
    id: id,
    name: name,
    red: red ? 0.9 : p.red,
    green: red ? 0.18 : p.green,
    blue: red ? 0.12 : p.blue,
    physicalMassKg: 0,
    physicalMassDeclared: true,
    vertexCount: p.vertexCount,
    indexCount: p.indexCount,
    vertices: p.vertices,
    normals: p.normals,
    indices: p.indices,
    edgeSegments: p.edgeSegments,
    edgeIds: p.edgeIds,
    faceRanges: p.faceRanges
  };

  public static function snapshot(req:AccessSnapshotRequest):Void {
    final path = req.path;
    final fixtures = req.fixtures;
    final fs = req.fs;
    final arm = req.arm;
    final armState = req.armState;
    final placement = req.placement;
    final tool = req.tool;
    final ts = req.ts;
    final wrist = req.wrist;
    final hits = req.hits;
    final includeArm = req.includeArm;
    final hidden = req.hidden;
    final work = req.work;
    final parts:Array<SceneArtifactPart> = [];
    final model = AssemblyModel("mm");
    function add(scene:SceneArtifactData, state:AssemblyState, prefix:String, root:AssemblyFrame):Void {
      for (o in state.definition.occurrences) {
        if ((prefix == "arm/" && !mechanical(o.id)) || (prefix == "cell/" && o.id == hidden)) continue;
        final id = prefix + o.id;
        var red = false;
        for (hit in hits) {
          if (hit.first == id || hit.second == id) red = true;
        }
        final p = find(scene, o.definition);
        parts.push(copyPart(p, id, id, red));
        final activeWork = work;
        final placed = (prefix == "tool/" && activeWork != null
          && activeWork.stockFixed() && o.id == activeWork.side + "-blank-60") ? activeWork.stockPose(state)
          : AssemblyFrames.compose(root, state.worldPose(o.id));
        model.add(id, placed);
        model.ground(id);
      }
    }
    add(fixtures, fs, "cell/", AssemblyFrames.identity());
    if (includeArm) add(arm, armState, "arm/", placement);
    add(tool, ts, "tool/", wrist);
    final definition:materia.assembly.AssemblyDefinition =
      {final raw = model.definition("electric-access-static-snapshot");
    {
      schemaVersion: raw.schemaVersion,
      id: raw.id,
      lengthUnit: raw.lengthUnit,
      definitions: [for (d in raw.definitions) {
        id: d.id,
        connectors: d.connectors,
        robotFlangeConnector: d.robotFlangeConnector,
        collisionHulls: []
      }],
      occurrences: raw.occurrences,
      joints: raw.joints,
      couplings: raw.couplings,
      assemblies: raw.assemblies,
      exposedConnectors: raw.exposedConnectors,
      mates: raw.mates,
      actuators: raw.actuators,
      encoders: raw.encoders,
      elasticNetworks: raw.elasticNetworks,
      sensors: raw.sensors,
      switches: raw.switches
    };
    };
    std.fs.Files.write(path,
      SceneArtifact.encode({
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: parts,
        assemblyDefinition: definition,
        assemblyState: model.initialState("electric-access-static-snapshot").record()
      })).unwrap();
  }

  /** Same physical 60 x 60 x 20 blank, turned within the existing finger pair for top entry. */
  public static function topEntry(tool:SceneArtifactData, offset:Array<Float>):Void {
    final blank = TendingElectricAccess.topBlank();
    final placed = blank.shape.translate(Vector(offset[0], offset[1], offset[2]).native());
    blank.close();
    for (id in ["a-blank-60", "b-blank-60"]) {
      final rendered = DhGripperPreview.render(id, "Top-entry 60 x 60 x 20 blank", placed, [0.55, 0.67, 0.78]);
      for (i in 0...tool.parts.length) {
        if (tool.parts[i].id == id) tool.parts[i] = rendered;
      }
    }
    placed.close();
  }

  public static function path(from:AssemblyFrame, to:AssemblyFrame):Array<AssemblyFrame> {
    final dx = to.x - from.x;
    final dy = to.y - from.y;
    final dz = to.z - from.z;
    var n = Math.ceil(Math.sqrt(dx * dx + dy * dy + dz * dz) / TendingElectricAccess.STEP);
    if (n < 1) n = 1;
    return [for (i in 0...n + 1) shift(from, dx * i / n, dy * i / n, dz * i / n)];
  }

  public static function route(wrist:AssemblyFrame,
      station:AccessStation,
      tool:SceneArtifactData,
      ts:AssemblyState,
      cell:EnclosedBenchMill,
      side:String):Array<AssemblyFrame> {
    final approach = AssemblyFrames.transformVector(ts.worldPose(side + "-pgc-140-50"), 0, -1, 0);
    final direction = AssemblyFrames.transformVector(wrist, approach.x, approach.y, approach.z);
    final approachDistance = station.vise ? TendingElectricAccess.VISE_APPROACH : 100.0;
    final start = shift(wrist,
      approachDistance * direction.x,
      approachDistance * direction.y,
      approachDistance * direction.z);
    if (!station.vise) return path(start, wrist);
    // Fit the complete open-jaw tool and service envelope through the actual
    // aperture, then sample its crossing and transfer to the vise approach.
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    final relative = shift(wrist, -station.pose.x, -station.pose.y, -station.pose.z);
    for (o in ts.definition.occurrences) {
      final p = find(tool, o.definition);
      final pose = AssemblyFrames.compose(relative, ts.worldPose(o.id));
      for (i in 0...p.vertexCount) {
        final point = AssemblyFrames.transformPoint(pose,
          p.vertices.getDouble(i * 24),
          p.vertices.getDouble(i * 24 + 8),
          p.vertices.getDouble(i * 24 + 16));
        low[0] = Math.min(low[0], point.x);
        low[1] = Math.min(low[1], point.y);
        low[2] = Math.min(low[2], point.z);
        high[0] = Math.max(high[0], point.x);
        high[1] = Math.max(high[1], point.y);
        high[2] = Math.max(high[2], point.z);
      }
    }
    // Mesh extrema can understate analytic cable bounds by the tessellation tolerance.
    // Keep a 1 mm planning reserve beyond the required 5 mm air clearance.
    final apertureMargin = TendingElectricAccess.MARGIN + TendingElectricAccess.APERTURE_RESERVE;
    final x0 = cell.opening.x - cell.openingWidth / 2 - low[0] + apertureMargin;
    final x1 = cell.opening.x + cell.openingWidth / 2 - high[0] - apertureMargin;
    final z0 = cell.opening.z - low[2] + apertureMargin;
    final z1 = cell.opening.z + cell.openingHeight - high[2] - apertureMargin;
    if (x0 > x1 || z0 > z1) return []; // conservative whole-envelope aperture screen
    final x = (x0 + x1) / 2;
    final z = Math.max(z0, Math.min(station.pose.z + TendingElectricAccess.VISE_GATE_LIFT, z1));
    function at(px:Float, py:Float, pz:Float):AssemblyFrame return shift(wrist,
      px - station.pose.x,
      py - station.pose.y,
      pz - station.pose.z);
    final outside = at(x, cell.opening.y - high[1] - 50, z);
    final inside = at(x, cell.opening.y - low[1] + 50, z);
    // Align laterally beside the parked head before advancing. A diagonal transfer
    // brings the companion blank past the head before it has reached this clearance.
    final insideY = cell.opening.y - low[1] + 50;
    final lateral = at(station.pose.x, insideY, z);
    // Lift only to the seated stock datum while the wrist is under the header.
    // That clears the bare table; defer the full approach lift until the arm is inside.
    final stockSafeZ = Math.max(z, station.pose.z);
    final clearTable = at(station.pose.x, insideY, stockSafeZ);
    final stageY = Math.max(insideY, station.pose.y - 100);
    final stage = at(station.pose.x, stageY, stockSafeZ);
    final transferZ = Math.max(stockSafeZ, station.pose.z + approachDistance);
    final lift = at(station.pose.x, stageY, transferZ);
    final over = at(station.pose.x, station.pose.y, transferZ);
    final points = [outside, inside, lateral, clearTable, stage, lift, over, start, wrist];
    final out:Array<AssemblyFrame> = [];
    for (i in 0...points.length - 1) {
      final segment = path(points[i], points[i + 1]);
      for (j in 0...segment.length) {
        if (i == 0 || j > 0) out.push(segment[j]);
      }
    }
    return out;
  }
}
