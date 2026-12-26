package framingkit.authoring;

import archkit.CeilingHatch;
import archkit.Plan;
import archkit.QuantityExport;
import archkit.ServiceLayout;
import archkit.ServiceLayout.ServicePoint;
import archkit.ServiceLayout.ServiceSegment;
import archkit.ServiceLayout.ServiceRoutes;
import archkit.ServiceReview;
import archkit.ServiceReview.ServiceClash;
import bimkit.core.OrientedBox as Box;
import bimkit.core.PolygonRoom;
import bimkit.core.ServiceFrame;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.core.Wall;
import framingkit.OrientedBox;
import framingkit.ResolvedFraming;
import framingkit.ServiceFrameSteel;
import framingkit.authoring.MepIntent.CircuitIntent;
import framingkit.authoring.MepIntent.ManualRunIntent;
import framingkit.authoring.MepIntent.MepEndpoint;
import framingkit.authoring.MepIntent.MepPlanIntent;
import framingkit.authoring.MepIntent.MepWaypoint;
import framingkit.authoring.MepIntent.PipeIntent;
import framingkit.authoring.MepIntent.RoutingCorridor;
import std.text.StringBuilder;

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
    return new ServicePoint(device, circuit, label, id, level, fixture, x, y, z, joint);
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
    for (i in 1...points.length)
      result.push(new ServiceSegment(id, label, system, dia, i, points[i - 1].toServicePoint(),
        points[i].toServicePoint()));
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
    return Math.round(sum * 1000) / 1000;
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
    for (r in runs) for (s in r.toServiceSegments()) result.push(s);
    return result;
  }

  public function toServiceRoutes():ServiceRoutes {
    final seen:Map<String, Bool> = [];
    final pts:Array<ServicePoint> = [];
    for (ep in endpoints) if (!seen.exists(ep.id)) {
      seen.set(ep.id, true);
      pts.push(ep.toServicePoint());
    }
    for (r in runs) for (p in r.points) if (!seen.exists(p.id)) {
      seen.set(p.id, true);
      pts.push(p.toServicePoint());
    }
    return new ServiceRoutes(pts, toServiceSegments());
  }

  public function toServiceReview():ServiceReview return new ServiceReview(toServiceSegments());

  /** Emit valid HXON `servicePoint` and `serviceRun` blocks compatible with `Plan.load` and `ServiceLayout`. */
  public function toHxon(?plan:Plan):String {
    final sb = new StringBuilder();
    final elevByLevel:Map<String, Int> = [];
    if (plan != null) for (l in plan.levels) elevByLevel.set(l.id, l.elevation);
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
    for (r in runs) for (p in r.points) writePoint(p);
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
    return Math.abs(value - rounded) < 1e-4 ? '$rounded' : '${Math.round(value * 100) / 100}';
  }
}

private struct ResolvedEndpoint {
  public final spec:MepEndpoint;
  public final point:RoutedPoint;
  public final storey:Storey;
  public final wall:Null<Wall>;
  public final wallSide:Int;
  public final wallAlong:Float;
  public final wallOffset:Float;
  public final spaceId:Null<String>;
}

private struct Pt3 {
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

private struct SpanHit {
  public final start:Float;
  public final end:Float;
  public final obstacles:Array<RoutingObstacle>;
}

private struct SkirtingEntry {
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
  static inline final DEFAULT_LOFT_DROP = -230.0;
  static inline final DEFAULT_GIRDER_CLEARANCE = 30.0;
  static inline final ROOM_EXIT_OFFSET = 140.0;

  final plan:Plan;
  final framing:ResolvedFraming;
  final obstacles:Array<RoutingObstacle>;
  final loftObstacles:Array<RoutingObstacle>;
  final girderObstacles:Array<RoutingObstacle>;
  final endpointsById:Map<String, ResolvedEndpoint> = [];
  final boardLoftRoots:Map<String, Pt3> = [];
  final boardCircuitTotals:Map<String, Int> = [];
  final boardHubs:Map<String, Array<Pt3>> = [];
  final boardHubNext:Map<String, Int> = [];
  final boardHubBaseZ:Map<String, Float> = [];
  final starTotalUpward:Map<String, Int> = [];
  final starMaxDiameter:Map<String, Float> = [];
  final starBusTaps:Map<String, Array<{pt:Pt3, along:Float}>> = [];
  final starBusNext:Map<String, Int> = [];
  final usedWallDrops:Map<String, Array<Float>> = [];
  final runs:Array<RoutedRun> = [];
  final requiredClearanceByRun:Map<String, Float> = [];
  final requiredSlopeByRun:Map<String, Float> = [];
  var highestLoftTopZ = 0.0;
  var nextNodeIndex = 1;

  function new(plan:Plan, framing:ResolvedFraming, obstacles:Array<RoutingObstacle>) {
    this.plan = plan;
    this.framing = framing;
    this.obstacles = obstacles;
    loftObstacles = obstacles.filter(o -> o.role == "girder" || o.role == "beam" || o.role == "post"
      || o.role == "carrier" || o.role == "purlin" || o.role == "roof" || o.role == "hatch" || o.role == "column");
    girderObstacles = obstacles.filter(o -> o.role == "girder" || o.role == "beam");
  }

  /** Extract all framing, opening, roof, hatch, beam, column and service-box obstacle envelopes. */
  public static function extractObstacles(plan:Plan, framing:ResolvedFraming):Result<Array<RoutingObstacle>, String> {
    final result:Array<RoutingObstacle> = [];
    function pushBox(box:Box, role:String):Void {
      final r = box.reach(), c = box.centre;
      result.push(new RoutingObstacle(box.id, role, c.x - r.x, c.x + r.x, c.y - r.y, c.y + r.y, c.z - r.z, c.z + r.z,
        box));
    }
    for (box in Box.openings(plan.building)) pushBox(box, "opening");
    for (box in Box.roofing(plan.building)) pushBox(box, "roof");
    final purlinRoles:Map<String, String> = [];
    for (roof in framing.purlins) for (part in roof.parts) purlinRoles.set(part.id, part.role);
    for (box in OrientedBox.steel(framing)) {
      final role = purlinRoles.get(box.id) ?? "steel";
      pushBox(box, role);
    }
    for (box in OrientedBox.anchors(framing)) pushBox(box, "anchor");
    for (made in framing.serviceFrames) for (part in made.parts) {
      final b = ServiceFrameSteel.box(part);
      pushBox(Box.aligned(part.id, b.low, b.size), "service-frame");
    }
    for (beam in plan.building.beams)
      pushBox(Box.aligned(beam.spec.id, [beam.left, beam.south, beam.bottom],
        [beam.sizeX(), beam.sizeY(), beam.spec.depth]), "beam");
    for (col in plan.building.columns)
      pushBox(Box.aligned(col.id, [col.left(), col.south(), col.bottom], [col.width, col.depth, col.height]), "column");
    for (hatch in try CeilingHatch.resolve(plan))
      pushBox(Box.aligned(hatch.id, [hatch.x, hatch.y, hatch.z], [hatch.width, hatch.depth, CeilingHatch.headroom]),
        "hatch");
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
        resolvedFraming = new ResolvedFraming(plan.building);
      } catch (error:Exception) return Err('Failed to resolve building framing: ${error.message}');
    }
    final extracted = try extractObstacles(plan, resolvedFraming);
    final router = new MepRouter(plan, resolvedFraming, extracted);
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
          if (src == null || tgt == null || !isDownwardWallEntry(src, tgt)) upward++;
        }
        starTotalUpward.set(circuit.sourceId, (starTotalUpward.get(circuit.sourceId) ?? 0) + upward);
        final prevMax = starMaxDiameter.get(circuit.sourceId) ?? 0.0;
        if (circuit.diameterMm > prevMax) starMaxDiameter.set(circuit.sourceId, circuit.diameterMm);
      } else {
        boardCircuitTotals.set(circuit.sourceId, (boardCircuitTotals.get(circuit.sourceId) ?? 0) + 1);
      }
    }

    for (circuit in intent.circuits) try routeCircuit(circuit);
    for (pipe in intent.pipes) try routePipe(pipe);

    final clashes = auditClashes();
    final slopeViolations = auditSlopes();
    final girderClearances = auditGirderClearances();
    return Ok(new RoutedMep(runs, resolvedEndpoints, clashes, slopeViolations, girderClearances));
  }

  // ---------------------------------------------------------------------------
  // Endpoint resolution
  // ---------------------------------------------------------------------------

  function resolveEndpoint(ep:MepEndpoint, existing:Null<Map<String, ServicePoint>>):Result<ResolvedEndpoint, String> {
    final label = ep.label == "" ? ep.id : ep.label;
    switch ep.anchor {
      case OnWall(wallId, alongMm, heightMm, side, offsetMm, spaceId):
        return resolveOnWall(ep, label, wallId, alongMm, heightMm, side, offsetMm, spaceId);
      case InSpace(spaceId, xMm, yMm, zMm, fromCeiling):
        return resolveInSpace(ep, label, spaceId, xMm, yMm, zMm, fromCeiling);
      case AtPoint(levelId, xMm, yMm, zMm):
        final storey = plan.levels.find(l -> l.id == levelId);
        if (storey == null) return Err('Unknown level #$levelId for endpoint #${ep.id}');
        final x = xMm, y = yMm, z = storey.elevation + zMm;
        final room = roomAt(storey, x, y);
        final pt = new RoutedPoint(ep.id, label, storey.id, x, y, z, ep.device, ep.circuit, ep.joint, ep.fixture);
        return Ok(new ResolvedEndpoint(ep, pt, storey, null, 0, 0.0, 0.0, room));
      case ExistingPoint(servicePointId):
        final found = existing?.get(servicePointId);
        if (found == null) return Err('Unknown existing service point #$servicePointId for endpoint #${ep.id}');
        final storey = plan.levels.find(l -> l.id == found.level);
        if (storey == null) return Err('Unknown level #${found.level} for endpoint #${ep.id}');
        final device = ep.device != "" ? ep.device : found.device;
        final circuit = ep.circuit != "" ? ep.circuit : found.circuit;
        final joint = ep.joint != "" ? ep.joint : found.joint;
        final fixture = ep.fixture != "" ? ep.fixture : found.fixture;
        final pt = new RoutedPoint(ep.id, label, storey.id, found.x, found.y, found.z, device, circuit, joint, fixture);
        final room = roomAt(storey, found.x, found.y);
        return Ok(new ResolvedEndpoint(ep, pt, storey, null, 0, 0.0, 0.0, room));
    }
  }

  function resolveOnWall(ep:MepEndpoint, label:String, wallId:String, alongMm:Float, heightMm:Float, side:Int,
      offsetMm:Float, spaceId:Null<String>):Result<ResolvedEndpoint, String> {
    for (storey in plan.levels) for (w in storey.walls) {
      if (w.id != wallId && plan.wallBlock(w.id)?.id != wallId) continue;
      if (alongMm < 0 || alongMm > w.length)
        return Err('Endpoint #${ep.id} along=${alongMm}mm is outside wall #$wallId (length ${w.length}mm)');
      final defaultSide = wallDefaultSide(w);
      var chosenSide = side == 0 ? defaultSide : (side > 0 ? 1 : -1);
      if (spaceId != null && spaceId != "") {
        final candidates = [1, -1].filter(s -> {
          final probe = wallAt(w, alongMm, s, 5.0);
          return roomAt(storey, probe.x, probe.y) == spaceId;
        });
        if (candidates.length != 1)
          return Err('Wall #$wallId has no face toward space #$spaceId at endpoint #${ep.id}');
        chosenSide = candidates[0];
      }
      final q = wallAt(w, alongMm, chosenSide, offsetMm);
      final front = wallAt(w, alongMm, chosenSide, 5.0);
      final detectedRoom = spaceId != null && spaceId != "" ? spaceId : roomAt(storey, front.x, front.y);
      final z = storey.elevation + heightMm;
      final pt = new RoutedPoint(ep.id, label, storey.id, q.x, q.y, z, ep.device, ep.circuit, ep.joint, ep.fixture);
      return Ok(new ResolvedEndpoint(ep, pt, storey, w, chosenSide, alongMm, offsetMm, detectedRoom));
    }
    return Err('Unknown wall #$wallId for endpoint #${ep.id}');
  }

  function resolveInSpace(ep:MepEndpoint, label:String, spaceId:String, xMm:Float, yMm:Float, zMm:Float,
      fromCeiling:Bool):Result<ResolvedEndpoint, String> {
    for (storey in plan.levels) {
      for (room in storey.spaces) if (room.id == spaceId) {
        final x = room.parts[0].x + xMm, y = room.parts[0].y + yMm;
        final z = fromCeiling ? ceilingAt(storey, x, y) - zMm : storey.elevation + zMm;
        final pt = new RoutedPoint(ep.id, label, storey.id, x, y, z, ep.device, ep.circuit, ep.joint, ep.fixture);
        return Ok(new ResolvedEndpoint(ep, pt, storey, null, 0, 0.0, 0.0, room.id));
      }
      for (room in storey.polygons) if (room.id == spaceId) {
        final west = room.corners.fold(Math.POSITIVE_INFINITY, (low, c) -> Math.min(low, c.x));
        final south = room.corners.fold(Math.POSITIVE_INFINITY, (low, c) -> Math.min(low, c.y));
        final x = west + xMm, y = south + yMm;
        if (!PolygonRoom.contains(room.outer, x, y))
          return Err('Endpoint #${ep.id} is outside polygon space #$spaceId');
        final z = fromCeiling ? ceilingAt(storey, x, y) - zMm : storey.elevation + zMm;
        final pt = new RoutedPoint(ep.id, label, storey.id, x, y, z, ep.device, ep.circuit, ep.joint, ep.fixture);
        return Ok(new ResolvedEndpoint(ep, pt, storey, null, 0, 0.0, 0.0, room.id));
      }
    }
    return Err('Unknown space #$spaceId for endpoint #${ep.id}');
  }

  // ---------------------------------------------------------------------------
  // Circuit routing (Electrical & ITED Telecom)
  // ---------------------------------------------------------------------------

  function routeCircuit(circuit:CircuitIntent):Result<Void, String> {
    if (circuit.system != "electrical" && circuit.system != "telecom")
      return Err('Circuit #${circuit.id} must use system "electrical" or "telecom", got "${circuit.system}"');
    if (circuit.diameterMm <= 0) return Err('Circuit #${circuit.id} diameter must be positive');
    if (circuit.targetIds.length == 0) return Err('Circuit #${circuit.id} requires at least one target endpoint');
    final limit = circuit.maxPointsPerCircuit;
    if (limit != null && circuit.targetIds.length > limit)
      return Err('Circuit #${circuit.id} has ${circuit.targetIds.length} targets, exceeding maxPointsPerCircuit=$limit');

    final source = endpointsById.get(circuit.sourceId);
    if (source == null) return Err('Unknown source endpoint #${circuit.sourceId} on circuit #${circuit.id}');
    final targets:Array<ResolvedEndpoint> = [];
    for (tid in circuit.targetIds) {
      final t = endpointsById.get(tid);
      if (t == null) return Err('Unknown target endpoint #$tid on circuit #${circuit.id}');
      if (t.storey.id != source.storey.id)
        return Err('Target #$tid is on level #${t.storey.id}, expected #${source.storey.id}');
      targets.push(t);
    }

    final useStar = switch circuit.topology {
      case Star: true;
      case TrunkAndBranch: false;
      case Auto: circuit.system == "telecom";
    };
    if (useStar) return routeStarCircuit(circuit, source, targets);
    return switch circuit.corridor {
      case HollowSkirting(heightMm, insetMm):
        routeSkirtingCircuit(circuit, source, targets, heightMm, insetMm);
      default:
        routeLoftCircuit(circuit, source, targets);
    };
  }

  function routeStarCircuit(circuit:CircuitIntent, source:ResolvedEndpoint,
      targets:Array<ResolvedEndpoint>):Result<Void, String> {
    final storey = source.storey;
    final loft = loftPolicy(circuit.corridor, circuit.loftTrunk);
    final labelBase = circuit.label == "" ? circuit.id : circuit.label;
    final radius = circuit.diameterMm / 2;
    final lanePitch = circuit.diameterMm + 16.0;
    final n = targets.length;
    final corridorName = corridorTag(circuit.corridor);
    final totalUpward = starTotalUpward.get(source.point.id) ?? n;

    for (k in 0...n) {
      final target = targets[k];
      final runId = n == 1 ? circuit.id : '${circuit.id}_${k + 1}';
      final runLabel = n == 1 ? labelBase : '$labelBase - ${target.point.label}';

      if (isDownwardWallEntry(source, target)) {
        final exitZ = storey.elevation + 200.0;
        final path:Array<Pt3> = [endpointPt(source)];
        var cur = path[0];
        cur = appendPt(cur, new Pt3(source.point.x, source.point.y, exitZ), path);
        cur = appendOrthogonalXY(cur, target.point.x, target.point.y, exitZ, path);
        appendPt(cur, endpointPt(target), path);
        runs.push(finalizeRun(runId, runLabel, circuit.system, circuit.diameterMm, storey.id, "wall-entry", path, [],
          false));
        continue;
      }

      final slot = starBusNext.get(source.point.id) ?? 0;
      starBusNext.set(source.point.id, slot + 1);

      final hops:Array<GirderHop> = [];
      final laneShift = (slot - (totalUpward - 1) / 2.0) * lanePitch;
      final srcCeilPt = ceilingProbe(source);
      final tgtCeilPt = ceilingProbe(target);
      final baseTrunkZ = loftZAt(storey, (srcCeilPt.x + tgtCeilPt.x) / 2, (srcCeilPt.y + tgtCeilPt.y) / 2, loft.drop,
        radius);

      // Direct ceiling-plenum route for roof entries located in the same room above ceiling without crossing loft trunks.
      if (target.point.device == "roof-entry" && target.wall == null && target.spaceId == source.spaceId
        && totalUpward > 3 && source.wall != null) {
        final tap = ensureStarCabinetTap(circuit, source, slot, totalUpward);
        final path:Array<Pt3> = [tap.pt];
        final wall = source.wall;
        final plenumZ = safePlenumZ(storey, wall, tap.pt.x, tap.pt.y, radius);
        var cur = appendPt(tap.pt, new Pt3(tap.pt.x, tap.pt.y, plenumZ), path);
        final stepPt = wall.vertical ? new Pt3(target.point.x, cur.y, plenumZ) : new Pt3(cur.x, target.point.y,
          plenumZ);
        cur = appendPt(cur, stepPt, path);
        cur = appendPt(cur, new Pt3(target.point.x, target.point.y, plenumZ), path);
        appendPt(cur, endpointPt(target), path);
        runs.push(finalizeRun(runId, runLabel, circuit.system, circuit.diameterMm, storey.id, corridorName, path, hops,
          false));
        requiredClearanceByRun.set(runId, loft.clearance);
        continue;
      }

      final zPitch = Math.max(34.0, circuit.diameterMm + 12.0);
      final candidateZs:Array<Float> = if (totalUpward <= 3 && highestLoftTopZ <= 0.0) {
        [baseTrunkZ + slot * (circuit.diameterMm + 12.0)];
      } else {
        [for (step in 0...14) baseTrunkZ + step * zPitch];
      };

      final targetWall = target.wall;
      var safeAlong = target.wallAlong;
      var targetPlenumZ = 0.0;
      if (targetWall != null) {
        targetPlenumZ = safePlenumZ(storey, targetWall, target.point.x, target.point.y, radius);
        safeAlong = chooseSafeVerticalAlong(storey, targetWall, target.wallAlong,
          Math.min(target.point.z, targetPlenumZ), targetPlenumZ, radius);
      }

      var bestPath:Array<Pt3> = [];
      var bestHops:Array<GirderHop> = [];
      var bestClashes = 2147483647;
      var chosenTrunkZ = candidateZs[0];

      final tapInfo = totalUpward > 3 && source.wall != null ? ensureStarCabinetTap(circuit, source, slot,
        totalUpward) : null;

      for (candZ in candidateZs) {
        final trialHops:Array<GirderHop> = [];
        final trialPath:Array<Pt3> = [];
        var cursor:Pt3;
        if (tapInfo != null) {
          trialPath.push(tapInfo.pt);
          cursor = cabinetTapExitSequence(source, tapInfo.pt, tapInfo.along, slot, candZ, radius, trialPath);
        } else {
          trialPath.push(endpointPt(source));
          cursor = cabinetExitSequence(source, slot, totalUpward, lanePitch, candZ, radius, trialPath);
        }

        // Honour any pinned via waypoints verbatim.
        for (vw in circuit.via) {
          final vPt = waypointPt(vw);
          cursor = appendOrthogonalWithHops(cursor, vPt, radius, loft.clearance, storey, trialHops, trialPath);
        }

        // Drop cleanly from loft to target device (stepping down before sloped eaves when needed).
        if (targetWall != null) {
          cursor = approachWallDrop(cursor, targetWall, target.wallSide, safeAlong, targetPlenumZ, candZ, laneShift,
            radius, loft.clearance, storey, trialHops, trialPath);
          final endPt = endpointPt(target);
          if (Math.abs(safeAlong - target.wallAlong) > 0.5) {
            final safeShaft = wallAt(targetWall, safeAlong, target.wallSide, target.wallOffset);
            cursor = appendPt(cursor, new Pt3(safeShaft.x, safeShaft.y, targetPlenumZ), trialPath);
            cursor = appendPt(cursor, new Pt3(safeShaft.x, safeShaft.y, endPt.z), trialPath);
            appendPt(cursor, endPt, trialPath);
          } else {
            cursor = appendPt(cursor, new Pt3(endPt.x, endPt.y, targetPlenumZ), trialPath);
            appendPt(cursor, endPt, trialPath);
          }
        } else {
          final targetDrop = targetLoftEntry(target, candZ, radius);
          final midTarget = new Pt3(targetDrop.x, targetDrop.y, candZ);
          cursor = routeLoftSpan(cursor, midTarget, laneShift, radius, loft.clearance, storey, trialHops, trialPath);
          appendDropToEndpoint(cursor, target, circuit.corridor, radius, trialPath);
        }

        final clashCount = countPolylineClashes(trialPath, radius)
          + countSelfOrRunOverlaps([], trialPath, radius);
        if (clashCount < bestClashes) {
          bestClashes = clashCount;
          bestPath = trialPath;
          bestHops = trialHops;
          chosenTrunkZ = candZ;
          if (clashCount == 0) break;
        }
      }

      if (targetWall != null) recordWallDrop(targetWall.id, safeAlong);
      if (chosenTrunkZ + radius > highestLoftTopZ) highestLoftTopZ = chosenTrunkZ + radius;

      final built = finalizeRun(runId, runLabel, circuit.system, circuit.diameterMm, storey.id, corridorName,
        bestPath, bestHops, false);
      runs.push(built);
      requiredClearanceByRun.set(runId, loft.clearance);
    }
    return Ok();
  }

  static function isDownwardWallEntry(source:ResolvedEndpoint, target:ResolvedEndpoint):Bool
    return target.point.device == "street-entry"
      || (target.wall != null && source.wall != null && target.wall.id == source.wall.id
      && target.point.z < source.point.z - 50.0);

  function ensureStarCabinetTap(circuit:CircuitIntent, source:ResolvedEndpoint, slot:Int,
      totalUpward:Int):{
        pt:Pt3,
        along:Float
      } {
    final cached = starBusTaps.get(source.point.id);
    if (cached != null) return cached[slot < cached.length ? slot : cached.length - 1];
    final wall = source.wall;
    if (wall == null) return {pt: endpointPt(source), along: source.wallAlong};
    final storey = source.storey;
    final maxDia = Math.max(circuit.diameterMm, starMaxDiameter.get(source.point.id) ?? circuit.diameterMm);
    final margin = maxDia / 2.0 + 6.0;
    final probe = wallAt(wall, source.wallAlong, source.wallSide, -20.0);
    final box = plan.building.serviceBoxes.find(b -> b.level == storey.id && b.holds(probe.x, probe.y, b.z + 10));
    final minA = box != null ? (wall.vertical ? (box.y - wall.y + margin) : (box.x - wall.x + margin))
      : Math.max(80.0, source.wallAlong - 200.0);
    final maxA = box != null ? (wall.vertical ? (box.y + box.depth - wall.y - margin)
      : (box.x + box.width - wall.x - margin))
      : Math.min(wall.length - 80.0, source.wallAlong + 200.0);
    final leftCount = Math.floor((totalUpward - 1) / 2.0);
    final rightCount = totalUpward - 1 - leftCount;
    final minCenterGap = maxDia / 2.0 + 25.0;
    final leftPitch = leftCount > 0 ? Math.min(55.0,
      Math.max(38.0, (source.wallAlong - minA) / leftCount)) : 0.0;
    final rightPitch = rightCount > 0 ? Math.min(55.0,
      Math.max(38.0, (maxA - source.wallAlong) / rightCount)) : 0.0;

    final alongs:Array<Float> = [];
    for (i in 0...leftCount) {
      final step = leftCount - i;
      final d = Math.max(minCenterGap + (step - 1) * 42.0, step * leftPitch);
      alongs.push(Math.round(Math.max(minA, source.wallAlong - d)) * 1.0);
    }
    alongs.push(source.wallAlong);
    for (i in 0...rightCount) {
      final step = i + 1;
      final d = Math.max(minCenterGap + (step - 1) * 42.0, step * rightPitch);
      alongs.push(Math.round(Math.min(maxA, source.wallAlong + d)) * 1.0);
    }

    final taps:Array<{pt:Pt3, along:Float}> = [];
    final leftTaps:Array<{pt:Pt3, along:Float}> = [];
    final rightTaps:Array<{pt:Pt3, along:Float}> = [];
    for (i in 0...alongs.length) {
      final a = alongs[i];
      if (Math.abs(a - source.wallAlong) <= 1.0) {
        taps.push({pt: endpointPt(source), along: source.wallAlong});
      } else {
        final xy = wallAt(wall, a, source.wallSide, source.wallOffset);
        final tid = '${source.point.id}_tap_${i + 1}';
        final pt = new Pt3(xy.x, xy.y, source.point.z, tid, true);
        final item = {pt: pt, along: a};
        taps.push(item);
        if (a < source.wallAlong) leftTaps.push(item);
        else rightTaps.push(item);
      }
    }
    leftTaps.sort((p, q) -> std.Comparison.compare(q.along, p.along));
    rightTaps.sort((p, q) -> std.Comparison.compare(p.along, q.along));
    if (leftTaps.length > 0) {
      final path:Array<Pt3> = [endpointPt(source)];
      for (t in leftTaps) path.push(t.pt);
      runs.push(finalizeRun('${source.point.id}_bus_l', '${source.point.label} left bus', circuit.system,
        Math.min(circuit.diameterMm, 25.0), storey.id, "cabinet-bus", path, [], false));
    }
    if (rightTaps.length > 0) {
      final path:Array<Pt3> = [endpointPt(source)];
      for (t in rightTaps) path.push(t.pt);
      runs.push(finalizeRun('${source.point.id}_bus_r', '${source.point.label} right bus', circuit.system,
        Math.min(circuit.diameterMm, 25.0), storey.id, "cabinet-bus", path, [], false));
    }
    starBusTaps.set(source.point.id, taps);
    return taps[slot < taps.length ? slot : taps.length - 1];
  }

  function cabinetTapExitSequence(source:ResolvedEndpoint, tap:Pt3, tapAlong:Float, slot:Int, trunkZ:Float,
      radius:Float, path:Array<Pt3>):Pt3 {
    final storey = source.storey;
    final wall = source.wall;
    if (wall == null) return appendPt(tap, new Pt3(tap.x, tap.y, trunkZ), path);
    final plenumZ = safePlenumZ(storey, wall, tap.x, tap.y, radius);
    var cur = tap;
    if (source.wallOffset < 0) cur = appendPt(cur, new Pt3(cur.x, cur.y, plenumZ), path);
    final baseInward = ROOM_EXIT_OFFSET + 200.0 + slot * (radius * 2 + 24.0);
    var chosenInward = baseInward;
    for (step in 0...32) {
      final dist = baseInward + step * 120.0;
      final out = wallAt(wall, tapAlong, source.wallSide, dist);
      final pPlenum = new Pt3(out.x, out.y, plenumZ);
      final pLoft = new Pt3(out.x, out.y, trunkZ);
      if (segmentHasNoClash(cur, pPlenum, radius) && segmentHasNoClash(pPlenum, pLoft, radius)
        && loftPointClearOfTrusses(out.x, out.y, trunkZ, radius)
        && segmentClearOfRuns(cur, pPlenum, radius) && segmentClearOfRuns(pPlenum, pLoft, radius)) {
        chosenInward = dist;
        break;
      }
    }
    final room = wallAt(wall, tapAlong, source.wallSide, chosenInward);
    cur = appendPt(cur, new Pt3(room.x, room.y, source.wallOffset < 0 ? plenumZ : cur.z), path);
    cur = appendPt(cur, new Pt3(room.x, room.y, trunkZ), path);
    return cur;
  }

  function routeSkirtingCircuit(circuit:CircuitIntent, source:ResolvedEndpoint, targets:Array<ResolvedEndpoint>,
      heightMm:Float, insetMm:Float):Result<Void, String> {
    final storey = source.storey;
    final loft = loftPolicy(circuit.corridor, circuit.loftTrunk);
    final labelBase = circuit.label == "" ? circuit.id : circuit.label;
    final radius = circuit.diameterMm / 2;
    final skirtingZ = resolveSkirtingZ(storey, heightMm, radius);
    final srcCeilPt = ceilingProbe(source);
    final requestedTrunkZ = loftZAt(storey, srcCeilPt.x, srcCeilPt.y, loft.drop, radius);
    final hub = allocateBoardHub(circuit, source, requestedTrunkZ, radius, loft.clearance);
    final boardRoot = hub.anchor;
    final trunkZ = hub.trunkZ;

    // Group targets by room while preserving deterministic encounter order.
    final roomOrder:Array<String> = [];
    final byRoom:Map<String, Array<ResolvedEndpoint>> = [];
    for (t in targets) {
      final key = t.spaceId ?? "__free__";
      final list = byRoom.get(key);
      if (list == null) {
        roomOrder.push(key);
        byRoom.set(key, [t]);
      } else list.push(t);
    }

    // Build loft trunk path through any pinned via waypoints first.
    var trunkAnchor = boardRoot;
    if (circuit.via.length > 0) {
      final viaHops:Array<GirderHop> = [];
      final viaPath:Array<Pt3> = [boardRoot];
      var cur = boardRoot;
      for (vw in circuit.via) {
        final vPt = waypointPt(vw);
        cur = appendOrthogonalWithHops(cur, vPt, radius, loft.clearance, storey, viaHops, viaPath);
      }
      final anchorId = '${circuit.id}_via_end';
      final pinnedEnd = new Pt3(cur.x, cur.y, cur.z, anchorId, true);
      viaPath[viaPath.length - 1] = pinnedEnd;
      runs.push(finalizeRun('${circuit.id}_trunk', '$labelBase trunk', circuit.system, circuit.diameterMm, storey.id,
        "loft-skirting", viaPath, viaHops, false));
      requiredClearanceByRun.set('${circuit.id}_trunk', loft.clearance);
      trunkAnchor = pinnedEnd;
    }

    var chainCounter = 0;
    final allChains:Array<{roomKey:String, space:Null<Space>, chain:Array<SkirtingEntry>}> = [];
    for (roomKey in roomOrder) {
      final group = byRoom.get(roomKey) ?? [];
      final space = storey.spaces.find(s -> s.id == roomKey);
      final chains = space != null ? partitionSkirtingChains(storey, space, group, skirtingZ, insetMm, radius)
        : [for (ep in group)[makeDirectSkirtingEntry(storey, ep, insetMm)]];
      for (chain in chains) allChains.push({roomKey: roomKey, space: space, chain: chain});
    }

    // Pre-select safe wall drops for every chain so feeder drops never collide across chains.
    final dropSpecs = [for (item in allChains) {
      final first = item.chain[0];
      final dropHint = skirtingDropHint(item.space, item.chain, radius);
      final spec = chooseSafeWallDrop(storey, first.wall, first.endpoint.wallSide, dropHint.preferred, skirtingZ,
        insetMm, trunkZ, radius, dropHint.avoid);
      recordWallDrop(first.wall.id, spec.along);
      spec;
    }];

    // Build one shared loft trunk spine when multiple skirting chains branch from the board so branches never overlap.
    final chainAnchors:Array<Pt3> = [];
    if (allChains.length == 1) {
      chainAnchors.push(trunkAnchor);
    } else {
      for (_ in 0...allChains.length) chainAnchors.push(trunkAnchor);
      final rootX = trunkAnchor.x;
      final spineY = trunkAnchor.y;
      final rootNode = Math.abs(trunkAnchor.z - trunkZ) > 0.5
        ? new Pt3(rootX, spineY, trunkZ, '${circuit.id}_hub', true) : trunkAnchor;
      if (Math.abs(trunkAnchor.z - trunkZ) > 0.5) {
        runs.push(finalizeRun('${circuit.id}_rise', '$labelBase loft riser', circuit.system, circuit.diameterMm,
          storey.id, "loft-trunk", [trunkAnchor, rootNode], [], false));
        requiredClearanceByRun.set('${circuit.id}_rise', loft.clearance);
      }
      final leftIndices:Array<Int> = [];
      final rightIndices:Array<Int> = [];
      for (ci in 0...allChains.length) {
        final jx = Math.round(dropSpecs[ci].roomX) * 1.0;
        if (Math.abs(jx - rootX) < 1.0) chainAnchors[ci] = rootNode;
        else if (jx < rootX) leftIndices.push(ci);
        else rightIndices.push(ci);
      }
      leftIndices.sort((a, b) -> std.Comparison.compare(dropSpecs[b].roomX, dropSpecs[a].roomX));
      rightIndices.sort((a, b) -> std.Comparison.compare(dropSpecs[a].roomX, dropSpecs[b].roomX));
      function emitSpineBranch(indices:Array<Int>, suffix:String):Void {
        if (indices.length == 0) return;
        final spineHops:Array<GirderHop> = [];
        final spinePath:Array<Pt3> = [rootNode];
        var spineCur = rootNode;
        for (ci in indices) {
          final jx = Math.round(dropSpecs[ci].roomX) * 1.0;
          final targetSpine = new Pt3(jx, spineY, trunkZ);
          if (Math.abs(targetSpine.x - spineCur.x) >= 1.0)
            spineCur = routeLoftSpan(spineCur, targetSpine, 0.0, radius, loft.clearance, storey, spineHops, spinePath);
          final jId = '${circuit.id}_tj${ci + 1}';
          final jNode = new Pt3(spineCur.x, spineCur.y, spineCur.z, jId, true);
          spinePath[spinePath.length - 1] = jNode;
          spineCur = jNode;
          chainAnchors[ci] = jNode;
        }
        if (spinePath.length >= 2) {
          final spineId = '${circuit.id}_spine$suffix';
          runs.push(finalizeRun(spineId, '$labelBase loft trunk', circuit.system, circuit.diameterMm, storey.id,
            "loft-trunk", spinePath, spineHops, false));
          requiredClearanceByRun.set(spineId, loft.clearance);
        }
      }
      emitSpineBranch(leftIndices, "_w");
      emitSpineBranch(rightIndices, "_e");
    }

    for (ci in 0...allChains.length) {
      final item = allChains[ci];
      final roomKey = item.roomKey, space = item.space, chain = item.chain;
      chainCounter++;
      final chainId = allChains.length == 1 ? circuit.id : '${circuit.id}_r$chainCounter';
      final chainLabel = roomKey == "__free__" ? labelBase : '$labelBase ($roomKey)';
      final first = chain[0];
      final dropSpec = dropSpecs[ci];

      final hops:Array<GirderHop> = [];
      final startAnchor = chainAnchors[ci];
      final path:Array<Pt3> = [startAnchor];
      var cur = approachWallDrop(startAnchor, first.wall, first.endpoint.wallSide, dropSpec.along, dropSpec.plenumZ,
        trunkZ, 0.0, radius, loft.clearance, storey, hops, path);

      // Step into stud bay -> drop to skirting -> step to skirting.
      cur = appendPt(cur, new Pt3(dropSpec.shaftX, dropSpec.shaftY, dropSpec.plenumZ), path);
      cur = appendPt(cur, new Pt3(dropSpec.shaftX, dropSpec.shaftY, skirtingZ), path);
      cur = appendPt(cur, new Pt3(dropSpec.skirtX, dropSpec.skirtY, skirtingZ), path);

      // Walk along room perimeter skirting through every target in this door-free chain.
      final footNodes:Array<Pt3> = [];
      for (idx in 0...chain.length) {
        final entry = chain[idx];
        if (space != null) cur = appendSkirtingWalk(cur, space, entry.footX, entry.footY, skirtingZ, insetMm, path);
        else cur = appendOrthogonalXY(cur, entry.footX, entry.footY, skirtingZ, path);
        final footId = idx < chain.length - 1 ? '${chainId}_foot_${idx + 1}' : "";
        final footNode = new Pt3(entry.footX, entry.footY, skirtingZ, footId, footId != "");
        if (dist3(path[path.length - 1], footNode) < 0.05) path[path.length - 1] = footNode;
        else path.push(footNode);
        cur = footNode;
        footNodes.push(footNode);
      }

      // Terminate the main skirting run into the final device in the chain.
      final lastEntry = chain[chain.length - 1];
      appendSkirtingRiser(cur, lastEntry, skirtingZ, path);
      runs.push(finalizeRun(chainId, chainLabel, circuit.system, circuit.diameterMm, storey.id, "hollow-skirting", path,
        hops, false));
      requiredClearanceByRun.set(chainId, loft.clearance);

      // Emit short orthogonal riser branches for earlier sockets in the chain (strict tree: each socket is a leaf).
      for (idx in 0...chain.length - 1) {
        final entry = chain[idx];
        final branchPath:Array<Pt3> = [footNodes[idx]];
        appendSkirtingRiser(footNodes[idx], entry, skirtingZ, branchPath);
        final branchId = '${chainId}_s${idx + 1}';
        runs.push(finalizeRun(branchId, '${entry.endpoint.point.label} riser', circuit.system, circuit.diameterMm,
          storey.id, "hollow-skirting", branchPath, [], false));
        requiredClearanceByRun.set(branchId, loft.clearance);
      }
    }
    return Ok();
  }

  function routeLoftCircuit(circuit:CircuitIntent, source:ResolvedEndpoint,
      targets:Array<ResolvedEndpoint>):Result<Void, String> {
    final storey = source.storey;
    final loft = loftPolicy(circuit.corridor, circuit.loftTrunk);
    final labelBase = circuit.label == "" ? circuit.id : circuit.label;
    final radius = circuit.diameterMm / 2;
    final srcCeilPt = ceilingProbe(source);
    final requestedTrunkZ = loftZAt(storey, srcCeilPt.x, srcCeilPt.y, loft.drop, radius);
    final corridorName = corridorTag(circuit.corridor);

    // Order targets deterministically by nearest-neighbor from source to minimize trunk length.
    final ordered = orderTargetsNearest(source, targets);

    // If source is already at loft height (e.g. direct loft trunk point), start directly without a wall riser.
    final sourceAtLoft = Math.abs(source.point.z - requestedTrunkZ) < 1.0 && source.wall == null;
    final hub = sourceAtLoft ? {anchor: endpointPt(source), trunkZ: requestedTrunkZ}
      : allocateBoardHub(circuit, source, requestedTrunkZ, radius, loft.clearance);
    final startNode = hub.anchor;
    final trunkZ = hub.trunkZ;

    // For 3+ targets without manual via overrides, build a planar Prim MST tree in the loft so branches never self-cross.
    if (ordered.length >= 3 && circuit.via.length == 0) {
      final treeNodes:Array<Pt3> = [];
      var rootNode = startNode;
      if (Math.abs(rootNode.z - trunkZ) > 0.5) {
        final risen = new Pt3(rootNode.x, rootNode.y, trunkZ, '${circuit.id}_root', true);
        runs.push(finalizeRun('${circuit.id}_rise', '$labelBase loft riser', circuit.system, circuit.diameterMm,
          storey.id, corridorName, [rootNode, risen], [], false));
        requiredClearanceByRun.set('${circuit.id}_rise', loft.clearance);
        rootNode = risen;
      }
      treeNodes.push(rootNode);

      final remaining = targets.copy();
      var edgeIndex = 0;
      while (remaining.length > 0) {
        var bestNodeIdx = 0, bestRemIdx = 0, bestDist = Math.POSITIVE_INFINITY;
        for (ni in 0...treeNodes.length) {
          final n = treeNodes[ni];
          for (ri in 0...remaining.length) {
            final t = remaining[ri];
            final entry = targetLoftEntry(t, trunkZ, radius);
            final dx = entry.x - n.x, dy = entry.y - n.y;
            final d = dx * dx + dy * dy;
            if (d < bestDist) {
              bestDist = d;
              bestNodeIdx = ni;
              bestRemIdx = ri;
            }
          }
        }
        final parentNode = treeNodes[bestNodeIdx];
        final target = remaining.splice(bestRemIdx, 1)[0];
        edgeIndex++;
        final entry = targetLoftEntry(target, trunkZ, radius);
        final targetAtLoft = Math.abs(target.point.z - trunkZ) < 1.0 && target.wall == null;
        final jId = '${circuit.id}_j$edgeIndex';
        final destPt = targetAtLoft ? endpointPt(target) : new Pt3(entry.x, entry.y, trunkZ, jId, true);

        final edgeHops:Array<GirderHop> = [];
        final edgePath:Array<Pt3> = [parentNode];
        var cur = routeLoftSpan(parentNode, destPt, 0.0, radius, loft.clearance, storey, edgeHops, edgePath);
        if (!targetAtLoft) {
          final jNode = new Pt3(cur.x, cur.y, cur.z, jId, true);
          edgePath[edgePath.length - 1] = jNode;
          treeNodes.push(jNode);
          final edgeId = edgeIndex == 1 ? circuit.id : '${circuit.id}_t$edgeIndex';
          runs.push(finalizeRun(edgeId, edgeIndex == 1 ? labelBase : '$labelBase (${target.point.label})',
            circuit.system, circuit.diameterMm, storey.id, corridorName, edgePath, edgeHops, false));
          requiredClearanceByRun.set(edgeId, loft.clearance);

          final dropPath:Array<Pt3> = [jNode];
          appendDropToEndpoint(jNode, target, circuit.corridor, radius, dropPath);
          final dropId = '${circuit.id}_b$edgeIndex';
          runs.push(finalizeRun(dropId, '${target.point.label} drop', circuit.system, circuit.diameterMm, storey.id,
            corridorName, dropPath, [], false));
          requiredClearanceByRun.set(dropId, loft.clearance);
        } else {
          final edgeId = edgeIndex == 1 ? circuit.id : '${circuit.id}_t$edgeIndex';
          runs.push(finalizeRun(edgeId, edgeIndex == 1 ? labelBase : '$labelBase (${target.point.label})',
            circuit.system, circuit.diameterMm, storey.id, corridorName, edgePath, edgeHops, false));
          requiredClearanceByRun.set(edgeId, loft.clearance);
        }
      }
      return Ok();
    }

    final hops:Array<GirderHop> = [];
    final trunkPath:Array<Pt3> = [startNode];
    var cur = startNode;

    // Honour pinned via waypoints verbatim along the main trunk.
    for (vw in circuit.via) {
      final vPt = waypointPt(vw);
      cur = appendOrthogonalWithHops(cur, vPt, radius, loft.clearance, storey, hops, trunkPath);
    }

    final junctions:Array<Pt3> = [];
    for (i in 0...ordered.length) {
      final target = ordered[i];
      final entry = targetLoftEntry(target, trunkZ, radius);
      final targetAtLoft = Math.abs(target.point.z - trunkZ) < 1.0 && target.wall == null;
      final destPt = targetAtLoft ? endpointPt(target) : new Pt3(entry.x, entry.y, trunkZ);
      cur = routeLoftSpan(cur, destPt, 0.0, radius, loft.clearance, storey, hops, trunkPath);
      if (i < ordered.length - 1) {
        final jId = '${circuit.id}_j${i + 1}';
        final jNode = new Pt3(cur.x, cur.y, cur.z, jId, true);
        trunkPath[trunkPath.length - 1] = jNode;
        cur = jNode;
        junctions.push(jNode);
      } else if (!targetAtLoft) {
        appendDropToEndpoint(cur, target, circuit.corridor, radius, trunkPath);
      }
    }

    runs.push(finalizeRun(circuit.id, labelBase, circuit.system, circuit.diameterMm, storey.id, corridorName,
      trunkPath, hops, false));
    requiredClearanceByRun.set(circuit.id, loft.clearance);

    // Emit drop branches for intermediate targets.
    for (i in 0...ordered.length - 1) {
      final target = ordered[i];
      final branchPath:Array<Pt3> = [junctions[i]];
      appendDropToEndpoint(junctions[i], target, circuit.corridor, radius, branchPath);
      final branchId = '${circuit.id}_b${i + 1}';
      runs.push(finalizeRun(branchId, '${target.point.label} drop', circuit.system, circuit.diameterMm, storey.id,
        corridorName, branchPath, [], false));
      requiredClearanceByRun.set(branchId, loft.clearance);
    }
    return Ok();
  }

  function allocateBoardHub(circuit:CircuitIntent, source:ResolvedEndpoint, requestedTrunkZ:Float, radius:Float,
      clearance:Float):{
        anchor:Pt3,
        trunkZ:Float
      } {
    final total = boardCircuitTotals.get(source.point.id) ?? 1;
    if (total <= 1 || circuit.via.length > 0)
      return {anchor: ensureBoardLoftRoot(circuit, source, requestedTrunkZ, radius, clearance),
        trunkZ: requestedTrunkZ};

    var hubs = boardHubs.get(source.point.id);
    final baseZ = boardHubBaseZ.get(source.point.id) ?? requestedTrunkZ;
    if (hubs == null) {
      final storey = source.storey;
      final path:Array<Pt3> = [endpointPt(source)];
      var cur = path[0];
      final wall = source.wall;
      if (wall != null) {
        final plenumZ = safePlenumZ(storey, wall, source.point.x, source.point.y, radius);
        final room = wallAt(wall, source.wallAlong, source.wallSide, ROOM_EXIT_OFFSET);
        if (source.wallOffset < 0) {
          cur = appendPt(cur, new Pt3(source.point.x, source.point.y, plenumZ), path);
          cur = appendPt(cur, new Pt3(room.x, room.y, plenumZ), path);
        } else {
          cur = appendPt(cur, new Pt3(room.x, room.y, source.point.z), path);
        }
        cur = appendPt(cur, new Pt3(room.x, room.y, baseZ), path);
      } else if (Math.abs(source.point.z - baseZ) > 0.5) {
        cur = appendPt(cur, new Pt3(source.point.x, source.point.y, baseZ), path);
      }
      hubs = [];
      for (i in 0...total) {
        final inward = 520.0 + i * 180.0;
        final pos = wall != null ? wallAt(wall, source.wallAlong, source.wallSide, inward)
          : {x: cur.x, y: cur.y + inward};
        final hubPt = new Pt3(pos.x, pos.y, baseZ, '${source.point.id}_hub_${i + 1}', true);
        cur = appendPt(cur, hubPt, path);
        hubs.push(hubPt);
      }
      final riserId = '${source.point.id}_riser';
      runs.push(finalizeRun(riserId, '${source.point.label} riser', circuit.system, circuit.diameterMm, storey.id,
        "loft-riser", path, [], false));
      requiredClearanceByRun.set(riserId, clearance);
      boardHubs.set(source.point.id, hubs);
      boardHubBaseZ.set(source.point.id, baseZ);
    }

    final idx = boardHubNext.get(source.point.id) ?? 0;
    boardHubNext.set(source.point.id, idx + 1);
    final anchor = hubs[idx < hubs.length ? idx : hubs.length - 1];
    // Reserve the baseZ spine layer so first circuit rises cleanly above the horizontal manifold spine.
    if (highestLoftTopZ < baseZ + radius) highestLoftTopZ = baseZ + radius;
    final trunkZ = allocateLoftZ(Math.max(requestedTrunkZ, baseZ), radius);
    return {anchor: anchor, trunkZ: trunkZ};
  }

  function allocateLoftZ(minZ:Float, radius:Float):Float {
    final z = highestLoftTopZ <= 0.0 ? minZ : Math.max(minZ, Math.ceil(highestLoftTopZ + radius + 12.0));
    highestLoftTopZ = z + radius;
    return z;
  }

  function approachWallDrop(cur:Pt3, wall:Wall, side:Int, safeAlong:Float, plenumZ:Float, trunkZ:Float,
      laneShift:Float, radius:Float, clearanceMm:Float, storey:Storey, hops:Array<GirderHop>,
      path:Array<Pt3>):Pt3 {
    final dropRoom = wallAt(wall, safeAlong, side, ROOM_EXIT_OFFSET);
    final directTop = new Pt3(dropRoom.x, dropRoom.y, trunkZ);
    final directBot = new Pt3(dropRoom.x, dropRoom.y, plenumZ);
    final directClean = segmentHasNoClash(directTop, directBot, radius)
      && loftPointClearOfTrusses(dropRoom.x, dropRoom.y, trunkZ, radius)
      && segmentClearOfRuns(directTop, directBot, radius);
    if (directClean) {
      var at = routeLoftSpan(cur, directTop, laneShift, radius, clearanceMm, storey, hops, path);
      return appendPt(at, directBot, path);
    }
    // Step down into the clear ceiling plenum inward from the sloped eave before approaching the wall face.
    var chosenInward = ROOM_EXIT_OFFSET + 600.0;
    for (step in 1...30) {
      final dist = ROOM_EXIT_OFFSET + step * 150.0;
      final q = wallAt(wall, safeAlong, side, dist);
      final qTop = new Pt3(q.x, q.y, trunkZ);
      final qBot = new Pt3(q.x, q.y, plenumZ);
      if (segmentHasNoClash(qTop, qBot, radius) && segmentHasNoClash(qBot, directBot, radius)
        && loftPointClearOfTrusses(q.x, q.y, trunkZ, radius)
        && segmentClearOfRuns(qTop, qBot, radius) && segmentClearOfRuns(qBot, directBot, radius)) {
        chosenInward = dist;
        break;
      }
    }
    final inward = wallAt(wall, safeAlong, side, chosenInward);
    var at = routeLoftSpan(cur, new Pt3(inward.x, inward.y, trunkZ), laneShift, radius, clearanceMm, storey, hops,
      path);
    at = appendPt(at, new Pt3(inward.x, inward.y, plenumZ), path);
    return appendPt(at, directBot, path);
  }

  /** Ensure a loft vertex sits strictly below sloped roof trusses/cassettes rather than wedged between two trusses. */
  function loftPointClearOfTrusses(x:Float, y:Float, z:Float, radius:Float):Bool {
    final probe = 500.0;
    return segmentHasNoClash(new Pt3(x - probe, y, z), new Pt3(x + probe, y, z), radius)
      && segmentHasNoClash(new Pt3(x, y - probe, z), new Pt3(x, y + probe, z), radius);
  }

  function recordWallDrop(wallId:String, along:Float):Void {
    final list = usedWallDrops.get(wallId);
    if (list == null) usedWallDrops.set(wallId, [along]);
    else list.push(along);
  }

  function ensureBoardLoftRoot(circuit:CircuitIntent, source:ResolvedEndpoint, trunkZ:Float, radius:Float,
      clearance:Float):Pt3 {
    final cached = boardLoftRoots.get(source.point.id);
    if (cached != null) return cached;
    final storey = source.storey;
    final path:Array<Pt3> = [endpointPt(source)];
    var cur = path[0];
    final wall = source.wall;
    if (wall != null) {
      final plenumZ = safePlenumZ(storey, wall, source.point.x, source.point.y, radius);
      final room = wallAt(wall, source.wallAlong, source.wallSide, ROOM_EXIT_OFFSET);
      if (source.wallOffset < 0) {
        cur = appendPt(cur, new Pt3(source.point.x, source.point.y, plenumZ), path);
        cur = appendPt(cur, new Pt3(room.x, room.y, plenumZ), path);
      } else {
        cur = appendPt(cur, new Pt3(room.x, room.y, source.point.z), path);
      }
      cur = appendPt(cur, new Pt3(room.x, room.y, trunkZ), path);
    } else if (Math.abs(source.point.z - trunkZ) > 0.5) {
      cur = appendPt(cur, new Pt3(source.point.x, source.point.y, trunkZ), path);
    }
    final rootId = '${source.point.id}_loft';
    final rootPt = new Pt3(cur.x, cur.y, cur.z, rootId, true);
    if (dist3(path[path.length - 1], rootPt) < 0.05) path[path.length - 1] = rootPt;
    else path.push(rootPt);
    if (path.length >= 2) {
      final riserId = '${source.point.id}_riser';
      runs.push(finalizeRun(riserId, '${source.point.label} riser', circuit.system, circuit.diameterMm, storey.id,
        "loft-riser", path, [], false));
      requiredClearanceByRun.set(riserId, clearance);
    }
    boardLoftRoots.set(source.point.id, rootPt);
    return rootPt;
  }

  function cabinetExitSequence(source:ResolvedEndpoint, index:Int, total:Int, lanePitch:Float, trunkZ:Float,
      radius:Float, path:Array<Pt3>):Pt3 {
    final storey = source.storey;
    final wall = source.wall;
    var cur = path[0];
    final c = index - (total - 1) / 2.0;
    if (wall != null) {
      final plenumZ = safePlenumZ(storey, wall, source.point.x, source.point.y, radius);
      final alongShift = chooseCabinetExitAlong(storey, wall, source.wallAlong, c, lanePitch, radius);
      // Fan out orthogonally inside cabinet zone so star conduits leave in non-collinear directions.
      final exitXY = wallAt(wall, alongShift, source.wallSide, source.wallOffset);
      if (Math.abs(alongShift - source.wallAlong) > 0.5) {
        final zStagger = total > 3 ? (index % 2 == 0 ? 0.0 : lanePitch) : 0.0;
        if (zStagger > 0) cur = appendPt(cur, new Pt3(cur.x, cur.y, cur.z + zStagger), path);
        cur = appendPt(cur, new Pt3(exitXY.x, exitXY.y, cur.z), path);
      }
      final room = wallAt(wall, alongShift, source.wallSide, ROOM_EXIT_OFFSET + index * (radius * 2 + 12.0));
      if (source.wallOffset < 0) {
        cur = appendPt(cur, new Pt3(cur.x, cur.y, plenumZ), path);
        cur = appendPt(cur, new Pt3(room.x, room.y, plenumZ), path);
      } else {
        cur = appendPt(cur, new Pt3(room.x, room.y, cur.z), path);
      }
      cur = appendPt(cur, new Pt3(room.x, room.y, trunkZ), path);
    } else {
      final dx = c * lanePitch;
      if (Math.abs(dx) > 0.5) cur = appendPt(cur, new Pt3(cur.x + dx, cur.y, cur.z), path);
      cur = appendPt(cur, new Pt3(cur.x, cur.y, trunkZ), path);
    }
    return cur;
  }

  function chooseCabinetExitAlong(storey:Storey, wall:Wall, baseAlong:Float, centeredIndex:Float, pitch:Float,
      radius:Float):Float {
    final desired = Math.max(80.0, Math.min(wall.length - 80.0, baseAlong + centeredIndex * pitch));
    if (Math.abs(centeredIndex) < 1e-6) return baseAlong;
    final box = plan.building.serviceBoxes.find(b -> b.level == storey.id
      && b.holds(wallAt(wall, baseAlong, wallDefaultSide(wall), -20.0).x,
      wallAt(wall, baseAlong, wallDefaultSide(wall), -20.0).y, b.z + 10));
    if (box == null) return desired;
    final minA = wall.vertical ? (box.y - wall.y + radius + 5.0) : (box.x - wall.x + radius + 5.0);
    final maxA = wall.vertical ? (box.y + box.depth - wall.y - radius - 5.0) : (box.x + box.width - wall.x - radius
      - 5.0);
    return Math.max(minA, Math.min(maxA, desired));
  }

  // ---------------------------------------------------------------------------
  // Plumbing & HVAC pipe routing
  // ---------------------------------------------------------------------------

  function routePipe(pipe:PipeIntent):Result<Void, String> {
    final allowed = ["cold", "hot", "waste", "rain", "refrigerant", "condensate", "extract"];
    if (!allowed.contains(pipe.system))
      return Err('Unsupported pipe system "${pipe.system}" on pipe #${pipe.id}');
    if (pipe.diameterMm <= 0) return Err('Pipe #${pipe.id} diameter must be positive');
    final from = endpointsById.get(pipe.fromId);
    if (from == null) return Err('Unknown start endpoint #${pipe.fromId} on pipe #${pipe.id}');
    final to = endpointsById.get(pipe.toId);
    if (to == null) return Err('Unknown end endpoint #${pipe.toId} on pipe #${pipe.id}');
    if (from.storey.id != to.storey.id)
      return Err('Pipe #${pipe.id} spans levels #${from.storey.id} and #${to.storey.id}');

    final isGravity = pipe.system == "waste" || pipe.system == "condensate" || pipe.system == "rain";
    final minSlope = pipe.minSlopePercent ?? (isGravity ? 1.0 : 0.0);
    if (isGravity || minSlope > 0) return routeGravityPipe(pipe, from, to, minSlope);
    return routePressurizedPipe(pipe, from, to);
  }

  function routeGravityPipe(pipe:PipeIntent, from:ResolvedEndpoint, to:ResolvedEndpoint,
      minSlopePercent:Float):Result<Void, String> {
    if (to.point.z >= from.point.z)
      return Err('Gravity ${pipe.system} pipe #${pipe.id} cannot run uphill or flat (from z=${from.point.z}mm to z=${to.point.z}mm)');
    final storey = from.storey;
    final label = pipe.label == "" ? pipe.id : pipe.label;
    final corridorName = corridorTag(pipe.corridor);

    // Pinned via waypoints are preserved verbatim and strictly validated for monotonic gravity slope.
    if (pipe.via.length > 0) {
      final path:Array<Pt3> = [endpointPt(from)];
      var prev = path[0];
      for (vw in pipe.via) {
        final next = waypointPt(vw);
        if (next.z >= prev.z)
          return Err('Gravity ${pipe.system} pipe #${pipe.id} via waypoint climbs or is flat (${prev.z}mm -> ${next.z}mm)');
        final h = Math.sqrt((next.x - prev.x) * (next.x - prev.x) + (next.y - prev.y) * (next.y - prev.y));
        if (h > 1e-3 && (prev.z - next.z) / h * 100.0 < minSlopePercent - 1e-6)
          return Err('Gravity ${pipe.system} pipe #${pipe.id} via segment falls below ${minSlopePercent}% slope');
        path.push(next);
        prev = next;
      }
      final endPt = endpointPt(to);
      if (endPt.z >= prev.z)
        return Err('Gravity ${pipe.system} pipe #${pipe.id} final segment climbs or is flat (${prev.z}mm -> ${endPt.z}mm)');
      final lastH = Math.sqrt((endPt.x - prev.x) * (endPt.x - prev.x) + (endPt.y - prev.y) * (endPt.y - prev.y));
      if (lastH > 1e-3 && (prev.z - endPt.z) / lastH * 100.0 < minSlopePercent - 1e-6)
        return Err('Gravity ${pipe.system} pipe #${pipe.id} final segment falls below ${minSlopePercent}% slope');
      path.push(endPt);
      runs.push(finalizeRun(pipe.id, label, pipe.system, pipe.diameterMm, storey.id, corridorName, path, [], false));
      requiredSlopeByRun.set(pipe.id, minSlopePercent);
      return Ok();
    }

    // Build orthogonal XY polyline according to corridor policy.
    final xy = buildPipeXY(storey, from, to, pipe.corridor, pipe.diameterMm / 2);
    var totalHoriz = 0.0;
    for (i in 1...xy.length)
      totalHoriz += Math.sqrt((xy[i].x - xy[i - 1].x) * (xy[i].x - xy[i - 1].x)
        + (xy[i].y - xy[i - 1].y) * (xy[i].y - xy[i - 1].y));

    final availableFall = from.point.z - to.point.z;
    final requiredFall = totalHoriz * (minSlopePercent / 100.0);
    if (totalHoriz > 1e-3 && availableFall < requiredFall - 1e-6)
      return Err('Gravity ${pipe.system} pipe #${pipe.id} requires ${Math.round(requiredFall)}mm drop for ${minSlopePercent}% slope over ${Math.round(totalHoriz)}mm, but only ${Math.round(availableFall)}mm is available');

    final path:Array<Pt3> = [endpointPt(from)];
    if (totalHoriz <= 1e-3) {
      path.push(endpointPt(to));
    } else {
      // Choose starting elevation of the sloped horizontal run.
      final targetRunZ = switch pipe.corridor {
        case UnderSlab(depthMm): storey.elevation - depthMm;
        case ServiceChase(_), WallCavity, HollowSkirting(_, _), LoftTrunk(_, _): from.point.z;
      };
      var runStartZ = Math.min(from.point.z, Math.max(targetRunZ, to.point.z + requiredFall));
      if (runStartZ < from.point.z - 0.5) {
        if (runStartZ < to.point.z + requiredFall) runStartZ = to.point.z + requiredFall;
        if (runStartZ > from.point.z) runStartZ = from.point.z;
        if (runStartZ < from.point.z - 0.5) path.push(new Pt3(xy[0].x, xy[0].y, runStartZ));
      }

      // Compute gentle, monotonic slope >= minSlopePercent leaving headroom for a clean terminal vertical drop when available.
      final remainingFall = runStartZ - to.point.z;
      final preferredSlope = Math.max(minSlopePercent, 2.0);
      final preferredFall = totalHoriz * (preferredSlope / 100.0);
      final horizFall = if (remainingFall > preferredFall + 10.0) preferredFall
        else if (remainingFall > requiredFall + 1.0) Math.max(requiredFall, remainingFall * 0.5)
        else remainingFall;
      final effectiveSlope = horizFall / totalHoriz;

      var curZ = runStartZ;
      for (i in 1...xy.length) {
        final dx = xy[i].x - xy[i - 1].x, dy = xy[i].y - xy[i - 1].y;
        final segH = Math.sqrt(dx * dx + dy * dy);
        if (segH < 0.05) continue;
        final isLastHoriz = i == xy.length - 1;
        var nextZ = curZ - segH * effectiveSlope;
        if (nextZ >= curZ - 0.5) nextZ = Math.max(to.point.z, curZ - Math.max(1.0, segH * minSlopePercent / 100.0));
        if (nextZ < to.point.z) nextZ = to.point.z;
        // Snap cleanly to integer mm when slope still satisfies minSlopePercent.
        final snapped = Math.floor(nextZ);
        if (snapped >= to.point.z && (curZ - snapped) / segH * 100.0 >= minSlopePercent - 1e-6 && snapped < curZ)
          nextZ = snapped;
        if (isLastHoriz && Math.abs(nextZ - to.point.z) < 0.5) nextZ = to.point.z;
        curZ = nextZ;
        if (isLastHoriz && Math.abs(curZ - to.point.z) < 1e-4) path.push(endpointPt(to));
        else path.push(new Pt3(xy[i].x, xy[i].y, curZ));
      }
      final last = path[path.length - 1];
      if (dist3(last, endpointPt(to)) > 0.05) path.push(endpointPt(to));
    }

    runs.push(finalizeRun(pipe.id, label, pipe.system, pipe.diameterMm, storey.id, corridorName, path, [], false));
    requiredSlopeByRun.set(pipe.id, minSlopePercent);
    return Ok();
  }

  function routePressurizedPipe(pipe:PipeIntent, from:ResolvedEndpoint, to:ResolvedEndpoint):Result<Void, String> {
    final storey = from.storey;
    final label = pipe.label == "" ? pipe.id : pipe.label;
    final radius = pipe.diameterMm / 2;
    final corridorName = corridorTag(pipe.corridor);
    final hops:Array<GirderHop> = [];
    final path:Array<Pt3> = [endpointPt(from)];
    var cur = path[0];

    if (pipe.via.length > 0) {
      final clearance = switch pipe.corridor {
        case LoftTrunk(_, c): c;
        default: DEFAULT_GIRDER_CLEARANCE;
      };
      for (vw in pipe.via) {
        final vPt = waypointPt(vw);
        cur = appendOrthogonalWithHops(cur, vPt, radius, clearance, storey, hops, path);
      }
      cur = appendOrthogonalWithHops(cur, endpointPt(to), radius, clearance, storey, hops, path);
      runs.push(finalizeRun(pipe.id, label, pipe.system, pipe.diameterMm, storey.id, corridorName, path, hops, false));
      requiredClearanceByRun.set(pipe.id, clearance);
      return Ok();
    }

    switch pipe.corridor {
      case LoftTrunk(dropMm, clearanceMm):
        final trunkZ = loftZAt(storey, (from.point.x + to.point.x) / 2, (from.point.y + to.point.y) / 2, dropMm,
          radius);
        final startLoft = targetLoftEntry(from, trunkZ, radius);
        if (from.wall != null && from.wallOffset < 0) {
          final pz = safePlenumZ(storey, from.wall, from.point.x, from.point.y, radius);
          cur = appendPt(cur, new Pt3(from.point.x, from.point.y, pz), path);
          cur = appendPt(cur, new Pt3(startLoft.x, startLoft.y, pz), path);
        } else if (Math.abs(startLoft.x - cur.x) > 0.5 || Math.abs(startLoft.y - cur.y) > 0.5) {
          cur = appendPt(cur, new Pt3(startLoft.x, startLoft.y, cur.z), path);
        }
        cur = appendPt(cur, new Pt3(startLoft.x, startLoft.y, trunkZ), path);
        final endLoft = targetLoftEntry(to, trunkZ, radius);
        cur = routeLoftSpan(cur, new Pt3(endLoft.x, endLoft.y, trunkZ), 0.0, radius, clearanceMm, storey, hops, path);
        appendDropToEndpoint(cur, to, pipe.corridor, radius, path);
        requiredClearanceByRun.set(pipe.id, clearanceMm);
      case ServiceChase(wallId):
        final xy = buildPipeXY(storey, from, to, ServiceChase(wallId), radius);
        final runZ = Math.min(from.point.z, to.point.z);
        if (Math.abs(cur.z - runZ) > 0.5) cur = appendPt(cur, new Pt3(cur.x, cur.y, runZ), path);
        for (i in 1...xy.length) cur = appendPt(cur, new Pt3(xy[i].x, xy[i].y, runZ), path);
        cur = appendPt(cur, endpointPt(to), path);
      case UnderSlab(depthMm):
        final slabZ = storey.elevation - depthMm;
        cur = appendPt(cur, new Pt3(cur.x, cur.y, slabZ), path);
        final xy = buildPipeXY(storey, from, to, UnderSlab(depthMm), radius);
        for (i in 1...xy.length) cur = appendPt(cur, new Pt3(xy[i].x, xy[i].y, slabZ), path);
        cur = appendPt(cur, endpointPt(to), path);
      case HollowSkirting(heightMm, insetMm):
        final skZ = resolveSkirtingZ(storey, heightMm, radius);
        cur = appendPt(cur, new Pt3(cur.x, cur.y, skZ), path);
        final xy = buildPipeXY(storey, from, to, HollowSkirting(heightMm, insetMm), radius);
        for (i in 1...xy.length) cur = appendPt(cur, new Pt3(xy[i].x, xy[i].y, skZ), path);
        cur = appendPt(cur, endpointPt(to), path);
      case WallCavity:
        // Direct orthogonal transition (e.g. AC refrigerant through wall at indoor height, then vertical drop outside).
        final xy = buildPipeXY(storey, from, to, WallCavity, radius);
        for (i in 1...xy.length) cur = appendPt(cur, new Pt3(xy[i].x, xy[i].y, from.point.z), path);
        cur = appendPt(cur, endpointPt(to), path);
    }

    runs.push(finalizeRun(pipe.id, label, pipe.system, pipe.diameterMm, storey.id, corridorName, path, hops, false));
    return Ok();
  }

  function buildPipeXY(storey:Storey, from:ResolvedEndpoint, to:ResolvedEndpoint, corridor:RoutingCorridor,
      radius:Float):Array<{
        x:Float,
        y:Float
      }> {
    final ax = from.point.x, ay = from.point.y, bx = to.point.x, by = to.point.y;
    if (corridor is ServiceChase(wallId)) {
      final frame = findServiceFrameOnWall(storey, wallId);
      if (frame != null) {
        final chaseCoord = serviceFramePipeCoord(frame, radius);
        if (frame.alongX()) return dedupXY([
          {x: ax, y: ay},
          {x: ax, y: chaseCoord},
          {x: bx, y: chaseCoord},
          {x: bx, y: by}
        ]);
        return dedupXY([{x: ax, y: ay}, {x: chaseCoord, y: ay}, {x: chaseCoord, y: by}, {x: bx, y: by}]);
      }
      final wall = storey.walls.find(w -> w.id == wallId || plan.wallBlock(w.id)?.id == wallId);
      if (wall != null) {
        final face = wallAt(wall, 0.0, wallDefaultSide(wall), radius + 15.0);
        if (wall.vertical) return dedupXY([{x: ax, y: ay}, {x: face.x, y: ay}, {x: face.x, y: by}, {x: bx, y: by}]);
        return dedupXY([{x: ax, y: ay}, {x: ax, y: face.y}, {x: bx, y: face.y}, {x: bx, y: by}]);
      }
    }
    if (Math.abs(ax - bx) < 0.5 || Math.abs(ay - by) < 0.5) return dedupXY([{x: ax, y: ay}, {x: bx, y: by}]);
    // Choose the orthogonal L-bend that stays cleaner of framing obstacles.
    final c1 = dedupXY([{x: ax, y: ay}, {x: bx, y: ay}, {x: bx, y: by}]);
    final c2 = dedupXY([{x: ax, y: ay}, {x: ax, y: by}, {x: bx, y: by}]);
    final z = Math.min(from.point.z, to.point.z);
    final h1 = countXYClashes(c1, z, radius);
    final h2 = countXYClashes(c2, z, radius);
    return h1 <= h2 ? c1 : c2;
  }

  function findServiceFrameOnWall(storey:Storey, wallId:String):Null<ServiceFrame> {
    final wall = storey.walls.find(w -> w.id == wallId || plan.wallBlock(w.id)?.id == wallId);
    if (wall == null) return null;
    for (sf in plan.building.serviceFrames) {
      if (sf.level != storey.id) continue;
      if (sf.alongX() != !wall.vertical) continue;
      final cx = sf.x + sf.width / 2.0, cy = sf.y + sf.depth / 2.0;
      final dist = wall.vertical ? Math.abs(cx - wall.x) : Math.abs(cy - wall.y);
      if (dist <= wall.assembly.thickness + sf.reach() + 50.0) return sf;
    }
    return null;
  }

  function serviceFramePipeCoord(sf:ServiceFrame, radius:Float):Float {
    // Pipes run behind the steel posts/rails (away from the room-facing `sf.face`).
    final steel = framing.serviceFrames.find(s -> s.spec.id == sf.id);
    final pipeZone = steel != null ? steel.pipeSpace() : sf.reach() * 0.5;
    final offset = Math.max(radius + 5.0, pipeZone / 2.0);
    return switch sf.face {
      case North: sf.y + offset;
      case South: sf.y + sf.depth - offset;
      case East: sf.x + offset;
      case West: sf.x + sf.width - offset;
    };
  }

  // ---------------------------------------------------------------------------
  // Manual override runs
  // ---------------------------------------------------------------------------

  function addManualRun(manual:ManualRunIntent):Result<Void, String> {
    if (manual.points.length < 2) return Err('Manual run #${manual.id} requires at least two points');
    final storey = plan.levels.find(l -> l.id == manual.level);
    if (storey == null) return Err('Unknown level #${manual.level} on manual run #${manual.id}');
    final pts:Array<Pt3> = [];
    for (i in 0...manual.points.length) {
      final w = manual.points[i];
      final epId = i == 0 ? manual.startEndpointId : (i == manual.points.length - 1 ? manual.endEndpointId : "");
      final ep = epId != "" ? endpointsById.get(epId) : null;
      if (ep != null) {
        pts.push(new Pt3(w.x, w.y, w.z, ep.point.id, true, ep.point.device, ep.point.circuit, ep.point.joint,
          ep.point.fixture, ep.point.label));
      } else {
        final pid = w.id != "" ? w.id : '${manual.id}_m${i + 1}';
        pts.push(new Pt3(w.x, w.y, w.z, pid, true));
      }
    }
    final built = finalizeRun(manual.id, manual.label == "" ? manual.id : manual.label, manual.system,
      manual.diameterMm, storey.id, "manual", pts, [], true);
    runs.push(built);
    if (manual.system == "waste" || manual.system == "condensate" || manual.system == "rain")
      requiredSlopeByRun.set(manual.id, 1.0);
    return Ok();
  }

  // ---------------------------------------------------------------------------
  // Orthogonal loft routing & automatic girder / post hop engine
  // ---------------------------------------------------------------------------

  function routeLoftSpan(start:Pt3, end:Pt3, laneShift:Float, radius:Float, clearanceMm:Float, storey:Storey,
      hops:Array<GirderHop>, path:Array<Pt3>):Pt3 {
    if (dist3(start, end) < 0.1) return start;
    final z = end.z;
    var cur = start;
    if (Math.abs(cur.z - z) > 0.5) {
      // Avoid reversing vertically onto an immediately preceding vertical segment (e.g. a pinned via at another Z).
      final prevVertical = path.length >= 2 && Math.abs(path[path.length - 2].x - cur.x) < 0.5
        && Math.abs(path[path.length - 2].y - cur.y) < 0.5
        && (path[path.length - 2].z - cur.z) * (z - cur.z) > 0;
      if (prevVertical && (Math.abs(end.x - cur.x) > 0.5 || Math.abs(end.y - cur.y) > 0.5)) {
        final step = Math.abs(end.x - cur.x) >= Math.abs(end.y - cur.y)
          ? new Pt3(cur.x + (end.x > cur.x ? 1.0 : -1.0) * Math.min(Math.abs(end.x - cur.x),
          Math.max(radius * 2 + 20, 60.0)),
          cur.y, cur.z)
          : new Pt3(cur.x,
          cur.y + (end.y > cur.y ? 1.0 : -1.0) * Math.min(Math.abs(end.y - cur.y), Math.max(radius * 2 + 20, 60.0)),
          cur.z);
        cur = appendPt(cur, step, path);
      }
      cur = appendPt(cur, new Pt3(cur.x, cur.y, z), path);
    }

    // Build candidate orthogonal paths (X-then-Y vs Y-then-X, optionally shifted into a parallel lane).
    final candidates:Array<Array<Pt3>> = [];
    if (Math.abs(cur.x - end.x) < 0.5 || Math.abs(cur.y - end.y) < 0.5) {
      candidates.push([cur, end]);
    } else {
      if (Math.abs(laneShift) > 1.0) {
        candidates.push([cur, new Pt3(cur.x, cur.y + laneShift, z), new Pt3(end.x, cur.y + laneShift, z), end]);
        candidates.push([cur, new Pt3(cur.x + laneShift, cur.y, z), new Pt3(cur.x + laneShift, end.y, z), end]);
      }
      candidates.push([cur, new Pt3(end.x, cur.y, z), end]);
      candidates.push([cur, new Pt3(cur.x, end.y, z), end]);
    }

    var bestPts:Null<Array<Pt3>> = null;
    var bestHops:Array<GirderHop> = [];
    var bestScore = Math.POSITIVE_INFINITY;

    function evaluateCandidates(list:Array<Array<Pt3>>):Void {
      for (cand in list) {
        final trialPts:Array<Pt3> = [cand[0]];
        final trialHops:Array<GirderHop> = [];
        for (i in 1...cand.length) {
          final seg = resolveLoftLeg(cand[i - 1], cand[i], radius, clearanceMm, storey, trialHops);
          for (j in 1...seg.length) trialPts.push(seg[j]);
        }
        final clashCount = countPolylineClashes(trialPts, radius) + countSelfOrRunOverlaps(path, trialPts, radius);
        final len = polylineLengthMm(trialPts);
        final score = clashCount * 1000000.0 + trialHops.length * 5000.0 + trialPts.length * 100.0 + len;
        if (score < bestScore) {
          bestScore = score;
          bestPts = trialPts;
          bestHops = trialHops;
        }
      }
    }

    evaluateCandidates(candidates);

    // If direct L-routes clash with sloped roof trusses or prior segments, also try ridge-corridor & sidestep lanes.
    if (bestScore >= 1000000.0) {
      var minX = Math.POSITIVE_INFINITY, maxX = Math.NEGATIVE_INFINITY;
      var minY = Math.POSITIVE_INFINITY, maxY = Math.NEGATIVE_INFINITY;
      for (s in storey.spaces) {
        minX = Math.min(minX, s.x);
        maxX = Math.max(maxX, s.east());
        minY = Math.min(minY, s.y);
        maxY = Math.max(maxY, s.north());
      }
      final fallbacks:Array<Array<Pt3>> = [];
      if (minY.isFinite() && maxY.isFinite()) {
        final midY = Math.round((minY + maxY) / 2.0) * 1.0;
        for (dy in [0.0, -400.0, 400.0, -900.0, 900.0]) {
          final cy = midY + dy;
          fallbacks.push([cur, new Pt3(cur.x, cy, z), new Pt3(end.x, cy, z), end]);
        }
      }
      if (minX.isFinite() && maxX.isFinite()) {
        final midX = Math.round((minX + maxX) / 2.0) * 1.0;
        for (dx in [0.0, -400.0, 400.0]) {
          final cx = midX + dx;
          fallbacks.push([cur, new Pt3(cx, cur.y, z), new Pt3(cx, end.y, z), end]);
        }
      }
      final step = Math.max(60.0, radius * 2.0 + 30.0);
      for (off in [step, -step, step * 2.0, -step * 2.0]) {
        if (Math.abs(cur.y - end.y) < 0.5)
          fallbacks.push([cur, new Pt3(cur.x, cur.y + off, z), new Pt3(end.x, end.y + off, z), end]);
        else if (Math.abs(cur.x - end.x) < 0.5)
          fallbacks.push([cur, new Pt3(cur.x + off, cur.y, z), new Pt3(end.x + off, end.y, z), end]);
      }
      evaluateCandidates(fallbacks);
    }

    // Final 3D escape: hop briefly to a clear Z layer below (or above if needed) crossing runs.
    if (bestScore >= 1000000.0) {
      final zFallbacks:Array<Array<Pt3>> = [];
      for (dz in [-32.0, -64.0, 32.0, 64.0]) {
        final hz = z + dz;
        if (hz < storey.elevation + storey.clearHeight + radius + 5.0) continue;
        zFallbacks.push([cur, new Pt3(cur.x, cur.y, hz), new Pt3(end.x, cur.y, hz), new Pt3(end.x, end.y, hz), end]);
        zFallbacks.push([cur, new Pt3(cur.x, cur.y, hz), new Pt3(cur.x, end.y, hz), new Pt3(end.x, end.y, hz), end]);
      }
      evaluateCandidates(zFallbacks);
    }

    final chosenPts = bestPts;
    if (chosenPts != null) {
      for (i in 1...chosenPts.length) cur = appendPt(cur, chosenPts[i], path);
      for (h in bestHops) hops.push(h);
    }
    return cur;
  }

  function appendOrthogonalWithHops(start:Pt3, target:Pt3, radius:Float, clearanceMm:Float, storey:Storey,
      hops:Array<GirderHop>, path:Array<Pt3>):Pt3 {
    var cur = start;
    if (dist3(cur, target) < 0.1) {
      if (target.pinned) path[path.length - 1] = target;
      return target;
    }
    // Route horizontally at current Z (or target Z if starting below wall head) with girder hops, then step vertically.
    final wallHead = storey.elevation + storey.clearHeight;
    final horizZ = Math.max(cur.z, target.z) >= wallHead - 200.0 ? Math.max(cur.z, target.z) : cur.z;
    if (Math.abs(cur.z - horizZ) > 0.5) cur = appendPt(cur, new Pt3(cur.x, cur.y, horizZ), path);
    if (Math.abs(cur.x - target.x) > 0.5 || Math.abs(cur.y - target.y) > 0.5)
      cur = routeLoftSpan(cur, new Pt3(target.x, target.y, horizZ), 0.0, radius, clearanceMm, storey, hops, path);
    if (Math.abs(cur.z - target.z) > 0.5) cur = appendPt(cur, target, path);
    else if (target.pinned) {
      path[path.length - 1] = target;
      cur = target;
    }
    return cur;
  }

  /** Resolve every girder, beam, carrier, post or hatch crossing an axis-aligned loft segment. */
  function resolveLoftLeg(a:Pt3, b:Pt3, radius:Float, clearanceMm:Float, storey:Storey,
      hops:Array<GirderHop>):Array<Pt3> {
    final dx = b.x - a.x, dy = b.y - a.y;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 0.5) return [a, b];
    final alongX = Math.abs(dx) >= Math.abs(dy);
    final uStart = alongX ? a.x : a.y;
    final uEnd = alongX ? b.x : b.y;
    final vConst = alongX ? a.y : a.x;
    final dir = uEnd >= uStart ? 1.0 : -1.0;
    final z = a.z;

    function makePt(u:Float, v:Float, pz:Float):Pt3 return alongX ? new Pt3(u, v, pz) : new Pt3(v, u, pz);

    // Collect every overhead obstacle crossed by this horizontal leg.
    final rawHits:Array<SpanHit> = [];
    for (obs in loftObstacles) {
      if (obs.role == "roof") continue;
      final isGirder = obs.role == "girder" || obs.role == "beam";
      final reqClear = isGirder ? clearanceMm : Math.min(clearanceMm, 20.0);
      final margin = radius + reqClear;
      final obsMinU = alongX ? obs.minX : obs.minY;
      final obsMaxU = alongX ? obs.maxX : obs.maxY;
      final obsMinV = alongX ? obs.minY : obs.minX;
      final obsMaxV = alongX ? obs.maxY : obs.maxX;
      if (vConst < obsMinV - margin || vConst > obsMaxV + margin) continue;
      if (z < obs.minZ - margin || z > obs.maxZ + margin) continue;
      final loU = Math.min(uStart, uEnd), hiU = Math.max(uStart, uEnd);
      if (obsMaxU + margin <= loU || obsMinU - margin >= hiU) continue;
      final d = segmentBoxDistance(a.x, a.y, z, b.x, b.y, z, obs.box);
      if (d >= radius + reqClear - 0.5) continue;
      // Convert to directed travel coordinates t >= 0 from uStart toward uEnd.
      final t0 = Math.max(1.0, ((dir > 0 ? obsMinU - margin : uStart - (obsMaxU + margin)) - (dir > 0 ? uStart : 0.0)));
      final t1 = Math.min(len - 1.0,
        ((dir > 0 ? obsMaxU + margin : uStart - (obsMinU - margin)) - (dir > 0 ? uStart : 0.0)));
      if (t1 <= t0) continue;
      rawHits.push(new SpanHit(t0, t1, [obs]));
    }
    if (rawHits.length == 0) return [a, b];

    // Sort and merge overlapping or tightly spaced obstacle spans along the leg.
    rawHits.sort((p, q) -> std.Comparison.compare(p.start, q.start));
    final merged:Array<SpanHit> = [];
    for (hit in rawHits) {
      if (merged.length == 0 || hit.start > merged[merged.length - 1].end + 2 * (radius + 15.0)) {
        merged.push(hit);
      } else {
        final prev = merged[merged.length - 1];
        merged[merged.length - 1] = new SpanHit(prev.start, Math.max(prev.end, hit.end),
          prev.obstacles.concat(hit.obstacles));
      }
    }

    final result:Array<Pt3> = [a];
    for (span in merged) {
      var minZ = Math.POSITIVE_INFINITY, maxZ = Math.NEGATIVE_INFINITY;
      var minV = Math.POSITIVE_INFINITY, maxV = Math.NEGATIVE_INFINITY;
      var hasGirder = false;
      var primary = span.obstacles[0];
      for (obs in span.obstacles) {
        minZ = Math.min(minZ, obs.minZ);
        maxZ = Math.max(maxZ, obs.maxZ);
        final oMinV = alongX ? obs.minY : obs.minX;
        final oMaxV = alongX ? obs.maxY : obs.maxX;
        minV = Math.min(minV, oMinV);
        maxV = Math.max(maxV, oMaxV);
        if (obs.role == "girder" || obs.role == "beam") {
          if (!hasGirder) primary = obs;
          hasGirder = true;
        }
      }
      final reqClear = hasGirder ? clearanceMm : Math.min(clearanceMm, 20.0);
      final midU = uStart + dir * ((span.start + span.end) / 2.0);
      final midPt = makePt(midU, vConst, z);
      final ceilingZ = ceilingAt(storey, midPt.x, midPt.y);

      // Build candidate vertical hop elevations (prefer over girder, then under girder if clear of ceiling).
      final overBase = Math.ceil(maxZ + radius + reqClear);
      final underBase = Math.floor(minZ - radius - reqClear);
      final zCandidates:Array<Float> = [];
      for (pad in [0.0, 20.0, 40.0]) zCandidates.push(overBase + pad);
      if (underBase > ceilingZ + radius + 5.0) {
        for (pad in [0.0, 20.0, 40.0]) {
          final uz = underBase - pad;
          if (uz > ceilingZ + radius + 5.0) zCandidates.push(uz);
        }
      }
      // Also allow tight clearance over/under if full requested clearance hits roof/ceiling.
      final tightOver = Math.ceil(maxZ + radius + 10.0);
      if (!zCandidates.contains(tightOver)) zCandidates.push(tightOver);
      final tightUnder = Math.floor(minZ - radius - 10.0);
      if (tightUnder > ceilingZ + radius + 5.0 && !zCandidates.contains(tightUnder)) zCandidates.push(tightUnder);

      var placed = false;
      for (expand in [0.0, 40.0, 80.0]) {
        if (placed) break;
        final t0 = Math.max(1.0, span.start - expand);
        final t1 = Math.min(len - 1.0, span.end + expand);
        final u0 = uStart + dir * t0;
        final u1 = uStart + dir * t1;
        for (hopZ in zCandidates) {
          final p0 = makePt(u0, vConst, z);
          final p1 = makePt(u0, vConst, hopZ);
          final p2 = makePt(u1, vConst, hopZ);
          final p3 = makePt(u1, vConst, z);
          if (segmentHasNoClash(p0, p1, radius) && segmentHasNoClash(p1, p2, radius)
            && segmentHasNoClash(p2, p3, radius)) {
            result.push(p0);
            result.push(p1);
            result.push(p2);
            result.push(p3);
            final measuredClear = Math.min(segmentBoxDistance(p1.x, p1.y, p1.z, p2.x, p2.y, p2.z, primary.box),
              Math.min(segmentBoxDistance(p0.x, p0.y, p0.z, p1.x, p1.y, p1.z, primary.box),
              segmentBoxDistance(p2.x, p2.y, p2.z, p3.x, p3.y, p3.z, primary.box))) - radius;
            hops.push(new GirderHop(primary.id, hopZ > z ? "over" : "under", Math.round(measuredClear * 10) / 10,
              hopZ, p0.x, p0.y, p3.x, p3.y));
            placed = true;
            break;
          }
        }
      }

      // Fallback: horizontal lateral bypass around full-height vertical posts or ceiling hatches.
      if (!placed) {
        final u0 = uStart + dir * span.start;
        final u1 = uStart + dir * span.end;
        final vPlus = Math.ceil(maxV + radius + reqClear);
        final vMinus = Math.floor(minV - radius - reqClear);
        final vCandidates = Math.abs(vPlus - vConst) <= Math.abs(vMinus - vConst)
          ? [vPlus, vMinus, vPlus + 40.0, vMinus - 40.0] : [vMinus, vPlus, vMinus - 40.0, vPlus + 40.0];
        for (bv in vCandidates) {
          final p0 = makePt(u0, vConst, z);
          final p1 = makePt(u0, bv, z);
          final p2 = makePt(u1, bv, z);
          final p3 = makePt(u1, vConst, z);
          if (segmentHasNoClash(p0, p1, radius) && segmentHasNoClash(p1, p2, radius)
            && segmentHasNoClash(p2, p3, radius)) {
            result.push(p0);
            result.push(p1);
            result.push(p2);
            result.push(p3);
            final measuredClear = segmentBoxDistance(p1.x, p1.y, p1.z, p2.x, p2.y, p2.z, primary.box) - radius;
            hops.push(new GirderHop(primary.id, "around", Math.round(measuredClear * 10) / 10, z, p0.x, p0.y, p3.x,
              p3.y));
            placed = true;
            break;
          }
        }
      }
    }
    result.push(b);
    return result;
  }

  // ---------------------------------------------------------------------------
  // Wall drops, skirting perimeter chains & stud/opening avoidance
  // ---------------------------------------------------------------------------

  function targetLoftEntry(target:ResolvedEndpoint, trunkZ:Float, radius:Float):{x:Float, y:Float} {
    final wall = target.wall;
    if (wall == null) return {x: target.point.x, y: target.point.y};
    final room = wallAt(wall, target.wallAlong, target.wallSide, ROOM_EXIT_OFFSET);
    return {x: room.x, y: room.y};
  }

  function appendDropToEndpoint(cur:Pt3, target:ResolvedEndpoint, corridor:RoutingCorridor, radius:Float,
      path:Array<Pt3>):Void {
    final wall = target.wall;
    final endPt = endpointPt(target);
    if (wall == null) {
      if (Math.abs(cur.x - endPt.x) > 0.5 || Math.abs(cur.y - endPt.y) > 0.5)
        cur = appendPt(cur, new Pt3(endPt.x, endPt.y, cur.z), path);
      appendPt(cur, endPt, path);
      return;
    }
    final storey = target.storey;
    final plenumZ = safePlenumZ(storey, wall, target.point.x, target.point.y, radius);
    final dropRoom = wallAt(wall, target.wallAlong, target.wallSide, ROOM_EXIT_OFFSET);
    if (Math.abs(cur.x - dropRoom.x) > 0.5 || Math.abs(cur.y - dropRoom.y) > 0.5)
      cur = appendPt(cur, new Pt3(dropRoom.x, dropRoom.y, cur.z), path);

    switch corridor {
      case HollowSkirting(heightMm, insetMm):
        final skZ = resolveSkirtingZ(storey, heightMm, radius);
        final dropSpec = chooseSafeWallDrop(storey, wall, target.wallSide, target.wallAlong, skZ, insetMm, cur.z,
          radius);
        cur = appendPt(cur, new Pt3(dropSpec.roomX, dropSpec.roomY, cur.z), path);
        cur = appendPt(cur, new Pt3(dropSpec.roomX, dropSpec.roomY, dropSpec.plenumZ), path);
        cur = appendPt(cur, new Pt3(dropSpec.shaftX, dropSpec.shaftY, dropSpec.plenumZ), path);
        cur = appendPt(cur, new Pt3(dropSpec.shaftX, dropSpec.shaftY, skZ), path);
        cur = appendPt(cur, new Pt3(dropSpec.skirtX, dropSpec.skirtY, skZ), path);
        final foot = wallAt(wall, target.wallAlong, target.wallSide, insetMm);
        cur = appendPt(cur, new Pt3(foot.x, foot.y, skZ), path);
        cur = appendPt(cur, new Pt3(endPt.x, endPt.y, skZ), path);
        appendPt(cur, endPt, path);
      default:
        // Drop outside wall top track -> step into wall stud bay -> drop vertically to device.
        final safeAlong = chooseSafeVerticalAlong(storey, wall, target.wallAlong, Math.min(endPt.z, plenumZ), plenumZ,
          radius);
        final safeRoom = wallAt(wall, safeAlong, target.wallSide, ROOM_EXIT_OFFSET);
        if (Math.abs(safeAlong - target.wallAlong) > 0.5) {
          cur = appendPt(cur, new Pt3(safeRoom.x, safeRoom.y, cur.z), path);
          cur = appendPt(cur, new Pt3(safeRoom.x, safeRoom.y, plenumZ), path);
          final safeShaft = wallAt(wall, safeAlong, target.wallSide, target.wallOffset);
          cur = appendPt(cur, new Pt3(safeShaft.x, safeShaft.y, plenumZ), path);
          cur = appendPt(cur, new Pt3(safeShaft.x, safeShaft.y, endPt.z), path);
          appendPt(cur, endPt, path);
        } else {
          cur = appendPt(cur, new Pt3(dropRoom.x, dropRoom.y, plenumZ), path);
          cur = appendPt(cur, new Pt3(endPt.x, endPt.y, plenumZ), path);
          appendPt(cur, endPt, path);
        }
    }
  }

  function partitionSkirtingChains(storey:Storey, space:Space, group:Array<ResolvedEndpoint>, skirtingZ:Float,
      insetMm:Float, radius:Float):Array<Array<SkirtingEntry>> {
    final entries:Array<SkirtingEntry> = [];
    for (ep in group) entries.push(makeSpaceSkirtingEntry(storey, space, ep, insetMm));
    entries.sort((a, b) -> std.Comparison.compare(a.perimeterPos, b.perimeterPos));
    if (entries.length <= 1) return [entries];

    final perim = 2.0 * (space.width + space.depth);
    final blockedGaps:Array<Int> = [];
    for (i in 0...entries.length) {
      final a = entries[i], b = entries[(i + 1) % entries.length];
      final s0 = a.perimeterPos;
      final s1 = i + 1 < entries.length ? b.perimeterPos : b.perimeterPos + perim;
      if (perimeterBlockedByDoor(storey, space, s0, s1, skirtingZ, radius)) blockedGaps.push(i);
    }
    if (blockedGaps.length == 0) return [entries];

    // Rotate starting right after the first blocked doorway so uninterrupted chains stay intact.
    final chains:Array<Array<SkirtingEntry>> = [];
    var current:Array<SkirtingEntry> = [];
    final startIdx = (blockedGaps[0] + 1) % entries.length;
    for (step in 0...entries.length) {
      final idx = (startIdx + step) % entries.length;
      current.push(entries[idx]);
      if (blockedGaps.contains(idx)) {
        chains.push(current);
        current = [];
      }
    }
    if (current.length > 0) chains.push(current);
    return chains;
  }

  function makeSpaceSkirtingEntry(storey:Storey, space:Space, ep:ResolvedEndpoint, insetMm:Float):SkirtingEntry {
    final wall = ep.wall ?? nearestWallForSpace(storey, space, ep.point.x, ep.point.y);
    final side = ep.wall != null ? ep.wallSide : wallSideTowardSpace(storey, wall, space.id);
    final along = ep.wall != null ? ep.wallAlong : projectAlongWall(wall, ep.point.x, ep.point.y);
    final foot = wallAt(wall, along, side, insetMm);
    final pos = perimeterCoord(space, foot.x, foot.y);
    return new SkirtingEntry(ep, pos, wall, along, foot.x, foot.y, ep.point.x, ep.point.y);
  }

  function makeDirectSkirtingEntry(storey:Storey, ep:ResolvedEndpoint, insetMm:Float):SkirtingEntry {
    final wall = ep.wall ?? storey.walls[0];
    final side = ep.wall != null ? ep.wallSide : wallDefaultSide(wall);
    final along = ep.wall != null ? ep.wallAlong : projectAlongWall(wall, ep.point.x, ep.point.y);
    final foot = ep.wall != null ? wallAt(wall, along, side, insetMm) : {x: ep.point.x, y: ep.point.y};
    return new SkirtingEntry(ep, along, wall, along, foot.x, foot.y, ep.point.x, ep.point.y);
  }

  function appendSkirtingWalk(cur:Pt3, space:Space, targetX:Float, targetY:Float, z:Float, insetMm:Float,
      path:Array<Pt3>):Pt3 {
    final s0 = perimeterCoord(space, cur.x, cur.y);
    final s1 = perimeterCoord(space, targetX, targetY);
    final w = space.width * 1.0, d = space.depth * 1.0, perim = 2.0 * (w + d);
    final forward = (s1 - s0 + perim) % perim;
    final backward = (s0 - s1 + perim) % perim;
    final goForward = forward <= backward;
    final inset = innerRoomInset(space, insetMm);
    final corners = [
      {s: 0.0, x: space.x + inset.west, y: space.y + inset.south},
      {s: w, x: space.east() - inset.east, y: space.y + inset.south},
      {s: w + d, x: space.east() - inset.east, y: space.north() - inset.north},
      {s: 2 * w + d, x: space.x + inset.west, y: space.north() - inset.north}
    ];
    var at = cur;
    if (goForward && forward > 1.0) {
      for (step in 0...4) {
        final c = corners[step];
        final dist = (c.s - s0 + perim) % perim;
        if (dist > 1.0 && dist < forward - 1.0) at = appendPt(at, new Pt3(c.x, c.y, z), path);
      }
    } else if (!goForward && backward > 1.0) {
      for (rev in 0...4) {
        final c = corners[3 - rev];
        final dist = (s0 - c.s + perim) % perim;
        if (dist > 1.0 && dist < backward - 1.0) at = appendPt(at, new Pt3(c.x, c.y, z), path);
      }
    }
    return appendOrthogonalXY(at, targetX, targetY, z, path);
  }

  function innerRoomInset(space:Space, insetMm:Float):{west:Float, east:Float, south:Float, north:Float} {
    var west = 60.0 + insetMm, east = 60.0 + insetMm, south = 60.0 + insetMm, north = 60.0 + insetMm;
    for (storey in plan.levels) for (w in storey.walls) {
      if (w.owner != space.id && w.neighbor != space.id) continue;
      final side = wallSideTowardSpace(storey, w, space.id);
      final faceDepth = side > 0 ? w.faceDepth(true) : w.faceDepth(false);
      if (w.vertical) {
        if (Math.abs(w.x - space.x) < 5) west = faceDepth + insetMm;
        else if (Math.abs(w.x - space.east()) < 5) east = faceDepth + insetMm;
      } else {
        if (Math.abs(w.y - space.y) < 5) south = faceDepth + insetMm;
        else if (Math.abs(w.y - space.north()) < 5) north = faceDepth + insetMm;
      }
    }
    return {west: west, east: east, south: south, north: north};
  }

  function appendSkirtingRiser(foot:Pt3, entry:SkirtingEntry, skirtingZ:Float, path:Array<Pt3>):Void {
    final endPt = endpointPt(entry.endpoint);
    final dx = entry.cavityX - foot.x, dy = entry.cavityY - foot.y;
    final stepDist = Math.sqrt(dx * dx + dy * dy);
    var cur = foot;
    if (stepDist > 0.5 && stepDist < entry.endpoint.spec.diameterMm + 2.0) {
      // Flush wall-face device: rise straight from the skirting foot before stepping back onto the wall face.
      cur = appendPt(cur, new Pt3(foot.x, foot.y, endPt.z), path);
      appendPt(cur, endPt, path);
      return;
    }
    if (stepDist > 0.5) cur = appendPt(cur, new Pt3(entry.cavityX, entry.cavityY, skirtingZ), path);
    appendPt(cur, endPt, path);
  }

  function perimeterBlockedByDoor(storey:Storey, space:Space, s0:Float, s1:Float, skirtingZ:Float,
      radius:Float):Bool {
    final perim = 2.0 * (space.width + space.depth);
    for (w in storey.walls) {
      if (w.owner != space.id && w.neighbor != space.id) continue;
      for (o in w.openings) {
        final cutZ = storey.elevation + o.cutBase();
        if (cutZ > skirtingZ + radius + 5.0) continue; // Window above skirting does not interrupt skirting.
        final mid = wallAt(w, o.along + o.width / 2.0, wallSideTowardSpace(storey, w, space.id), 5.0);
        final pos = perimeterCoord(space, mid.x, mid.y);
        for (wrap in [pos, pos + perim]) if (wrap > s0 + 5.0 && wrap < s1 - 5.0) return true;
      }
    }
    return false;
  }

  function chooseSafeWallDrop(storey:Storey, wall:Wall, side:Int, preferredAlong:Float, skirtingZ:Float,
      insetMm:Float, trunkZ:Float, radius:Float, ?avoidAlongs:Array<Float>):{
        along:Float,
        plenumZ:Float,
        roomX:Float,
        roomY:Float,
        shaftX:Float,
        shaftY:Float,
        skirtX:Float,
        skirtY:Float
      } {
    final plenumZ = safePlenumZ(storey, wall, wall.x, wall.y, radius);
    final safeAlong = chooseSafeVerticalAlong(storey, wall, preferredAlong, skirtingZ, plenumZ, radius, avoidAlongs);
    final room = wallAt(wall, safeAlong, side, ROOM_EXIT_OFFSET);
    final skirt = wallAt(wall, safeAlong, side, insetMm);
    // Prefer dropping inside the wall cavity between studs when the cavity is wide enough and clash-free.
    final faceDepth = side > 0 ? wall.faceDepth(true) : wall.faceDepth(false);
    final cavityDepth = wall.assembly.coreThickness > 2 * radius + 20.0
      ? Math.round(-(faceDepth - wall.assembly.coreThickness / 4)) * 1.0 : insetMm;
    final cavity = wallAt(wall, safeAlong, side, cavityDepth);
    final cavityClean = segmentHasNoClash(new Pt3(room.x, room.y, plenumZ), new Pt3(cavity.x, cavity.y, plenumZ),
      radius)
      && segmentHasNoClash(new Pt3(cavity.x, cavity.y, plenumZ), new Pt3(cavity.x, cavity.y, skirtingZ), radius)
      && segmentHasNoClash(new Pt3(cavity.x, cavity.y, skirtingZ), new Pt3(skirt.x, skirt.y, skirtingZ), radius);
    final shaft = cavityClean ? cavity : skirt;
    return {
      along: safeAlong,
      plenumZ: plenumZ,
      roomX: room.x,
      roomY: room.y,
      shaftX: shaft.x,
      shaftY: shaft.y,
      skirtX: skirt.x,
      skirtY: skirt.y
    };
  }

  function chooseSafeVerticalAlong(storey:Storey, wall:Wall, preferredAlong:Float, lowZ:Float, highZ:Float,
      radius:Float, ?avoidAlongs:Array<Float>):Float {
    final blocked:Array<{lo:Float, hi:Float}> = [];
    final edgePad = Math.max(80.0, radius + 30.0);
    blocked.push({lo: 0.0, hi: wall.startTrim + edgePad});
    blocked.push({lo: wall.length - wall.endTrim - edgePad, hi: wall.length * 1.0});

    // Keep skirting feeder drops separated from socket risers and previously placed wall drops.
    final keepClear = radius * 2.0 + 30.0;
    if (avoidAlongs != null) for (a in avoidAlongs) blocked.push({lo: a - keepClear, hi: a + keepClear});
    final existingDrops = usedWallDrops.get(wall.id);
    if (existingDrops != null) {
      final dropClear = radius * 2.0 + 24.0;
      for (a in existingDrops) blocked.push({lo: a - dropClear, hi: a + dropClear});
    }

    // Block all door and window openings with generous jamb margin.
    final openMargin = radius + 60.0;
    for (o in wall.openings) blocked.push({lo: o.along - openMargin, hi: o.along + o.width + openMargin});

    // Block every vertical stud, jamb and diagonal brace in this wall's resolved steel schedule.
    final wallFrame = framing.walls.find(rw -> rw.wall.id == wall.id && rw.storey.id == storey.id);
    if (wallFrame != null) {
      final relLow = lowZ - storey.elevation, relHigh = highZ - storey.elevation;
      final studMargin = radius + 15.0;
      for (entry in wallFrame.schedule) {
        final c = entry.member.component;
        // Skip top and bottom horizontal tracks (which we clear via plenumZ and skirtingZ).
        if (c.height <= 80.0 && c.width > 120.0 && entry.member.braceRise == 0) continue;
        if (c.base + c.height < relLow - radius || c.base > relHigh + radius) continue;
        blocked.push({lo: c.along - studMargin, hi: c.along + c.width + studMargin});
      }
    }

    // Block any service boxes mounted on this wall.
    for (sb in plan.building.serviceBoxes) {
      if (sb.level != storey.id) continue;
      final sLo = wall.vertical ? (sb.y - wall.y - radius - 20.0) : (sb.x - wall.x - radius - 20.0);
      final sHi = wall.vertical ? (sb.y + sb.depth - wall.y + radius + 20.0) : (sb.x + sb.width - wall.x + radius
        + 20.0);
      final distAcross = wall.vertical ? Math.abs(sb.x + sb.width / 2.0 - wall.x) : Math.abs(sb.y + sb.depth / 2.0
        - wall.y);
      if (distAcross < wall.assembly.thickness + 50.0) blocked.push({lo: sLo, hi: sHi});
    }

    // Merge blocked intervals and find the free point closest to `preferredAlong`.
    blocked.sort((a, b) -> std.Comparison.compare(a.lo, b.lo));
    final merged:Array<{lo:Float, hi:Float}> = [];
    for (b in blocked) {
      if (merged.length == 0 || b.lo > merged[merged.length - 1].hi) merged.push(b);
      else merged[merged.length - 1] = {
        lo: merged[merged.length - 1].lo,
        hi: Math.max(merged[merged.length - 1].hi,
          b.hi)
      };
    }

    var bestAlong = Math.max(edgePad, Math.min(wall.length - edgePad, preferredAlong));
    var bestDist = Math.POSITIVE_INFINITY;
    var cursor = 0.0;
    for (b in merged) {
      if (b.lo > cursor + 2.0) {
        final cand = Math.max(cursor + 1.0, Math.min(b.lo - 1.0, preferredAlong));
        final d = Math.abs(cand - preferredAlong);
        if (d < bestDist) {
          bestDist = d;
          bestAlong = Math.round(cand);
        }
      }
      cursor = Math.max(cursor, b.hi);
    }
    return bestAlong;
  }

  // ---------------------------------------------------------------------------
  // Built-in verification (clashes, gravity slopes, girder clearances)
  // ---------------------------------------------------------------------------

  function auditClashes():Array<ServiceClash> {
    final result:Array<ServiceClash> = [];
    final allSegments:Array<ServiceSegment> = [];
    for (r in runs) for (s in r.toServiceSegments()) allSegments.push(s);

    for (i in 0...allSegments.length) {
      final s = allSegments[i], radius = s.diameter / 2.0;
      for (obs in obstacles) {
        if (!nearSegment(s.a.x, s.a.y, s.a.z, s.b.x, s.b.y, s.b.z, radius, obs)) continue;
        if (obs.role == "service-box" && ownsServiceBox(obs.id, s)) continue;
        final gap = segmentBoxDistance(s.a.x, s.a.y, s.a.z, s.b.x, s.b.y, s.b.z, obs.box) - radius;
        final overlap = Math.round(-gap * 1000) / 1000;
        if (overlap > 0.001) result.push(new ServiceClash(s.id, s.index, obs.id, overlap));
      }
      for (j in i + 1...allSegments.length) {
        final o = allSegments[j];
        if (segmentsJoined(s, o)) continue;
        final gap = segmentToSegmentDistance(s, o) - radius - o.diameter / 2.0;
        final overlap = Math.round(-gap * 1000) / 1000;
        if (overlap > 0.001) result.push(new ServiceClash(s.id, s.index, o.id, overlap));
      }
    }
    return result;
  }

  function auditSlopes():Array<SlopeViolation> {
    final violations:Array<SlopeViolation> = [];
    for (r in runs) {
      final isGravity = r.system == "waste" || r.system == "condensate" || r.system == "rain";
      final minSlope = requiredSlopeByRun.get(r.id) ?? (isGravity ? 1.0 : 0.0);
      if (!isGravity && minSlope <= 0) continue;
      for (i in 1...r.points.length) {
        final a = r.points[i - 1], b = r.points[i];
        final dz = a.z - b.z;
        final horiz = Math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
        if (dz <= 0) {
          violations.push(new SlopeViolation(r.id, i, horiz > 1e-3 ? (dz / horiz) * 100.0 : -100.0, minSlope,
            'Segment $i on #${r.id} does not descend (${a.z}mm -> ${b.z}mm)'));
        } else if (horiz > 1e-3) {
          final slope = (dz / horiz) * 100.0;
          if (slope < minSlope - 1e-4)
            violations.push(new SlopeViolation(r.id, i, Math.round(slope * 100) / 100, minSlope,
              'Segment $i on #${r.id} slope ${Math.round(slope * 100) / 100}% is below minimum ${minSlope}%'));
        }
      }
    }
    return violations;
  }

  function auditGirderClearances():Array<GirderClearance> {
    final result:Array<GirderClearance> = [];
    if (girderObstacles.length == 0) return result;
    for (r in runs) {
      final req = requiredClearanceByRun.get(r.id) ?? DEFAULT_GIRDER_CLEARANCE;
      final radius = r.diameterMm / 2.0;
      for (g in girderObstacles) {
        var minGap = Math.POSITIVE_INFINITY;
        var nearGirder = false;
        for (i in 1...r.points.length) {
          final a = r.points[i - 1], b = r.points[i];
          if (Math.max(a.x, b.x) < g.minX - 250.0 || Math.min(a.x, b.x) > g.maxX + 250.0) continue;
          if (Math.max(a.y, b.y) < g.minY - 250.0 || Math.min(a.y, b.y) > g.maxY + 250.0) continue;
          if (Math.max(a.z, b.z) < g.minZ - 400.0 || Math.min(a.z, b.z) > g.maxZ + 400.0) continue;
          nearGirder = true;
          final gap = segmentBoxDistance(a.x, a.y, a.z, b.x, b.y, b.z, g.box) - radius;
          minGap = Math.min(minGap, gap);
        }
        if (nearGirder) {
          final rounded = Math.round(minGap * 10) / 10;
          result.push(new GirderClearance(r.id, g.id, rounded, req, minGap >= req - 0.5));
        }
      }
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // Geometry & helper utilities
  // ---------------------------------------------------------------------------

  function finalizeRun(id:String, label:String, system:String, diameterMm:Float, level:String, corridor:String,
      raw:Array<Pt3>, hops:Array<GirderHop>, manual:Bool):RoutedRun {
    final clean = manual ? raw : simplifyPolyline(raw);
    final points:Array<RoutedPoint> = [];
    for (i in 0...clean.length) {
      final p = clean[i];
      final pid = p.id != "" ? p.id : '${id}_p${nextNodeIndex++}';
      final plabel = p.label != "" ? p.label : (p.device != "" ? p.device : "Junction");
      points.push(new RoutedPoint(pid, plabel, level, roundCoord(p.x), roundCoord(p.y), roundCoord(p.z), p.device,
        p.circuit, p.joint, p.fixture));
    }
    var lengthMm = 0.0;
    for (i in 1...points.length) {
      final a = points[i - 1], b = points[i];
      final dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z;
      lengthMm += Math.sqrt(dx * dx + dy * dy + dz * dz);
    }
    var bends = 0;
    for (i in 1...points.length - 1) {
      final a = points[i - 1], b = points[i], c = points[i + 1];
      final u1x = b.x - a.x, u1y = b.y - a.y, u1z = b.z - a.z;
      final u2x = c.x - b.x, u2y = c.y - b.y, u2z = c.z - b.z;
      final l1 = Math.sqrt(u1x * u1x + u1y * u1y + u1z * u1z);
      final l2 = Math.sqrt(u2x * u2x + u2y * u2y + u2z * u2z);
      if (l1 > 1e-4 && l2 > 1e-4) {
        final cosAngle = (u1x * u2x + u1y * u2y + u1z * u2z) / (l1 * l2);
        if (cosAngle < 0.999) bends++;
      }
    }
    return new RoutedRun(id, label, system, diameterMm, level, corridor, points, Math.round(lengthMm) / 1000.0, bends,
      hops, manual);
  }

  static function simplifyPolyline(raw:Array<Pt3>):Array<Pt3> {
    final dedup:Array<Pt3> = [];
    for (p in raw) {
      if (dedup.length == 0 || dist3(dedup[dedup.length - 1], p) > 0.05) dedup.push(p);
      else if (p.pinned || p.id != "") dedup[dedup.length - 1] = p;
    }
    if (dedup.length <= 2) return dedup;
    final out:Array<Pt3> = [dedup[0]];
    for (i in 1...dedup.length - 1) {
      final prev = out[out.length - 1], cur = dedup[i], next = dedup[i + 1];
      if (cur.pinned || cur.id != "" || cur.device != "") {
        out.push(cur);
        continue;
      }
      final u1x = cur.x - prev.x, u1y = cur.y - prev.y, u1z = cur.z - prev.z;
      final u2x = next.x - cur.x, u2y = next.y - cur.y, u2z = next.z - cur.z;
      final l1 = Math.sqrt(u1x * u1x + u1y * u1y + u1z * u1z);
      final l2 = Math.sqrt(u2x * u2x + u2y * u2y + u2z * u2z);
      if (l1 > 1e-4 && l2 > 1e-4 && (u1x * u2x + u1y * u2y + u1z * u2z) / (l1 * l2) > 0.9999) continue;
      out.push(cur);
    }
    out.push(dedup[dedup.length - 1]);
    return out;
  }

  function loftPolicy(corridor:RoutingCorridor, overrideLoft:Null<RoutingCorridor>):{drop:Float, clearance:Float} {
    if (overrideLoft != null) if (overrideLoft is LoftTrunk(d, c)) return {drop: d, clearance: c};
    return switch corridor {
      case LoftTrunk(d, c): {drop: d, clearance: c};
      default: {drop: DEFAULT_LOFT_DROP, clearance: DEFAULT_GIRDER_CLEARANCE};
    };
  }

  function loftZAt(storey:Storey, x:Float, y:Float, dropBelowCeilingMm:Float, radius:Float):Float {
    final ceil = ceilingAt(storey, x, y);
    return Math.round(ceil - dropBelowCeilingMm);
  }

  function ceilingAt(storey:Storey, x:Float, y:Float):Float {
    final storeyTop = storey.elevation * 1.0 + storey.clearHeight;
    var z = Math.POSITIVE_INFINITY;
    for (panel in storey.ceilings) {
      final p = panel.part;
      if (x >= p.x && x <= p.east() && y >= p.y && y <= p.north())
        z = Math.min(z, panel.base(storey.elevation) - (panel.ceiling?.board() ?? 0.0));
    }
    final rooms = [for (s in storey.spaces) s.id].concat([for (r in storey.polygons) r.id]);
    for (room in rooms) for (part in plan.building.roomCeilings.get(room) ?? [])
      if (PolygonRoom.contains(part.path, x, y)) z = Math.min(z, part.bottom);
    return z == Math.POSITIVE_INFINITY ? storeyTop : Math.min(z, storeyTop);
  }

  function skirtingDropHint(space:Null<Space>, chain:Array<SkirtingEntry>, radius:Float):{
    preferred:Float,
    avoid:Array<Float>
  } {
    final first = chain[0];
    final avoid = [for (e in chain) if (e.wall.id == first.wall.id) e.along];
    final step = Math.max(80.0, radius * 2.0 + 50.0);
    if (space == null || chain.length < 2) return {preferred: first.along, avoid: avoid};
    // Place the feeder drop slightly upstream of `chain[0]` along the perimeter so skirting runs monotonically
    // `drop -> foot_0 -> foot_1` without reversing back across the drop foot.
    final w = first.wall;
    final probePlus = wallAt(w, Math.min(w.length * 1.0, first.along + 10.0), first.endpoint.wallSide, 5.0);
    final posPlus = perimeterCoord(space, probePlus.x, probePlus.y);
    final perim = 2.0 * (space.width + space.depth);
    final fwdStep = (posPlus - first.perimeterPos + perim) % perim;
    // Increasing `along` moves forward along the perimeter when `fwdStep < perim / 2`; upstream is the opposite sign.
    final upstreamDir = fwdStep < perim / 2.0 ? -1.0 : 1.0;
    final preferred = Math.max(80.0, Math.min(w.length - 80.0, first.along + upstreamDir * step));
    // Also block the downstream side of `first.along` on this wall so the chosen stud bay stays upstream.
    if (upstreamDir > 0) avoid.push(first.along - step);
    else avoid.push(first.along + step);
    return {preferred: preferred, avoid: avoid};
  }

  function ceilingProbe(ep:ResolvedEndpoint):{x:Float, y:Float} {
    final wall = ep.wall;
    if (wall == null) return {x: ep.point.x, y: ep.point.y};
    return wallAt(wall, ep.wallAlong, ep.wallSide, 10.0);
  }

  function safePlenumZ(storey:Storey, wall:Wall, x:Float, y:Float, radius:Float):Float {
    final wallHead = storey.elevation * 1.0 + storey.clearHeight;
    var topTrackBottom = wallHead - 45.0;
    final wallFrame = framing.walls.find(rw -> rw.wall.id == wall.id && rw.storey.id == storey.id);
    if (wallFrame != null) {
      for (entry in wallFrame.schedule) {
        final c = entry.member.component;
        if (c.base > wall.length * 0 && c.base + c.height >= storey.clearHeight - 5.0 && c.height <= 90.0)
          topTrackBottom = Math.min(topTrackBottom, storey.elevation + c.base);
      }
    }
    final ceil = ceilingAt(storey, x, y);
    final highLimit = topTrackBottom - radius - 20.0;
    if (ceil + radius + 15.0 < highLimit) return Math.round((ceil + highLimit) / 2.0);
    return Math.round(highLimit);
  }

  function resolveSkirtingZ(storey:Storey, heightMm:Float, radius:Float):Float {
    for (parts in plan.building.skirtings) for (p in parts) {
      if (p.depth < radius * 2) continue;
      final absZ = storey.elevation + heightMm;
      if (absZ > p.bottom + 1.0 && absZ < p.bottom + p.height - 1.0) return absZ;
      if (heightMm > 1.0 && heightMm < p.height - 1.0) return p.bottom + heightMm;
    }
    return storey.elevation + heightMm;
  }

  function orderTargetsNearest(source:ResolvedEndpoint, targets:Array<ResolvedEndpoint>):Array<ResolvedEndpoint> {
    final remaining = targets.copy();
    final ordered:Array<ResolvedEndpoint> = [];
    var cx = source.point.x, cy = source.point.y;
    while (remaining.length > 0) {
      var bestIdx = 0, bestD = Math.POSITIVE_INFINITY;
      for (i in 0...remaining.length) {
        final dx = remaining[i].point.x - cx, dy = remaining[i].point.y - cy;
        final d = dx * dx + dy * dy;
        if (d < bestD) {
          bestD = d;
          bestIdx = i;
        }
      }
      final chosen = remaining.splice(bestIdx, 1)[0];
      ordered.push(chosen);
      cx = chosen.point.x;
      cy = chosen.point.y;
    }
    return ordered;
  }

  function segmentHasNoClash(a:Pt3, b:Pt3, radius:Float):Bool {
    if (dist3(a, b) < 0.05) return true;
    for (obs in obstacles) {
      if (obs.role == "service-box") continue;
      if (!nearSegment(a.x, a.y, a.z, b.x, b.y, b.z, radius, obs)) continue;
      if (segmentBoxDistance(a.x, a.y, a.z, b.x, b.y, b.z, obs.box) < radius - 0.05) return false;
    }
    return true;
  }

  function segmentClearOfRuns(a:Pt3, b:Pt3, radius:Float):Bool {
    if (dist3(a, b) < 0.05) return true;
    final s = new ServiceSegment("probe", "probe", "electrical", Math.round(radius * 2), 1,
      new ServicePoint("", "", "", a.id != "" ? a.id : "__pa", "", "", a.x, a.y, a.z, ""),
      new ServicePoint("", "", "", b.id != "" ? b.id : "__pb", "", "", b.x, b.y, b.z, ""));
    for (r in runs) for (o in r.toServiceSegments()) {
      if (segmentsJoined(s, o)) continue;
      if (segmentToSegmentDistance(s, o) < radius + o.diameter / 2.0 - 0.1) return false;
    }
    return true;
  }

  function countPolylineClashes(pts:Array<Pt3>, radius:Float):Int {
    var hits = 0;
    for (i in 1...pts.length) {
      final a = pts[i - 1], b = pts[i];
      if (dist3(a, b) < 0.05) continue;
      for (obs in obstacles) {
        if (obs.role == "service-box") continue;
        if (!nearSegment(a.x, a.y, a.z, b.x, b.y, b.z, radius, obs)) continue;
        if (segmentBoxDistance(a.x, a.y, a.z, b.x, b.y, b.z, obs.box) < radius - 0.05) hits++;
      }
    }
    return hits;
  }

  function countSelfOrRunOverlaps(existing:Array<Pt3>, trial:Array<Pt3>, radius:Float):Int {
    var hits = 0;
    // Detect immediate 180-degree reversal onto the incoming segment of `existing`.
    if (existing.length >= 2 && trial.length >= 2) {
      final p0 = existing[existing.length - 2], p1 = existing[existing.length - 1], p2 = trial[1];
      final ux = p1.x - p0.x, uy = p1.y - p0.y, uz = p1.z - p0.z;
      final vx = p2.x - p1.x, vy = p2.y - p1.y, vz = p2.z - p1.z;
      final lu = Math.sqrt(ux * ux + uy * uy + uz * uz), lv = Math.sqrt(vx * vx + vy * vy + vz * vz);
      if (lu > 1e-4 && lv > 1e-4 && (ux * vx + uy * vy + uz * vz) / (lu * lv) < -0.999) hits += 4;
    }
    // Check trial segments against prior segments of `existing` and previously routed runs.
    for (i in 1...trial.length) {
      final a = trial[i - 1], b = trial[i];
      if (dist3(a, b) < 0.05) continue;
      final s = new ServiceSegment("trial", "trial", "electrical", Math.round(radius * 2), i,
        new ServicePoint("", "", "", i == 1 && existing.length > 0 ? existing[existing.length - 1].id : 't${i - 1}', "",
        "", a.x, a.y, a.z, ""),
        new ServicePoint("", "", "", 't$i', "", "", b.x, b.y, b.z, ""));
      for (j in 1...existing.length) {
        final ea = existing[j - 1], eb = existing[j];
        if (dist3(ea, eb) < 0.05) continue;
        if (i == 1 && j == existing.length - 1) continue;
        final o = new ServiceSegment("prev", "prev", "electrical", Math.round(radius * 2), j,
          new ServicePoint("", "", "", ea.id != "" ? ea.id : 'e${j - 1}', "", "", ea.x, ea.y, ea.z, ""),
          new ServicePoint("", "", "", eb.id != "" ? eb.id : 'e$j', "", "", eb.x, eb.y, eb.z, ""));
        if (segmentToSegmentDistance(s, o) < radius * 2.0 - 0.1) hits++;
      }
      for (r in runs) for (o in r.toServiceSegments()) {
        if (segmentsJoined(s, o)) continue;
        if (segmentToSegmentDistance(s, o) < radius + o.diameter / 2.0 - 0.1) hits++;
      }
    }
    return hits;
  }

  function countXYClashes(xy:Array<{x:Float, y:Float}>, z:Float, radius:Float):Int {
    final pts = [for (p in xy) new Pt3(p.x, p.y, z)];
    return countPolylineClashes(pts, radius);
  }

  function ownsServiceBox(boxId:String, s:ServiceSegment):Bool {
    final box = plan.building.serviceBoxes.find(b -> b.id == boxId);
    return box != null && (s.system == (box.spaces > 0 ? "electrical" : "telecom")
      || s.b.device == "socket" && box.holds(s.b.x, s.b.y, s.b.z));
  }

  static function wallDefaultSide(w:Wall):Int {
    final positive = w.owner == "" ? !w.exteriorPositive : (w.face == "east" || w.face == "south");
    return positive ? 1 : -1;
  }

  static function wallAt(w:Wall, along:Float, side:Int, offset:Float):{x:Float, y:Float} {
    final ux = w.vertical ? 0.0 : 1.0, uy = w.vertical ? 1.0 : 0.0;
    final v = side > 0 ? w.faceDepth(true) + offset : -w.faceDepth(false) - offset;
    return {x: w.x + ux * along - uy * v, y: w.y + uy * along + ux * v};
  }

  static function projectAlongWall(w:Wall, x:Float, y:Float):Float {
    final raw = w.vertical ? (y - w.y) : (x - w.x);
    return Math.max(0.0, Math.min(w.length * 1.0, raw));
  }

  static function wallSideTowardSpace(storey:Storey, w:Wall, spaceId:String):Int {
    for (s in [1, -1]) {
      final probe = wallAt(w, w.length / 2.0, s, 5.0);
      if (roomAt(storey, probe.x, probe.y) == spaceId) return s;
    }
    return wallDefaultSide(w);
  }

  static function nearestWallForSpace(storey:Storey, space:Space, x:Float, y:Float):Wall {
    var best = storey.walls[0], bestDist = Math.POSITIVE_INFINITY;
    for (w in storey.walls) {
      if (w.owner != space.id && w.neighbor != space.id) continue;
      final d = w.vertical ? Math.abs(x - w.x) : Math.abs(y - w.y);
      if (d < bestDist) {
        bestDist = d;
        best = w;
      }
    }
    return best;
  }

  static function roomAt(storey:Storey, x:Float, y:Float):Null<String> {
    for (s in storey.spaces) for (p in s.parts)
      if (x >= p.x && x <= p.east() && y >= p.y && y <= p.north()) return s.id;
    for (r in storey.polygons) if (PolygonRoom.contains(r.corners, x, y)) return r.id;
    return null;
  }

  static function perimeterCoord(space:Space, x:Float, y:Float):Float {
    final ds = Math.abs(y - space.y), de = Math.abs(x - space.east());
    final dn = Math.abs(y - space.north()), dw = Math.abs(x - space.x);
    final w = space.width * 1.0, d = space.depth * 1.0;
    final m = Math.min(Math.min(ds, de), Math.min(dn, dw));
    if (m == ds) return Math.max(0.0, Math.min(w, x - space.x));
    if (m == de) return w + Math.max(0.0, Math.min(d, y - space.y));
    if (m == dn) return w + d + Math.max(0.0, Math.min(w, space.east() - x));
    return 2.0 * w + d + Math.max(0.0, Math.min(d, space.north() - y));
  }

  static function endpointPt(ep:ResolvedEndpoint):Pt3
    return new Pt3(ep.point.x, ep.point.y, ep.point.z, ep.point.id, true, ep.point.device, ep.point.circuit,
      ep.point.joint, ep.point.fixture, ep.point.label);

  static function waypointPt(w:MepWaypoint):Pt3 return new Pt3(w.x, w.y, w.z, w.id, true);

  static function appendPt(cur:Pt3, next:Pt3, path:Array<Pt3>):Pt3 {
    if (dist3(cur, next) < 0.05) {
      if (next.pinned || next.id != "") path[path.length - 1] = next;
      return next;
    }
    path.push(next);
    return next;
  }

  static function appendOrthogonalXY(cur:Pt3, tx:Float, ty:Float, z:Float, path:Array<Pt3>):Pt3 {
    var at = cur;
    if (Math.abs(at.x - tx) > 0.5 && Math.abs(at.y - ty) > 0.5) at = appendPt(at, new Pt3(tx, at.y, z), path);
    return appendPt(at, new Pt3(tx, ty, z), path);
  }

  static function dedupXY(pts:Array<{x:Float, y:Float}>):Array<{x:Float, y:Float}> {
    final out:Array<{x:Float, y:Float}> = [];
    for (p in pts) {
      if (out.length == 0) out.push(p);
      else {
        final prev = out[out.length - 1];
        if (Math.abs(prev.x - p.x) > 0.05 || Math.abs(prev.y - p.y) > 0.05) out.push(p);
      }
    }
    return out;
  }

  static function corridorTag(corridor:RoutingCorridor):String return switch corridor {
    case HollowSkirting(_, _): "hollow-skirting";
    case LoftTrunk(_, _): "loft-trunk";
    case ServiceChase(wallId): 'service-chase:$wallId';
    case WallCavity: "wall-cavity";
    case UnderSlab(_): "under-slab";
  }

  static function dist3(a:Pt3, b:Pt3):Float {
    final dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  static function polylineLengthMm(pts:Array<Pt3>):Float {
    var sum = 0.0;
    for (i in 1...pts.length) sum += dist3(pts[i - 1], pts[i]);
    return sum;
  }

  static function roundCoord(v:Float):Float return Math.round(v * 100) / 100;

  static function nearSegment(ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float, radius:Float,
      obs:RoutingObstacle):Bool
    return Math.min(ax, bx) - radius < obs.maxX && Math.max(ax, bx) + radius > obs.minX
      && Math.min(ay, by) - radius < obs.maxY && Math.max(ay, by) + radius > obs.minY
      && Math.min(az, bz) - radius < obs.maxZ && Math.max(az, bz) + radius > obs.minZ;

  /** Exact minimum distance from segment (a, b) to convex OrientedBox via ternary search, matching `ServiceReview`. */
  static function segmentBoxDistance(ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float, box:Box):Float {
    final dx = bx - ax, dy = by - ay, dz = bz - az;
    final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (len < 1e-6) return Math.sqrt(box.square(ax, ay, az));
    var low = 0.0, high = 1.0;
    while ((high - low) * len > 0.0001) {
      final t1 = low + (high - low) / 3.0;
      final t2 = high - (high - low) / 3.0;
      final d1 = box.square(ax + dx * t1, ay + dy * t1, az + dz * t1);
      final d2 = box.square(ax + dx * t2, ay + dy * t2, az + dz * t2);
      if (d1 <= d2) high = t2;
      else low = t1;
    }
    final mid = (low + high) / 2.0;
    return Math.sqrt(box.square(ax + dx * mid, ay + dy * mid, az + dz * mid));
  }

  static function segmentsJoined(s:ServiceSegment, o:ServiceSegment):Bool {
    final start = s.a.id == o.a.id || s.a.id == o.b.id;
    if (!start && s.b.id != o.a.id && s.b.id != o.b.id) return false;
    final p = start ? s.a : s.b, q = start ? s.b : s.a, r = o.a.id == p.id ? o.b : o.a;
    final ux = q.x - p.x, uy = q.y - p.y, uz = q.z - p.z;
    final vx = r.x - p.x, vy = r.y - p.y, vz = r.z - p.z;
    return ux * vx + uy * vy + uz * vz < (1 - 1e-9) * s.length() * o.length();
  }

  static function segmentToSegmentDistance(s:ServiceSegment, o:ServiceSegment):Float {
    final len = s.length();
    if (len < 1e-6) return Math.sqrt(pointToSegmentSquare(o, s.a.x, s.a.y, s.a.z));
    var low = 0.0, high = 1.0;
    while ((high - low) * len > 0.0001) {
      final t1 = low + (high - low) / 3.0, t2 = high - (high - low) / 3.0;
      final d1 = pointToSegmentSquare(o, s.a.x + (s.b.x - s.a.x) * t1, s.a.y + (s.b.y - s.a.y) * t1,
        s.a.z + (s.b.z - s.a.z) * t1);
      final d2 = pointToSegmentSquare(o, s.a.x + (s.b.x - s.a.x) * t2, s.a.y + (s.b.y - s.a.y) * t2,
        s.a.z + (s.b.z - s.a.z) * t2);
      if (d1 <= d2) high = t2;
      else low = t1;
    }
    final mid = (low + high) / 2.0;
    return Math.sqrt(pointToSegmentSquare(o, s.a.x + (s.b.x - s.a.x) * mid, s.a.y + (s.b.y - s.a.y) * mid,
      s.a.z + (s.b.z - s.a.z) * mid));
  }

  static function pointToSegmentSquare(s:ServiceSegment, x:Float, y:Float, z:Float):Float {
    final ux = s.b.x - s.a.x, uy = s.b.y - s.a.y, uz = s.b.z - s.a.z;
    final denom = ux * ux + uy * uy + uz * uz;
    final u = denom < 1e-9 ? 0.0 : Math.max(0.0, Math.min(1.0, ((x - s.a.x) * ux + (y - s.a.y) * uy + (z - s.a.z) * uz)
      / denom));
    final dx = x - s.a.x - ux * u, dy = y - s.a.y - uy * u, dz = z - s.a.z - uz * u;
    return dx * dx + dy * dy + dz * dz;
  }
}
