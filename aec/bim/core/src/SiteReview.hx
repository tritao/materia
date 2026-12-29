package materia.bim.core;

import materia.bim.core.PolygonRoom.Corner;
import materia.bim.core.Site.PlacedBuilding;
import materia.terrain.ChannelVolume;
import materia.terrain.Drainage;
import materia.terrain.Drainage.FlowNode;
import materia.terrain.Earthworks;
import materia.terrain.GradeFootprint;
import materia.terrain.Parcel;
import materia.terrain.Parcel.EdgeClearance;
import materia.terrain.Terrain.Vertex;

/** Per-building check against the site's property boundary and per-edge setbacks. */
struct BuildingSetbackCheck {
  public final buildingId:String;
  public final label:String;
  public final insideBoundary:Bool;
  public final insideBuildable:Bool;
  public final minBoundaryClearanceMm:Float;
  public final minSetbackMarginMm:Float;
  public final edgeClearances:Array<EdgeClearance>;

  public function compliant():Bool return insideBoundary && insideBuildable;
}

/** Pairwise building-to-building overlap and clear separation check in site coordinates. */
struct BuildingConflict {
  public final buildingA:String;
  public final labelA:String;
  public final buildingB:String;
  public final labelB:String;
  public final overlaps:Bool;
  public final touches:Bool;
  public final foundationOverlaps:Bool;
  public final separationMm:Float;
  public final requiredSeparationMm:Float;

  public function hasConflict():Bool
    return overlaps || foundationOverlaps
      || (requiredSeparationMm > 0 && separationMm < requiredSeparationMm - 1e-6);
}

/** Resolved site-space roof downpipe route for one placed building. */
struct SiteDownpipeRoute {
  public final buildingId:String;
  public final buildingLabel:String;
  public final roofLabel:String;
  public final edge:String;
  public final foot:Vertex;
  public final surveyed:Bool;
  public final route:Array<FlowNode>;

  public function destination():String {
    if (!surveyed) return "Outside survey";
    if (route.length == 0) return "No clear route";
    final end = route[route.length - 1];
    final label = if (!end.outlet) "Low point" else if (end.assigned) "Outlet" else "Site boundary";
    return (route.exists(n -> n.channel) ? "Channel → " : "") + label + (end.name == "" ? "" : " " + end.name);
  }
}

/** Site-wide advisory drainage issue across all placed buildings and channels. */
struct SiteDrainageIssue {
  public final kind:String;
  public final buildingId:String;
  public final targetBuildingId:String;
  public final message:String;
  public final x:Float;
  public final y:Float;
  public final from:Vertex;
  public final to:Vertex;
  public final volumes:Array<ChannelVolume> = [];
}

private class PlacedFootprints {
  public final walls:Array<Array<Corner>>;
  public final bases:Array<Array<Corner>>;

  public function new(public final placed:PlacedBuilding) {
    walls = placed.footprintPaths();
    bases = placed.foundationPaths();
  }
}

/** Advisory site-level checks for setbacks, building conflicts, and multi-building drainage. */
class SiteReview {
  static function toGradeFootprints(paths:Array<Array<Corner>>):Array<GradeFootprint> {
    final result:Array<GradeFootprint> = [];
    for (path in paths) {
      if (path.length < 3) continue;
      final shape = GradeFootprint([[for (c in path) Vertex(c.x, c.y, 0)]]);
      if (shape.areaM2 > 1e-12) result.push(shape);
    }
    return result;
  }

  public static function checkSetbacks(parcel:Null<Parcel>,
      buildings:Array<PlacedBuilding>):Array<BuildingSetbackCheck> {
    if (parcel == null) return [];
    final results:Array<BuildingSetbackCheck> = [];
    for (placed in buildings) {
      final shapes = toGradeFootprints(placed.footprintPaths());
      final check = parcel.checkFootprints(shapes);
      results.push(BuildingSetbackCheck(placed.id, placed.displayLabel(), check.insideBoundary,
        check.insideBuildable, check.minBoundaryClearanceMm, check.minSetbackMarginMm, check.edgeClearances));
    }
    return results;
  }

  static function footprintPairOverlap(a:Array<GradeFootprint>, b:Array<GradeFootprint>):Bool {
    for (fa in a) {
      for (fb in b) {
        if (fa.overlapsInterior(fb)) return true;
      }
    }
    return false;
  }

  static function footprintPairDistance(a:Array<GradeFootprint>, b:Array<GradeFootprint>):Float {
    var best = Math.POSITIVE_INFINITY;
    for (fa in a) {
      for (fb in b) {
        final d = fa.distanceTo(fb);
        if (d < best) best = d;
        if (best == 0.0) return 0.0;
      }
    }
    return best.isFinite() ? best : 0.0;
  }

  public static function checkConflicts(buildings:Array<PlacedBuilding>,
      minSeparationMm:Float = 0.0):Array<BuildingConflict> {
    final wallShapes = [for (b in buildings) toGradeFootprints(b.footprintPaths())];
    final baseShapes = [for (b in buildings) toGradeFootprints(b.foundationPaths())];
    final conflicts:Array<BuildingConflict> = [];
    for (i in 0...buildings.length) {
      for (j in i + 1...buildings.length) {
        final a = buildings[i];
        final b = buildings[j];
        final overlaps = footprintPairOverlap(wallShapes[i], wallShapes[j]);
        final sep = overlaps ? 0.0 : footprintPairDistance(wallShapes[i], wallShapes[j]);
        final touches = overlaps || sep <= 1e-6;
        final baseOverlaps = footprintPairOverlap(baseShapes[i], baseShapes[j]);
        conflicts.push(BuildingConflict(a.id, a.displayLabel(), b.id, b.displayLabel(), overlaps, touches,
          baseOverlaps, sep, minSeparationMm));
      }
    }
    return conflicts;
  }

  // Split at boundary crossings, then test interval interiors. A tangent
  // or a run along the outside edge does not pass through the footprint.
  static function entry(path:Array<Corner>, a:Vertex, b:Vertex):Null<Float> {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final cuts = [0.0, 1.0];
    var last = path[path.length - 1];
    for (p in path) {
      final u = p.x - last.x;
      final v = p.y - last.y;
      final det = dx * v - dy * u;
      if (Math.abs(det) > 1e-8) {
        final x = last.x - a.x;
        final y = last.y - a.y;
        final t = (x * v - y * u) / det;
        final s = (x * dy - y * dx) / det;
        if (t > 0 && t < 1 && s >= 0 && s <= 1) cuts.push(t);
      }
      last = p;
    }
    cuts.sort((u, v) -> std.Comparison.compare(u, v));
    for (i in 1...cuts.length) {
      if (cuts[i] - cuts[i - 1] < 1e-10) continue;
      final t = (cuts[i] + cuts[i - 1]) / 2;
      final x = a.x + t * dx;
      final y = a.y + t * dy;
      if (!PolygonRoom.contains(path, x, y)) continue;
      final q = Corner("", "", x, y);
      var edge = path[path.length - 1];
      var onEdge = false;
      for (p in path) {
        if (PolygonRoom.intersects(q, q, edge, p)) onEdge = true;
        edge = p;
      }
      if (!onEdge) return cuts[i - 1];
    }
    return null;
  }

  static function firstEntry(paths:Array<Array<Corner>>, a:Vertex, b:Vertex):Null<Float> {
    var hit:Null<Float> = null;
    for (path in paths) {
      final t = entry(path, a, b);
      if (t != null && (hit == null || t < hit)) hit = t;
    }
    return hit;
  }

  static function segmentHitsAny(paths:Array<Array<Corner>>, a:Vertex, b:Vertex):Bool {
    final start = Corner("", "", a.x, a.y);
    final end = Corner("", "", b.x, b.y);
    for (path in paths) {
      if (PolygonRoom.contains(path, a.x, a.y)) return true;
      var last = path[path.length - 1];
      for (p in path) {
        if (PolygonRoom.intersects(start, end, last, p)) return true;
        last = p;
      }
    }
    return false;
  }

  static function checkChannelConflicts(entries:Array<PlacedFootprints>, work:Null<Earthworks>,
      issues:Array<SiteDrainageIssue>):Void {
    if (work == null || work.channelVolumes.length == 0) return;
    final volumes = work.channelVolumes;
    final groups:Map<Int, Array<ChannelVolume>> = [];
    function collect(piece:ChannelVolume):Void {
      final group = groups.get(piece.channel);
      if (group == null) groups.set(piece.channel, [piece]);
      else group.push(piece);
    }
    function checkPath(path:Array<Corner>, ?bottom:Float, ?top:Float):Void {
      final shape = GradeFootprint([[for (p in path) Vertex(p.x, p.y, 0)]]);
      var east = shape.west;
      var north = shape.south;
      for (p in path) {
        east = Math.max(east, p.x);
        north = Math.max(north, p.y);
      }
      for (cut in volumes) {
        if (!cut.poly.exists(p -> p.x < east) || !cut.poly.exists(p -> p.y < north)) continue;
        for (piece in cut.intersect(shape, bottom, top)) collect(piece);
      }
    }
    function report(kind:String, buildingId:String, description:String):Void {
      final ids = [for (id in groups.keys()) id];
      ids.sort((a, b) -> std.Comparison.compare(a, b));
      for (id in ids) {
        final pieces = groups.get(id);
        if (pieces == null) continue;
        var largest = pieces[0];
        for (piece in pieces) {
          if (piece.area() > largest.area()) largest = piece;
        }
        final hit = largest.centre();
        issues.push(SiteDrainageIssue(kind, buildingId, buildingId, "Channel " + id + " " + description, hit.x,
          hit.y, hit, hit, pieces));
      }
      groups.clear();
    }
    function checkBoxes(placed:PlacedBuilding, parts:Array<PadFooting.ConcreteBox>):Void {
      for (p in parts) {
        final path = placed.boxPath(p);
        checkPath(path, placed.elevation + p.bottom, placed.elevation + p.top);
      }
    }
    for (item in entries) {
      final placed = item.placed;
      final b = placed.building;
      final label = placed.displayLabel();
      final strip = b.foundation;
      if (strip != null) {
        checkBoxes(placed, strip.boxes);
        for (pour in strip.pours) {
          checkPath(placed.transformPath(pour.path), placed.elevation + pour.base,
            placed.elevation + strip.top);
        }
        report("channelFoundation", placed.id, 'intersects $label strip footing');
      }
      for (pad in b.pads) checkBoxes(placed, pad.parts);
      report("channelFoundation", placed.id, 'intersects $label pad footing');
      final raft = b.raft;
      if (raft != null) {
        checkBoxes(placed, raft.parts);
        report("channelFoundation", placed.id, 'intersects $label raft');
      }
      for (path in item.walls) checkPath(path);
      report("channelBuilding", placed.id, 'enters $label footprint');
    }
    for (panel in work.wallBases) {
      for (cut in volumes) {
        for (piece in cut.intersectBase(panel)) collect(piece);
      }
    }
    report("channelFoundation", "", "intersects retaining wall base");
  }

  static function checkRouteAgainstFoundations(source:PlacedBuilding, roofLabel:String, start:Vertex,
      route:Array<FlowNode>, entries:Array<PlacedFootprints>, issues:Array<SiteDrainageIssue>):Bool {
    var flagged = false;
    var prev = start;
    for (node in route) {
      final next = node.point;
      for (target in entries) {
        if (target.bases.length == 0) continue;
        final t = firstEntry(target.bases, prev, next);
        if (t != null && t > 0) {
          final hitX = prev.x + t * (next.x - prev.x);
          final hitY = prev.y + t * (next.y - prev.y);
          issues.push(SiteDrainageIssue("downpipeFoundation", source.id, target.placed.id,
            '${source.displayLabel()} $roofLabel runoff enters ${target.placed.displayLabel()} foundation footprint',
            hitX, hitY, prev, next));
          flagged = true;
          return true;
        }
      }
      prev = next;
    }
    return flagged;
  }

  public static function reviewDrainage(buildings:Array<PlacedBuilding>, surface:Null<Earthworks>,
      flow:Null<Drainage>, work:Null<Earthworks>):{
        downpipes:Array<SiteDownpipeRoute>,
        issues:Array<SiteDrainageIssue>
      } {
    final downpipes:Array<SiteDownpipeRoute> = [];
    final issues:Array<SiteDrainageIssue> = [];
    if (flow == null) return {downpipes: downpipes, issues: issues};
    final entries = [for (b in buildings) PlacedFootprints(b)];
    final allWalls = [for (e in entries) for (path in e.walls) path];
    checkChannelConflicts(entries, work, issues);

    function addIssue(kind:String, buildingId:String, targetId:String, message:String, a:Vertex, b:Vertex,
        t:Float):Void {
      issues.push(SiteDrainageIssue(kind, buildingId, targetId, message, a.x + t * (b.x - a.x),
        a.y + t * (b.y - a.y), a, b));
    }
    function tag(n:FlowNode, link:String):String return n.name == "" ? "" : " " + link + " " + n.name;
    function blocked(a:Vertex, b:Vertex):Bool return segmentHitsAny(allWalls, a, b);

    // Route every placed building's roof downpipes on the shared site terrain.
    final gradeSurface = surface ?? work;
    for (entryItem in entries) {
      final placed = entryItem.placed;
      final b = placed.building;
      for (roof in b.roofs) {
        for (part in roof.trim) {
          for (run in part.runs) {
            final d = run.discharge;
            if (d == null) continue;
            final label = roof.spec.label + (run.edge == "" ? "" : " " + run.edge);
            final footXY = placed.toSite(d.foot.x, d.foot.y, 0);
            final sample = gradeSurface?.sample(footXY.x, footXY.y);
            final foot = Vertex(footXY.x, footXY.y, (sample == null ? placed.elevation : sample.point.z) + 100.0);
            final route = sample == null ? [] : flow.route(sample, blocked);
            final dp = SiteDownpipeRoute(placed.id, placed.displayLabel(), roof.spec.label, run.edge, foot,
              sample != null, route);
            downpipes.push(dp);
            if (route.length == 0) {
              var enteredFoundation = false;
              if (sample != null) {
                final unblocked = flow.route(sample, (_, _) -> false);
                if (unblocked.length > 0) {
                  enteredFoundation = checkRouteAgainstFoundations(placed, label, sample.point, unblocked, entries,
                    issues);
                }
              }
              if (!enteredFoundation) {
                addIssue("disconnected", placed.id, "", '${placed.displayLabel()} $label · ${dp.destination()}', foot,
                  foot, 0);
              }
            } else {
              if (!route[route.length - 1].outlet) {
                addIssue("trappedPipe", placed.id, "", '${placed.displayLabel()} $label drains to a low point', foot,
                  foot, 0);
              }
              if (sample != null) checkRouteAgainstFoundations(placed, label, sample.point, route, entries, issues);
            }
          }
        }
      }
    }

    for (n in flow.lows) {
      addIssue("trapped", "", "", "Trapped runoff" + tag(n, "at") + " · " + n.areaM2.roundTo(1) + " m²",
        n.point, n.point, 0);
    }

    for (n in flow.nodes) {
      if (n.next >= 0) {
        final a = n.point;
        var end = flow.nodes[n.next];
        if (n.channel) {
          if (n.surveyId == "") continue;
          while (end.surveyId == "" && end.next >= 0) end = flow.nodes[end.next];
        }
        final b = end.point;
        if (n.channel) {
          if (flow.cut != null) continue;
          var crossed = false;
          for (target in entries) {
            final t = firstEntry(target.walls, a, b);
            if (t != null) {
              addIssue("crossing", target.placed.id, target.placed.id,
                'Channel${tag(n, "from")} crosses ${target.placed.displayLabel()}', a, b, t);
              crossed = true;
            }
          }
          if (crossed) continue;
        }
        if (a.z <= b.z + 0.0001 || allWalls.exists(p -> PolygonRoom.contains(p, a.x, a.y))) continue;
        for (target in entries) {
          if (target.bases.length == 0) continue;
          final t = firstEntry(target.bases, a, b);
          if (t != null && t > 0) {
            addIssue("foundation", target.placed.id, target.placed.id,
              'Runoff${tag(n, "from")} enters ${target.placed.displayLabel()} foundation footprint', a, b, t);
          }
        }
      }
    }
    return {downpipes: downpipes, issues: issues};
  }
}
