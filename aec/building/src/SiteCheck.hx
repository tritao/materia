package materia.building;

import materia.bim.core.PolygonRoom;
import materia.bim.core.PolygonRoom.Corner;
import materia.bim.core.Site;
import materia.bim.core.Site.PlacedBuilding;
import materia.building.SiteDocument.SiteAccessRoute;
import std.text.Numbers;
import materia.terrain.GradeFootprint;
import materia.terrain.Parcel;
import materia.terrain.Terrain.Vertex;

/** Result of checking one truck/vehicle access corridor and loading apron against parcel and buildings. */
struct AccessCorridorCheck {
  public final id:String;
  public final label:String;
  public final widthMm:Float;
  public final minRequiredWidthMm:Float;
  public final turningRadiusMm:Float;
  public final routeLengthM:Float;
  public final insideParcel:Bool;
  public final minParcelClearanceMm:Float;
  public final minBuildingClearanceMm:Float;
  public final closestBuildingId:String;
  public final closestBuildingLabel:String;
  public final apronInsideParcel:Bool;
  public final apronClear:Bool;
  public final apronClearanceMm:Float;
  public final servedDoorCount:Int;
  public final nearestDoorGapMm:Float;
  public final issues:Array<String>;

  public function compliant():Bool return issues.length == 0;
}

/** Summary and problem report for a multi-building Site. */
class SiteCheck {
  /** Absolute statutory minimum clear width (3.5 m) for truck/emergency vehicle access. */
  public static inline final MIN_TRUCK_WIDTH_MM = 3500.0;
  /** Maximum gap between turning apron perimeter and served loading door face (6.0 m). */
  public static inline final MAX_LOADING_DOOR_APPROACH_MM = 6000.0;
  /** Minimum door width (3.0 m) classified as an industrial truck loading door. */
  public static inline final INDUSTRIAL_DOOR_MIN_WIDTH_MM = 3000;

  public final problems:Array<String> = [];
  public final accessChecks:Array<AccessCorridorCheck> = [];
  public final buildingCount:Int;
  public final totalFootprintM2:Float;
  public final totalFloorAreaM2:Float;
  public final plotAreaM2:Null<Float>;
  public final buildableAreaM2:Null<Float>;
  public final coveragePercent:Null<Float>;
  public final floorAreaRatio:Null<Float>;
  public final excavationM3:Float;
  public final fillM3:Float;
  public final netBalanceM3:Float;

  final lines:Array<String> = [];

  public static function read(site:Site, ?accessRoutes:Array<SiteAccessRoute>):SiteCheck
    return SiteCheck(site, accessRoutes);

  public static function forDocument(doc:SiteDocument):SiteCheck return SiteCheck(doc.site, doc.accessRoutes);

  function new(public final site:Site, ?accessRoutes:Array<SiteAccessRoute>) {
    buildingCount = site.buildings.length;
    totalFootprintM2 = site.totalFootprintAreaM2();
    totalFloorAreaM2 = site.totalFloorAreaM2();
    plotAreaM2 = site.plotAreaM2();
    buildableAreaM2 = site.buildableAreaM2();
    final ratio = site.siteCoverageRatio();
    coveragePercent = ratio == null ? null : ratio * 100.0;
    floorAreaRatio = site.floorAreaRatio();

    final work = site.earthworks;
    if (work == null) {
      excavationM3 = 0.0;
      fillM3 = 0.0;
      netBalanceM3 = 0.0;
    } else {
      final stages = work.stages;
      excavationM3 = stages?.excavationM3 ?? work.cutM3;
      fillM3 = stages?.placedM3() ?? work.fillM3;
      netBalanceM3 = work.balanceM3();
    }

    summariseBuildings();
    summariseBenchmarks();
    summariseSetbacks();
    summariseConflicts();
    summariseAccess(accessRoutes ?? []);
    summariseEarthworks();
    summariseDrainage();
  }

  function summariseBuildings():Void {
    section("Site", '${site.label} (#${site.id})');
    section("Buildings",
      '$buildingCount placed · footprint ${m2(totalFootprintM2)} · floor area ${m2(totalFloorAreaM2)}');
    final plot = plotAreaM2;
    if (plot != null) {
      final buildable = buildableAreaM2 ?? plot;
      final cov = coveragePercent ?? 0.0;
      final far = floorAreaRatio ?? 0.0;
      section("Plot",
        '${m2(plot)} (buildable ${m2(buildable)}) · coverage ${Numbers.fixed(cov, 1)}% · FAR ${Numbers.fixed(far, 2)}');
    }
    for (placed in site.buildings) {
      final rot = placed.rotationDeg == 0 ? "" : ', rot ${Numbers.fixed(placed.rotationDeg, 1)}°';
      lines.push('  ${placed.displayLabel()} (#${placed.id}): ${m2(placed.footprintAreaM2())} footprint, '
        + '${m2(placed.building.areaM2())} floor, at (${metres(placed.x)}, ${metres(placed.y)}, z=${metres(placed.elevation)})$rot');
    }
  }

  function summariseBenchmarks():Void {
    if (site.benchmarks.length == 0) return;
    var ok = 0;
    for (bm in site.benchmarks) {
      if (site.benchmarkResidualMm(bm) != null) ok++;
    }
    section("Benchmarks", '$ok of ${site.benchmarks.length} on surveyed terrain');
    for (bm in site.benchmarks) {
      final residual = site.benchmarkResidualMm(bm);
      if (residual == null) problem('Benchmark ${bm.label} (#${bm.id}) lies outside surveyed terrain');
      else lines.push('  ok  ${bm.label} (#${bm.id}): residual ${signedMm(residual)}');
    }
  }

  function summariseSetbacks():Void {
    if (site.parcel == null) {
      section("Setbacks", "no parcel defined");
      return;
    }
    final checks = site.setbackChecks;
    final passed = checks.count(c -> c.compliant());
    section("Setbacks", '$passed of ${checks.length} compliant');
    for (c in checks) {
      if (c.compliant()) {
        lines.push('  ok  ${c.label} (#${c.buildingId}): min setback margin +${distance(c.minSetbackMarginMm)} '
          + '(boundary ${distance(c.minBoundaryClearanceMm)})');
      } else {
        final reason = !c.insideBoundary ? "outside property boundary" : "violates setback";
        problem('${c.label} (#${c.buildingId}) $reason (min margin ${signedDistance(c.minSetbackMarginMm)})');
      }
    }
  }

  function summariseConflicts():Void {
    if (site.buildings.length < 2) {
      section("Conflicts", "n/a (single building)");
      return;
    }
    final pairs = site.buildingConflicts;
    final bad = pairs.count(c -> c.hasConflict());
    section("Conflicts", bad == 0 ? "none" : '$bad of ${pairs.length} pairs');
    for (pair in pairs) {
      if (pair.hasConflict()) {
        final detail = if (pair.overlaps) "footprints overlap" else if (pair.foundationOverlaps)
          'foundations overlap (wall separation ${distance(pair.separationMm)})'
          else 'separation ${distance(pair.separationMm)} < required ${distance(pair.requiredSeparationMm)}';
        problem('${pair.labelA} (#${pair.buildingA}) and ${pair.labelB} (#${pair.buildingB}): $detail');
      } else {
        lines.push('  ok  ${pair.labelA} <-> ${pair.labelB}: clear (${distance(pair.separationMm)})');
      }
    }
  }

  function summariseAccess(routes:Array<SiteAccessRoute>):Void {
    if (routes.length == 0) return;
    final buildingFootprints = [for (b in site.buildings) {placed: b, rings: b.footprintPaths()}];
    for (route in routes) {
      final result = evaluateAccessRoute(route, site.parcel, buildingFootprints);
      accessChecks.push(result);
    }
    final passed = accessChecks.count(c -> c.compliant());
    section("Access", '$passed of ${accessChecks.length} truck corridors clear');
    for (c in accessChecks) {
      if (c.compliant()) {
        final doorInfo = c.servedDoorCount > 0
          ? ', serves ${c.servedDoorCount} loading door(s) (apron gap ${distance(c.nearestDoorGapMm)})' : "";
        final bldgInfo = c.minBuildingClearanceMm.isFinite()
          ? ', min building offset ${distance(c.minBuildingClearanceMm)} (clear corridor ${distance(c.widthMm)})' : "";
        lines.push('  ok  ${c.label} (#${c.id}): ${Numbers.fixed(c.routeLengthM, 1)} m drive, '
          + 'width ${distance(c.widthMm)}, turning radius ${distance(c.turningRadiusMm)}$bldgInfo$doorInfo');
      } else {
        for (issue in c.issues) problem(issue);
      }
    }
  }

  static function evaluateAccessRoute(route:SiteAccessRoute, parcel:Null<Parcel>,
      buildings:Array<{placed:PlacedBuilding, rings:Array<Array<Corner>>}>):AccessCorridorCheck {
    final issues:Array<String> = [];
    final reqMinWidth = Math.max(route.minWidthMm, MIN_TRUCK_WIDTH_MM);
    final effectiveWidth = Math.max(route.widthMm, reqMinWidth);
    final halfW = effectiveWidth / 2.0;

    if (route.widthMm < reqMinWidth - 1e-3) {
      issues.push('Truck access ${route.label} (#${route.id}) width ${distance(route.widthMm)} '
        + 'is below minimum clear width ${distance(reqMinWidth)}');
    }

    var totalLenMm = 0.0;
    for (i in 1...route.points.length) {
      final a = route.points[i - 1], b = route.points[i];
      totalLenMm += Math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
    }
    if (totalLenMm < 1.0) {
      issues.push('Truck access ${route.label} (#${route.id}) has zero length');
    }

    // 1. Check corridor containment within parcel boundary (including ±halfW corridor edges).
    var insideParcel = true;
    var minParcelClear = Math.POSITIVE_INFINITY;
    if (parcel != null) {
      final boundary = parcel.boundary;
      for (i in 1...route.points.length) {
        final a = route.points[i - 1], b = route.points[i];
        final dx = b.x - a.x, dy = b.y - a.y;
        final segLen = Math.sqrt(dx * dx + dy * dy);
        if (segLen < 1e-6) continue;
        final nx = -dy / segLen, ny = dx / segLen;
        final corners = [
          Vertex(a.x + nx * halfW, a.y + ny * halfW, 0),
          Vertex(b.x + nx * halfW, b.y + ny * halfW, 0),
          Vertex(b.x - nx * halfW, b.y - ny * halfW, 0),
          Vertex(a.x - nx * halfW, a.y - ny * halfW, 0)
        ];
        final segEdges = [
          {u: corners[0], v: corners[1]},
          {u: corners[1], v: corners[2]},
          {u: corners[2], v: corners[3]},
          {u: corners[3], v: corners[0]}
        ];
        for (c in corners) {
          if (!boundary.containsPoint(c.x, c.y, 1.0)) insideParcel = false;
          final dist = pointToBoundaryDistance(c.x, c.y, boundary);
          final signed = boundary.containsPoint(c.x, c.y, 1.0) ? dist : -dist;
          minParcelClear = Math.min(minParcelClear, signed);
        }
        // Check that no corridor edge exits through a concave parcel edge.
        for (se in segEdges) {
          final midX = (se.u.x + se.v.x) / 2.0, midY = (se.u.y + se.v.y) / 2.0;
          if (!boundary.containsPoint(midX, midY, 1.0)) insideParcel = false;
          for (be in boundary.edges) {
            if (strictSegmentsCross(se.u, se.v, be.a, be.b)) insideParcel = false;
          }
        }
      }
      if (!insideParcel) {
        issues.push('Truck access ${route.label} (#${route.id}) extends outside property parcel boundary');
      }
    }

    // 2. Check clear width past every placed building footprint (zero overlap + half-width clearance).
    var minBldgClear = Math.POSITIVE_INFINITY;
    var closestBldgId = "";
    var closestBldgLabel = "";
    for (entry in buildings) {
      final d = polylineToRingsDistance(route.points, entry.rings);
      if (d < minBldgClear) {
        minBldgClear = d;
        closestBldgId = entry.placed.id;
        closestBldgLabel = entry.placed.displayLabel();
      }
      if (d < halfW - 1.0) {
        final detail = d <= 1e-3 ? "collides with footprint"
          : 'leaves ${distance(d)} from centreline (< ${distance(halfW)} required for ${distance(effectiveWidth)} corridor)';
        issues.push('Truck access ${route.label} (#${route.id}) blocked by ${entry.placed.displayLabel()} '
          + '(#${entry.placed.id}): $detail');
      }
    }

    // 3. Check turning apron clearance against parcel boundary and all placed building footprints.
    var apronInsideParcel = true;
    var apronClear = true;
    var apronClearance = Math.POSITIVE_INFINITY;
    final radius = route.turningRadiusMm;
    if (radius > 0) {
      if (parcel != null) {
        final boundary = parcel.boundary;
        final cInside = boundary.containsPoint(route.apronX, route.apronY, 1.0);
        final cDist = pointToBoundaryDistance(route.apronX, route.apronY, boundary);
        if (!cInside || cDist < radius - 1.0) {
          apronInsideParcel = false;
          final actual = cInside ? cDist : -cDist;
          issues.push('Truck access ${route.label} (#${route.id}) turning apron '
            + '(radius ${distance(radius)}) extends outside parcel boundary (clearance ${signedDistance(actual)})');
        }
      }
      for (entry in buildings) {
        final da = pointToRingsDistance(route.apronX, route.apronY, entry.rings);
        apronClearance = Math.min(apronClearance, da);
        if (da < radius - 1.0) {
          apronClear = false;
          issues.push('Truck access ${route.label} (#${route.id}) turning apron '
            + '(radius ${distance(radius)}) encroaches on ${entry.placed.displayLabel()} (#${entry.placed.id}) '
            + '(centre distance ${distance(da)})');
        }
      }
    }

    // 4. Verify turning apron serves the target building's loading doors (when present).
    var servedDoors = 0;
    var nearestDoorGap = Math.POSITIVE_INFINITY;
    final targets = route.targetBuildingId != ""
      ? buildings.filter(e -> e.placed.id == route.targetBuildingId)
      : buildings;
    var totalLoadingDoors = 0;
    for (entry in targets) {
      final doors = loadingDoorMidpoints(entry.placed);
      totalLoadingDoors += doors.length;
      for (pt in doors) {
        final distToCentre = Math.sqrt((pt.x - route.apronX) * (pt.x - route.apronX)
          + (pt.y - route.apronY) * (pt.y - route.apronY));
        final gap = Math.max(0.0, distToCentre - radius);
        if (gap < nearestDoorGap) nearestDoorGap = gap;
        if (gap <= MAX_LOADING_DOOR_APPROACH_MM + 1.0) servedDoors++;
      }
    }
    if (totalLoadingDoors > 0 && servedDoors == 0) {
      issues.push('Truck access ${route.label} (#${route.id}) turning apron does not reach any loading door '
        + '(nearest loading door is ${distance(nearestDoorGap)} beyond apron edge)');
    }

    return AccessCorridorCheck(route.id, route.label, route.widthMm, reqMinWidth, radius, totalLenMm / 1000.0,
      insideParcel, minParcelClear.isFinite() ? minParcelClear : 0.0,
      minBldgClear.isFinite() ? minBldgClear : Math.POSITIVE_INFINITY, closestBldgId, closestBldgLabel,
      apronInsideParcel, apronClear, apronClearance.isFinite() ? apronClearance : Math.POSITIVE_INFINITY,
      servedDoors, nearestDoorGap.isFinite() ? nearestDoorGap : 0.0, issues);
  }

  static function loadingDoorMidpoints(placed:PlacedBuilding):Array<Vertex> {
    final result:Array<Vertex> = [];
    for (level in placed.building.storeys) {
      for (wall in level.walls) {
        if (wall.neighbor != "") continue;
        for (o in wall.openings) {
          if (o.kind != "door" || o.width < INDUSTRIAL_DOOR_MIN_WIDTH_MM) continue;
          final lx = wall.vertical ? wall.x * 1.0 : wall.left() + o.along + o.width / 2.0;
          final ly = wall.vertical ? wall.bottom() + o.along + o.width / 2.0 : wall.y * 1.0;
          result.push(placed.toSite(lx, ly, 0));
        }
      }
    }
    return result;
  }

  static function pointToBoundaryDistance(x:Float, y:Float, boundary:GradeFootprint):Float {
    var best = Math.POSITIVE_INFINITY;
    for (e in boundary.edges) best = Math.min(best, GradeFootprint.pointToSegmentDistance(x, y, e.a, e.b));
    return best;
  }

  static function pointToRingsDistance(x:Float, y:Float, rings:Array<Array<Corner>>):Float {
    var best = Math.POSITIVE_INFINITY;
    for (ring in rings) {
      if (ring.length < 3) continue;
      if (PolygonRoom.contains(ring, x, y)) return 0.0;
      var prev = ring[ring.length - 1];
      for (curr in ring) {
        final d = GradeFootprint.pointToSegmentDistance(x, y, Vertex(prev.x, prev.y, 0),
          Vertex(curr.x, curr.y, 0));
        if (d < best) best = d;
        prev = curr;
      }
    }
    return best;
  }

  static function polylineToRingsDistance(points:Array<SiteDocument.SiteAccessPoint>,
      rings:Array<Array<Corner>>):Float {
    var best = Math.POSITIVE_INFINITY;
    for (i in 1...points.length) {
      final a = points[i - 1];
      final b = points[i];
      final va = Vertex(a.x, a.y, 0);
      final vb = Vertex(b.x, b.y, 0);
      for (ring in rings) {
        if (ring.length < 3) continue;
        if (PolygonRoom.contains(ring, a.x, a.y) || PolygonRoom.contains(ring, b.x, b.y)) return 0.0;
        var prev = ring[ring.length - 1];
        for (curr in ring) {
          final vc = Vertex(prev.x, prev.y, 0);
          final vd = Vertex(curr.x, curr.y, 0);
          if (segmentsIntersect(va, vb, vc, vd)) return 0.0;
          best = Math.min(best, GradeFootprint.pointToSegmentDistance(a.x, a.y, vc, vd));
          best = Math.min(best, GradeFootprint.pointToSegmentDistance(b.x, b.y, vc, vd));
          best = Math.min(best, GradeFootprint.pointToSegmentDistance(prev.x, prev.y, va, vb));
          best = Math.min(best, GradeFootprint.pointToSegmentDistance(curr.x, curr.y, va, vb));
          prev = curr;
        }
      }
    }
    return best;
  }

  static function cross2(a:Vertex, b:Vertex, p:Vertex):Float
    return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);

  static function segmentsIntersect(a:Vertex, b:Vertex, c:Vertex, d:Vertex):Bool {
    if (Math.max(a.x, b.x) < Math.min(c.x, d.x) - 1e-6 || Math.min(a.x, b.x) > Math.max(c.x, d.x) + 1e-6)
      return false;
    if (Math.max(a.y, b.y) < Math.min(c.y, d.y) - 1e-6 || Math.min(a.y, b.y) > Math.max(c.y, d.y) + 1e-6)
      return false;
    final c1 = cross2(a, b, c);
    final c2 = cross2(a, b, d);
    final c3 = cross2(c, d, a);
    final c4 = cross2(c, d, b);
    return c1 * c2 <= 1e-6 && c3 * c4 <= 1e-6;
  }

  static function strictSegmentsCross(a:Vertex, b:Vertex, c:Vertex, d:Vertex):Bool {
    if (Math.max(a.x, b.x) < Math.min(c.x, d.x) || Math.min(a.x, b.x) > Math.max(c.x, d.x)) return false;
    if (Math.max(a.y, b.y) < Math.min(c.y, d.y) || Math.min(a.y, b.y) > Math.max(c.y, d.y)) return false;
    final c1 = cross2(a, b, c);
    final c2 = cross2(a, b, d);
    final c3 = cross2(c, d, a);
    final c4 = cross2(c, d, b);
    return ((c1 > 1e-6 && c2 < -1e-6) || (c1 < -1e-6 && c2 > 1e-6))
      && ((c3 > 1e-6 && c4 < -1e-6) || (c3 < -1e-6 && c4 > 1e-6));
  }

  function summariseEarthworks():Void {
    final work = site.earthworks;
    if (work == null) {
      section("Earthworks", "none");
      return;
    }
    section("Earthworks",
      'excavation ${m3(excavationM3)} · fill ${m3(fillM3)} · net ${signedM3(netBalanceM3)}');
    final stages = work.stages;
    if (stages != null) {
      final channels = work.channelM3 > 0 ? ', channels ${m3(work.channelM3)}' : "";
      lines.push('  grading cut ${m3(stages.gradingCutM3)}, foundation excavation +${m3(stages.extraCutM3())}, '
        + 'buried concrete ${m3(stages.foundationM3)}, backfill ${m3(stages.backfillM3)}$channels');
    }
    if (work.outsideM2 > 1e-4)
      problem('Foundation excavation extends ${m2(work.outsideM2)} outside surveyed terrain');
    if (work.platformOutsideM2 > 1e-4)
      problem('Grading platforms extend ${m2(work.platformOutsideM2)} outside surveyed terrain');
  }

  function summariseDrainage():Void {
    final flow = site.drainage;
    if (flow == null) {
      section("Drainage", "not configured");
      return;
    }
    final issues = site.drainageIssues;
    final ch = flow.channelM > 0 ? ' · ${Numbers.fixed(flow.channelM, 1)} m channels' : "";
    final issueSummary = switch issues.length {
      case 0: "no issues";
      case 1: "1 issue";
      case n: '$n issues';
    };
    section("Drainage", '${site.downpipes.length} downpipes routed · $issueSummary$ch');
    for (issue in issues) problem('Drainage (${issue.kind}): ${issue.message}');
  }

  function section(name:String, result:String):Void lines.push('$name: $result');

  function problem(text:String):Void {
    problems.push(text);
    lines.push("  PROBLEM: " + text);
  }

  static function m2(value:Float):String return '${Numbers.fixed(value, 1)} m²';
  static function m3(value:Float):String return '${Numbers.fixed(value, 1)} m³';
  static function signedM3(value:Float):String return (value < 0 ? "-" : "+") + m3(Math.abs(value));
  static function metres(mm:Float):String return '${Numbers.fixed(mm / 1000.0, 2)} m';
  static function distance(mm:Float):String
    return Math.abs(mm) >= 1000.0 ? '${Numbers.fixed(mm / 1000.0, 2)} m' : '${Math.round(mm)} mm';
  static function signedDistance(mm:Float):String return (mm < 0 ? "-" : "+") + distance(Math.abs(mm));
  static function signedMm(mm:Float):String return (mm < 0 ? "-" : "+") + '${Math.round(Math.abs(mm))} mm';

  public function report():String {
    final end = switch problems.length {
      case 0: "No problems found.";
      case 1: "1 problem.";
      case n: '$n problems.';
    };
    return lines.concat([end]).join("\n");
  }
}
