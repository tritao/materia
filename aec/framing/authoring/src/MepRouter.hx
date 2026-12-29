package materia.framing.authoring;

import materia.arch.CeilingHatch;
import materia.arch.Plan;
import materia.arch.QuantityExport;
import materia.arch.ServiceLayout;
import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.arch.ServiceLayout.ServiceSegment;
import materia.arch.ServiceReview;
import materia.arch.ServiceReview.ServiceClash;
import materia.bim.core.OrientedBox as Box;
import materia.bim.core.PolygonRoom;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.framing.OrientedBox;
import materia.framing.ResolvedFraming;
import materia.framing.ServiceFrameSteel;
import materia.framing.authoring.MepIntent.ManualRunIntent;
import materia.framing.authoring.MepIntent.MepEndpoint;
import materia.framing.authoring.MepIntent.MepPlanIntent;
import std.text.StringBuilder;

private typedef WallAnchorSpec = {
  final wallId:String;
  final alongMm:Float;
  final heightMm:Float;
  final side:Int;
  final offsetMm:Float;
  final spaceId:Null<String>;
}

typedef RunMeta = {
  final id:String;
  final label:String;
  final system:String;
  final diameterMm:Float;
  final level:String;
  final corridor:String;
}

/** Extracted physical obstacle envelope used for routing and clash screening. */
struct RoutingObstacle {
  public final id:String;
  public final role:String;
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final minZ:Float;
  public final maxZ:Float;
  public final box:Box;
}

/** Resolved 3D vertex along a derived or manual MEP route. */
struct RoutedPoint {
  public final id:String;
  public final label:String;
  public final level:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final device:String = "";
  public final circuit:String = "";
  public final joint:String = "";
  public final fixture:String = "";

  public function toServicePoint():ServicePoint
    return ServicePoint(device, circuit, label, id, level, fixture, x, y, z, joint);
}

/** Automatic clearance detour inserted around a girder, beam, post or overhead obstacle. */
struct GirderHop {
  public final obstacleId:String;
  public final direction:String;
  public final clearanceMm:Float;
  public final hopZ:Float;
  public final entryX:Float;
  public final entryY:Float;
  public final exitX:Float;
  public final exitY:Float;
}

/** Recorded slope audit violation on a gravity drain segment. */
struct SlopeViolation {
  public final runId:String;
  public final segmentIndex:Int;
  public final actualSlopePercent:Float;
  public final minSlopePercent:Float;
  public final message:String;
}

/** Measured minimum clearance between a routed run and a girder or structural beam. */
struct GirderClearance {
  public final runId:String;
  public final obstacleId:String;
  public final minClearanceMm:Float;
  public final requiredClearanceMm:Float;
  public final ok:Bool;
}

/** Single derived or manual MEP conduit/pipe run with polyline geometry and audit metadata. */
struct RoutedRun {
  public final id:String;
  public final label:String;
  public final system:String;
  public final diameterMm:Float;
  public final level:String;
  public final corridor:String;
  public final points:Array<RoutedPoint>;
  public final lengthM:Float;
  public final bendCount:Int;
  public final girderHops:Array<GirderHop>;
  public final manual:Bool = false;

  public function toServiceSegments():Array<ServiceSegment> {
    final result:Array<ServiceSegment> = [];
    final dia = Math.round(diameterMm);
    for (i in 1...points.length) {
      result.push(ServiceSegment(id, label, system, dia, i, points[i - 1].toServicePoint(),
        points[i].toServicePoint()));
    }
    return result;
  }
}

/** Complete routed MEP network, compatibility views, exporters and verification diagnostics. */
struct RoutedMep {
  public final runs:Array<RoutedRun>;
  public final endpoints:Array<RoutedPoint>;
  public final clashes:Array<ServiceClash>;
  public final slopeViolations:Array<SlopeViolation>;
  public final girderClearances:Array<GirderClearance>;

  public function totalLengthM():Float {
    var sum = 0.0;
    for (r in runs) sum += r.lengthM;
    return sum.roundTo(3);
  }

  public function totalBends():Int {
    var sum = 0;
    for (r in runs) sum += r.bendCount;
    return sum;
  }

  public function totalGirderHops():Int {
    var sum = 0;
    for (r in runs) sum += r.girderHops.length;
    return sum;
  }

  public function run(id:String):Null<RoutedRun> return runs.find(r -> r.id == id);

  public function toServiceSegments():Array<ServiceSegment> {
    final result:Array<ServiceSegment> = [];
    for (r in runs) {
      for (s in r.toServiceSegments()) result.push(s);
    }
    return result;
  }

  public function toServiceRoutes():ServiceRoutes {
    final seen:Map<String, Bool> = [];
    final pts:Array<ServicePoint> = [];
    for (ep in endpoints) {
      if (!seen.exists(ep.id)) {
        seen.set(ep.id, true);
        pts.push(ep.toServicePoint());
      }
    }
    for (r in runs) {
      for (p in r.points) {
        if (!seen.exists(p.id)) {
          seen.set(p.id, true);
          pts.push(p.toServicePoint());
        }
      }
    }
    return ServiceRoutes(pts, toServiceSegments());
  }

  public function toServiceReview():ServiceReview return ServiceReview(toServiceSegments());

  /** Emit valid HXON `servicePoint` and `serviceRun` blocks compatible with `Plan.load` and `ServiceLayout`. */
  public function toHxon(?plan:Plan):String {
    final sb = StringBuilder();
    final elevByLevel:Map<String, Int> = [];
    if (plan != null) {
      for (l in plan.levels) elevByLevel.set(l.id, l.elevation);
    }
    final emitted:Map<String, Bool> = [];
    function writePoint(p:RoutedPoint):Void {
      if (emitted.exists(p.id)) return;
      emitted.set(p.id, true);
      final elev = elevByLevel.get(p.level) ?? 0;
      sb.append('  servicePoint "${escapeText(p.label)}" #${p.id} {\n');
      if (p.device != "") sb.append('    device = "${escapeText(p.device)}"\n');
      if (p.circuit != "") sb.append('    circuit = "${escapeText(p.circuit)}"\n');
      if (p.joint != "") sb.append('    joint = "${escapeText(p.joint)}"\n');
      if (p.fixture != "") sb.append('    fixture = "${escapeText(p.fixture)}"\n');
      sb.append('    level = "${escapeText(p.level)}"\n');
      sb.append('    x = ${formatMm(p.x)}mm\n');
      sb.append('    y = ${formatMm(p.y)}mm\n');
      sb.append('    z = ${formatMm(p.z - elev)}mm\n');
      sb.append('  }\n');
    }
    for (ep in endpoints) writePoint(ep);
    for (r in runs) {
      for (p in r.points) writePoint(p);
    }
    for (r in runs) {
      final ids = [for (p in r.points) '"${escapeText(p.id)}"'].join(", ");
      sb.append('  serviceRun "${escapeText(r.label)}" #${r.id} {\n');
      sb.append('    system = "${escapeText(r.system)}"\n');
      sb.append('    diameter = ${Math.round(r.diameterMm)}mm\n');
      sb.append('    path = [$ids]\n');
      sb.append('  }\n');
    }
    return sb.toString();
  }

  public function csv():String {
    final rows = [
      "run,label,system,corridor,diameter_mm,length_m,bends,girder_hops,manual,clashes,slope_violations"
    ];
    final text = QuantityExport.field;
    for (r in runs) {
      final runClashes = clashes.count(c -> c.run == r.id);
      final runSlopes = slopeViolations.count(v -> v.runId == r.id);
      rows.push('${text(r.id)},${text(r.label)},${text(r.system)},${text(r.corridor)},${Math.round(r.diameterMm)},'
        + '${r.lengthM},${r.bendCount},${r.girderHops.length},${r.manual ? "true" : "false"},$runClashes,$runSlopes');
    }
    return rows.join("\r\n") + "\r\n";
  }

  static function escapeText(value:String):String return value.replace("\\", "\\\\").replace('"', '\\"');

  static function formatMm(value:Float):String {
    final rounded = Math.round(value);
    return Math.abs(value - rounded) < 1e-4 ? '$rounded' : '${value.roundTo(2)}';
  }
}

internal struct ResolvedEndpoint {
  public final spec:MepEndpoint;
  public final point:RoutedPoint;
  public final storey:Storey;
  public final wall:Null<Wall>;
  public final wallSide:Int;
  public final wallAlong:Float;
  public final wallOffset:Float;
  public final spaceId:Null<String>;
}

internal struct Pt3 {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final id:String = "";
  public final pinned:Bool = false;
  public final device:String = "";
  public final circuit:String = "";
  public final joint:String = "";
  public final fixture:String = "";
  public final label:String = "";
}

internal struct SpanHit {
  public final start:Float;
  public final end:Float;
  public final obstacles:Array<RoutingObstacle>;
}

internal struct SkirtingEntry {
  public final endpoint:ResolvedEndpoint;
  public final perimeterPos:Float;
  public final wall:Wall;
  public final along:Float;
  public final footX:Float;
  public final footY:Float;
  public final cavityX:Float;
  public final cavityY:Float;
}

/** Deterministic, headless orthogonal 3D MEP routing engine over `Plan` and `ResolvedFraming`. */
class MepRouter {
  internal static inline final DEFAULT_LOFT_DROP = -230.0;
  internal static inline final DEFAULT_GIRDER_CLEARANCE = 30.0;
  internal static inline final ROOM_EXIT_OFFSET = 140.0;

  internal final loftObstacles:Array<RoutingObstacle>;
  internal final girderObstacles:Array<RoutingObstacle>;
  internal final endpointsById:Map<String, ResolvedEndpoint> = [];
  internal final boardLoftRoots:Map<String, Pt3> = [];
  internal final boardCircuitTotals:Map<String, Int> = [];
  internal final boardHubs:Map<String, Array<Pt3>> = [];
  internal final boardHubNext:Map<String, Int> = [];
  internal final boardHubBaseZ:Map<String, Float> = [];
  internal final starTotalUpward:Map<String, Int> = [];
  internal final starMaxDiameter:Map<String, Float> = [];
  internal final starBusTaps:Map<String, Array<{pt:Pt3, along:Float}>> = [];
  internal final starBusNext:Map<String, Int> = [];
  internal final usedWallDrops:Map<String, Array<Float>> = [];
  internal final runs:Array<RoutedRun> = [];
  internal final requiredClearanceByRun:Map<String, Float> = [];
  internal final requiredSlopeByRun:Map<String, Float> = [];
  internal var highestLoftTopZ = 0.0;
  var nextNodeIndex = 1;

  function new(internal final plan:Plan, internal final framing:ResolvedFraming,
      internal final obstacles:Array<RoutingObstacle>) {
    loftObstacles = obstacles.filter(o -> o.role == "girder" || o.role == "beam" || o.role == "post"
      || o.role == "carrier" || o.role == "purlin" || o.role == "roof" || o.role == "hatch" || o.role == "column");
    girderObstacles = obstacles.filter(o -> o.role == "girder" || o.role == "beam");
  }

  /** Extract all framing, opening, roof, hatch, beam, column and service-box obstacle envelopes. */
  public static function extractObstacles(plan:Plan, framing:ResolvedFraming):Result<Array<RoutingObstacle>, String> {
    final result:Array<RoutingObstacle> = [];
    function pushBox(box:Box, role:String):Void {
      final r = box.reach();
      final c = box.centre;
      result.push(RoutingObstacle(box.id, role, c.x - r.x, c.x + r.x, c.y - r.y, c.y + r.y, c.z - r.z, c.z + r.z,
        box));
    }
    for (box in Box.openings(plan.building)) pushBox(box, "opening");
    for (box in Box.roofing(plan.building)) pushBox(box, "roof");
    final purlinRoles:Map<String, String> = [];
    for (roof in framing.purlins) {
      for (part in roof.parts) purlinRoles.set(part.id, part.role);
    }
    for (box in OrientedBox.steel(framing)) {
      final role = purlinRoles.get(box.id) ?? "steel";
      pushBox(box, role);
    }
    for (box in OrientedBox.anchors(framing)) pushBox(box, "anchor");
    for (made in framing.serviceFrames) {
      for (part in made.parts) {
        final b = ServiceFrameSteel.box(part);
        pushBox(Box.aligned(part.id, b.low, b.size), "service-frame");
      }
    }
    for (beam in plan.building.beams) {
      pushBox(Box.aligned(beam.spec.id, [beam.left, beam.south, beam.bottom],
        [beam.sizeX(), beam.sizeY(), beam.spec.depth]), "beam");
    }
    for (col in plan.building.columns)
      pushBox(Box.aligned(col.id, [col.left(), col.south(), col.bottom], [col.width, col.depth, col.height]), "column");
    for (hatch in try CeilingHatch.resolve(plan)) {
      pushBox(Box.aligned(hatch.id, [hatch.x, hatch.y, hatch.z], [hatch.width, hatch.depth, CeilingHatch.headroom]),
        "hatch");
    }
    for (sb in plan.building.serviceBoxes)
      pushBox(Box.aligned(sb.id, [sb.x, sb.y, sb.z], [sb.width, sb.depth, sb.height]), "service-box");
    return Ok(result);
  }

  /** Derive orthogonal, framing-coordinated 3D MEP routes from authored intent. */
  public static function route(plan:Plan, intent:MepPlanIntent, ?framing:ResolvedFraming):Result<RoutedMep, String> {
    var resolvedFraming:ResolvedFraming;
    if (framing != null) {
      if (framing.building != plan.building)
        return Err("Resolved framing belongs to a different building snapshot");
      resolvedFraming = framing;
    } else {
      try {
        resolvedFraming = ResolvedFraming(plan.building);
      } catch (error:Exception) return Err('Failed to resolve building framing: ${error.message}');
    }
    final extracted = try extractObstacles(plan, resolvedFraming);
    final router = MepRouter(plan, resolvedFraming, extracted);
    return router.execute(intent);
  }

  function execute(intent:MepPlanIntent):Result<RoutedMep, String> {
    final resolvedEndpoints:Array<RoutedPoint> = [];
    var existingCache:Null<Map<String, ServicePoint>> = null;
    for (ep in intent.endpoints) {
      if (endpointsById.exists(ep.id)) return Err('Duplicate MEP endpoint #${ep.id}');
      if (ep.anchor.match(ExistingPoint(_)) && existingCache == null) {
        final routes = try ServiceLayout.routes(plan);
        final map:Map<String, ServicePoint> = [];
        for (p in routes.points) map.set(p.id, p);
        existingCache = map;
      }
      final resolved = try resolveEndpoint(ep, existingCache);
      endpointsById.set(ep.id, resolved);
      resolvedEndpoints.push(resolved.point);
    }

    for (manual in intent.manualRuns) try addManualRun(manual);

    for (circuit in intent.circuits) {
      final useStar = switch circuit.topology {
        case Star: true;
        case TrunkAndBranch: false;
        case Auto: circuit.system == "telecom";
      };
      if (useStar) {
        final src = endpointsById.get(circuit.sourceId);
        var upward = 0;
        for (tid in circuit.targetIds) {
          final tgt = endpointsById.get(tid);
          if (src == null || tgt == null || !MepRoutePlanners.isDownwardWallEntry(src, tgt)) upward++;
        }
        starTotalUpward.set(circuit.sourceId, (starTotalUpward.get(circuit.sourceId) ?? 0) + upward);
        final prevMax = starMaxDiameter.get(circuit.sourceId) ?? 0.0;
        if (circuit.diameterMm > prevMax) starMaxDiameter.set(circuit.sourceId, circuit.diameterMm);
      } else {
        boardCircuitTotals.set(circuit.sourceId, (boardCircuitTotals.get(circuit.sourceId) ?? 0) + 1);
      }
    }

    for (circuit in intent.circuits) try MepRoutePlanners.routeCircuit(this, circuit);
    for (pipe in intent.pipes) try MepRoutePlanners.routePipe(this, pipe);

    final clashes = MepRoutingGeometry.auditClashes(this);
    final slopeViolations = MepRoutingGeometry.auditSlopes(this);
    final girderClearances = MepRoutingGeometry.auditGirderClearances(this);
    return Ok(RoutedMep(runs, resolvedEndpoints, clashes, slopeViolations, girderClearances));
  }

  // ---------------------------------------------------------------------------
  // Endpoint resolution
  // ---------------------------------------------------------------------------

  function resolveEndpoint(ep:MepEndpoint, existing:Null<Map<String, ServicePoint>>):Result<ResolvedEndpoint, String> {
    final label = ep.label == "" ? ep.id : ep.label;
    switch ep.anchor {
      case OnWall(wallId, alongMm, heightMm, side, offsetMm, spaceId):
        return resolveOnWall(ep, label, {
          wallId: wallId,
          alongMm: alongMm,
          heightMm: heightMm,
          side: side,
          offsetMm: offsetMm,
          spaceId: spaceId
        });
      case InSpace(spaceId, xMm, yMm, zMm, fromCeiling):
        return resolveInSpace(ep, label, spaceId, xMm, yMm, zMm, fromCeiling);
      case AtPoint(levelId, xMm, yMm, zMm):
        final storey = plan.levels.find(l -> l.id == levelId);
        if (storey == null) return Err('Unknown level #$levelId for endpoint #${ep.id}');
        final x = xMm;
        final y = yMm;
        final z = storey.elevation + zMm;
        final room = MepRoutingGeometry.roomAt(storey, x, y);
        final pt = RoutedPoint(ep.id, label, storey.id, x, y, z, ep.device, ep.circuit, ep.joint, ep.fixture);
        return Ok(ResolvedEndpoint(ep, pt, storey, null, 0, 0.0, 0.0, room));
      case ExistingPoint(servicePointId):
        final found = existing?.get(servicePointId);
        if (found == null) return Err('Unknown existing service point #$servicePointId for endpoint #${ep.id}');
        final storey = plan.levels.find(l -> l.id == found.level);
        if (storey == null) return Err('Unknown level #${found.level} for endpoint #${ep.id}');
        final device = ep.device != "" ? ep.device : found.device;
        final circuit = ep.circuit != "" ? ep.circuit : found.circuit;
        final joint = ep.joint != "" ? ep.joint : found.joint;
        final fixture = ep.fixture != "" ? ep.fixture : found.fixture;
        final pt = RoutedPoint(ep.id, label, storey.id, found.x, found.y, found.z, device, circuit, joint, fixture);
        final room = MepRoutingGeometry.roomAt(storey, found.x, found.y);
        return Ok(ResolvedEndpoint(ep, pt, storey, null, 0, 0.0, 0.0, room));
    }
  }

  function resolveOnWall(ep:MepEndpoint, label:String, anchor:WallAnchorSpec):Result<ResolvedEndpoint, String> {
    final wallId = anchor.wallId;
    final alongMm = anchor.alongMm;
    final heightMm = anchor.heightMm;
    final side = anchor.side;
    final offsetMm = anchor.offsetMm;
    final spaceId = anchor.spaceId;
    for (storey in plan.levels) {
      for (w in storey.walls) {
        if (w.id != wallId && plan.wallBlock(w.id)?.id != wallId) continue;
        if (alongMm < 0 || alongMm > w.length)
          return Err('Endpoint #${ep.id} along=${alongMm}mm is outside wall #$wallId (length ${w.length}mm)');
        final defaultSide = MepRoutingGeometry.wallDefaultSide(w);
        var chosenSide = if (side == 0) defaultSide else if (side > 0) 1 else -1;
        if (spaceId != null && spaceId != "") {
          final candidates = [1, -1].filter(s -> {
            final probe = MepRoutingGeometry.wallAt(w, alongMm, s, 5.0);
            return MepRoutingGeometry.roomAt(storey, probe.x, probe.y) == spaceId;
          });
          if (candidates.length != 1)
            return Err('Wall #$wallId has no face toward space #$spaceId at endpoint #${ep.id}');
          chosenSide = candidates[0];
        }
        final q = MepRoutingGeometry.wallAt(w, alongMm, chosenSide, offsetMm);
        final front = MepRoutingGeometry.wallAt(w, alongMm, chosenSide, 5.0);
        final detectedRoom = spaceId != null && spaceId != "" ? spaceId
          : MepRoutingGeometry.roomAt(storey, front.x, front.y);
        final z = storey.elevation + heightMm;
        final pt = RoutedPoint(ep.id, label, storey.id, q.x, q.y, z, ep.device, ep.circuit, ep.joint, ep.fixture);
        return Ok(ResolvedEndpoint(ep, pt, storey, w, chosenSide, alongMm, offsetMm, detectedRoom));
      }
    }
    return Err('Unknown wall #$wallId for endpoint #${ep.id}');
  }

  function resolveInSpace(ep:MepEndpoint, label:String, spaceId:String, xMm:Float, yMm:Float, zMm:Float,
      fromCeiling:Bool):Result<ResolvedEndpoint, String> {
    for (storey in plan.levels) {
      for (room in storey.spaces) {
        if (room.id == spaceId) {
          final x = room.parts[0].x + xMm;
          final y = room.parts[0].y + yMm;
          final z = fromCeiling ? MepRoutingGeometry.ceilingAt(this, storey, x, y) - zMm : storey.elevation + zMm;
          final pt = RoutedPoint(ep.id, label, storey.id, x, y, z, ep.device, ep.circuit, ep.joint, ep.fixture);
          return Ok(ResolvedEndpoint(ep, pt, storey, null, 0, 0.0, 0.0, room.id));
        }
      }
      for (room in storey.polygons) {
        if (room.id == spaceId) {
          final west = room.corners.fold(Math.POSITIVE_INFINITY, (low, c) -> Math.min(low, c.x));
          final south = room.corners.fold(Math.POSITIVE_INFINITY, (low, c) -> Math.min(low, c.y));
          final x = west + xMm;
          final y = south + yMm;
          if (!PolygonRoom.contains(room.outer, x, y))
            return Err('Endpoint #${ep.id} is outside polygon space #$spaceId');
          final z = fromCeiling ? MepRoutingGeometry.ceilingAt(this, storey, x, y) - zMm : storey.elevation + zMm;
          final pt = RoutedPoint(ep.id, label, storey.id, x, y, z, ep.device, ep.circuit, ep.joint, ep.fixture);
          return Ok(ResolvedEndpoint(ep, pt, storey, null, 0, 0.0, 0.0, room.id));
        }
      }
    }
    return Err('Unknown space #$spaceId for endpoint #${ep.id}');
  }

  // ---------------------------------------------------------------------------
  // Manual override runs & run finalization
  // ---------------------------------------------------------------------------

  function addManualRun(manual:ManualRunIntent):Result<Void, String> {
    if (manual.points.length < 2) return Err('Manual run #${manual.id} requires at least two points');
    final storey = plan.levels.find(l -> l.id == manual.level);
    if (storey == null) return Err('Unknown level #${manual.level} on manual run #${manual.id}');
    final pts:Array<Pt3> = [];
    for (i in 0...manual.points.length) {
      final w = manual.points[i];
      final epId = if (i == 0) manual.startEndpointId else if (i == manual.points.length - 1) manual.endEndpointId
        else "";
      final ep = epId != "" ? endpointsById.get(epId) : null;
      if (ep != null) {
        pts.push(Pt3(w.x, w.y, w.z, ep.point.id, true, ep.point.device, ep.point.circuit, ep.point.joint,
          ep.point.fixture, ep.point.label));
      } else {
        final pid = w.id != "" ? w.id : '${manual.id}_m${i + 1}';
        pts.push(Pt3(w.x, w.y, w.z, pid, true));
      }
    }
    final built = finalizeRun({
      id: manual.id,
      label: manual.label == "" ? manual.id : manual.label,
      system: manual.system,
      diameterMm: manual.diameterMm,
      level: storey.id,
      corridor: "manual"
    }, pts, [], true);
    runs.push(built);
    if (manual.system == "waste" || manual.system == "condensate" || manual.system == "rain")
      requiredSlopeByRun.set(manual.id, 1.0);
    return Ok();
  }

  internal function finalizeRun(meta:RunMeta, raw:Array<Pt3>, hops:Array<GirderHop>, manual:Bool):RoutedRun {
    final id = meta.id;
    final label = meta.label;
    final system = meta.system;
    final diameterMm = meta.diameterMm;
    final level = meta.level;
    final corridor = meta.corridor;
    final clean = manual ? raw : MepRoutingGeometry.simplifyPolyline(raw);
    final points:Array<RoutedPoint> = [];
    for (i in 0...clean.length) {
      final p = clean[i];
      final pid = p.id != "" ? p.id : '${id}_p${nextNodeIndex++}';
      final plabel = if (p.label != "") p.label else if (p.device != "") p.device else "Junction";
      points.push(RoutedPoint(pid, plabel, level, MepRoutingGeometry.roundCoord(p.x),
        MepRoutingGeometry.roundCoord(p.y), MepRoutingGeometry.roundCoord(p.z), p.device, p.circuit, p.joint,
        p.fixture));
    }
    var lengthMm = 0.0;
    for (i in 1...points.length) {
      final a = points[i - 1];
      final b = points[i];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final dz = b.z - a.z;
      lengthMm += Math.sqrt(dx * dx + dy * dy + dz * dz);
    }
    var bends = 0;
    for (i in 1...points.length - 1) {
      final a = points[i - 1];
      final b = points[i];
      final c = points[i + 1];
      final u1x = b.x - a.x;
      final u1y = b.y - a.y;
      final u1z = b.z - a.z;
      final u2x = c.x - b.x;
      final u2y = c.y - b.y;
      final u2z = c.z - b.z;
      final l1 = Math.sqrt(u1x * u1x + u1y * u1y + u1z * u1z);
      final l2 = Math.sqrt(u2x * u2x + u2y * u2y + u2z * u2z);
      if (l1 > 1e-4 && l2 > 1e-4) {
        final cosAngle = (u1x * u2x + u1y * u2y + u1z * u2z) / (l1 * l2);
        if (cosAngle < 0.999) bends++;
      }
    }
    return RoutedRun(id, label, system, diameterMm, level, corridor, points, Math.fround(lengthMm) / 1000.0, bends,
      hops, manual);
  }
}
