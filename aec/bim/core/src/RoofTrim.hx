package materia.bim.core;

import materia.bim.core.Roof.RoofSpec;
import materia.bim.core.RoofSurface.RoofEdge;
import materia.bim.core.RoofSurface.RoofVertex;

internal typedef RoofTrimBounds = {
  low:Float,
  west:Float,
  south:Float,
  east:Float,
  north:Float
}

struct TrimSpec {
  public final fascia:Null<Layer> = null;
  public final drop:Int = 40;
  public final soffit:Null<Layer> = null;
  public final horizontal:Bool = false;
  public final drainage:Null<RoofDrainage> = null;
  public final parapet:Null<Parapet> = null;
  /** Courses closing the roof frame above the walls, from the wall core outwards. */
  public final rim:Array<Layer> = [];
  /** Distance from the finished wall face to the outermost rim course. */
  public final rimInset:Int = 0;
}

/** Cross-section in YZ when vertical, XZ otherwise. Swept along the other axis. */
struct RoofPrism {
  public final vertical:Bool;
  public final start:Float;
  public final end:Float;
  public final path:Array<Roof.ProfilePoint>;

  public function volume():Float {
    final a = path[0];
    var area = 0.0;
    for (i in 2...path.length) {
      final b = path[i - 1];
      final c = path[i];
      area += (b.u - a.u) * (c.z - a.z) - (c.u - a.u) * (b.z - a.z);
    }
    return (end - start) * Math.abs(area) / 2;
  }
}

/** A convex footprint bounded vertically by two non-parallel planes. */
struct RoofWedge {
  public final bottom:RoofPanels;
  public final top:RoofPanels;

  public function volume():Float
    return top.volumeAbove(bottom.peak) - bottom.volumeAbove(bottom.peak);
}

/** Bottom polygons in world millimetres. Each is swept vertically by height. */
struct RoofTrim {
  public final id:String;
  public final label:String;
  public final layer:Layer;
  public final panels:RoofPanels;
  public final height:Float;

  public final prisms:Array<RoofPrism>;
  public final runs:Array<RoofDrainage.GutterRun> = [];
  public final wedges:Array<RoofWedge> = [];
  public final sleeves:Array<RoofPenetration.RoofSleeve> = [];
  public final covering:Bool = false;

  public function volume():Float {
    var total = panels.area * height;
    for (p in prisms) total += p.volume();
    for (w in wedges) total += w.volume();
    for (s in sleeves) total += s.volume();
    return total;
  }
  public function key():String return height + ":" + panels.key(0, 0, 0) + ":" + [for (s in sleeves) s.key()].join(";")
    + ":" + [for (w in wedges) w.bottom.key(0, 0, 0) + "/" + w.top.key(0, 0, 0)].join(";") + ":" + [for (p in prisms)
    p.vertical + ":" + p.start + ":" + p.end + ":" + [for (v in p.path) v.u + "," + v.z].join("/")].join(";");

  /** Continue the wall insulation from the wall head to the underside of the covering. */
  static function closeRim(s:RoofSpec, level:Storey, surface:RoofSurface, result:Array<RoofTrim>):Result<Void, String> {
    final trim = s.trim;
    if (trim == null || trim.rim.length == 0) return Ok();
    final wall = RoofFootprint(level, 0);
    if (s.cassetteCover == null || !wall.rectangular())
      return Err("A roof rim needs a cassette covering over a rectangular outline");
    final underside = RoofPanels([for (face in surface.faces) [for (i in face) surface.vertices[i]]]);
    var inset = trim.rimInset * 1.0;
    for (layer in trim.rim) inset += layer.thickness;
    if (trim.rimInset < 0 || 2 * inset >= Math.min(wall.east() - wall.west(), wall.north() - wall.south()))
      return Err("Invalid roof rim thickness or inset");
    for (layer in trim.rim) {
      final outer = inset - layer.thickness;
      final west = wall.west() + outer;
      final east = wall.east() - outer;
      final south = wall.south() + outer;
      final north = wall.north() - outer;
      final t = layer.thickness;
      final faces:Array<Array<RoofVertex>> = [];
      for (r in [
        [west, south, east, south + t],
        [west, north - t, east, north],
        [west, south + t, west + t, north - t],
        [east - t, south + t, east, north - t]
      ]) {
        for (face in underside.band(true, r[0], r[2]).band(false, r[1], r[3]).faces) faces.push(face);
      }
      result.push(RoofTrim(s.id + ":derived:rim-" + layer.id, "Roof rim / " + layer.material, layer,
        RoofPanels(faces), s.frameTop() + s.ventGap * s.slopeFactor(), []));
      inset = outer;
    }
    return Ok();
  }

  internal static function resolve(s:RoofSpec, level:Storey, surface:RoofSurface,
      bounds:RoofTrimBounds):Result<Array<RoofTrim>, String> {
    final low = bounds.low;
    final west = bounds.west;
    final south = bounds.south;
    final east = bounds.east;
    final north = bounds.north;
    final result:Array<RoofTrim> = [];
    final cover = s.cassetteCover;
    if (cover != null) {
      // Vertical sweeps share the plumb ridge plane. Convert normal stock thickness once.
      final factor = s.slopeFactor();
      var z = s.frameTop() + s.ventGap * factor;
      for (layer in cover.layers) {
        final faces:Array<Array<RoofVertex>> = [];
        for (face in surface.faces) {
          faces.push([for (index in face) {
            final p = surface.vertices[index];
            {
              x: p.x, y: p.y, z: p.z + z
            };
          }]);
        }
        final height = layer.thickness * factor;
        result.push(RoofTrim(s.id + ":derived:cover-" + layer.id, layer.material, layer,
          RoofPanels(faces), height, [], covering: true));
        z += height;
      }
    }
    final trim = s.trim;
    if (trim == null) return Ok(result);
    try closeRim(s, level, surface, result);
    final fascia = trim.fascia;
    final soffit = trim.soffit;
    if (fascia != null) {
      if (fascia.thickness <= 0 || trim.drop < 0 || low - trim.drop <= level.elevation)
        return Err("Invalid fascia thickness or drop");
      final faces:Array<Array<RoofVertex>> = [];
      final boardThickness = fascia.thickness;
      final boardDrop = trim.drop;
      final edges = surface.edges.filter(e -> e.kind == Perimeter);
      final v = surface.vertices;
      for (e in edges) {
        final a = v[e.a];
        final b = v[e.b];
        final len = Math.abs(b.x - a.x) + Math.abs(b.y - a.y);
        if (len < 1e-7) continue;
        final dx = (b.x - a.x) / len;
        final dy = (b.y - a.y) / len;
        // CCW perimeter, outward to the right. One board owns each corner.
        // Prefer extending the level board so a rake ends at its true height.
        function join(other:Null<RoofEdge>, start:Bool):Float {
          if (other == null) return 0;
          final p = v[other.a];
          final q = v[other.b];
          final turn = (start ? -1 : 1) * (dx * (q.y - p.y) - dy * (q.x - p.x));
          if (turn == 0) return 0;
          final flat = a.z == b.z;
          final adjacentFlat = p.z == q.z;
          if (!(flat == adjacentFlat ? dx != 0 : flat)) return 0;
          return turn > 0 ? boardThickness : -boardThickness;
        }
        final first = -join(edges.find(t -> t.b == e.a), true);
        final last = len + join(edges.find(t -> t.a == e.b), false);
        if (last <= first) return Err("Fascia is too thick for a roof return");
        function point(u:Float, d:Float):RoofVertex
          return {x: a.x + dx * u + dy * d, y: a.y + dy * u - dx * d, z: a.z + (b.z - a.z) * u / len - boardDrop};
        faces.push([point(first, 0), point(first, fascia.thickness), point(last, fascia.thickness), point(last, 0)]);
      }
      result.push(RoofTrim(s.id + ":derived:fascia", "Fascia", fascia, RoofPanels(faces),
        s.finishedDepth() + trim.drop, []));
    }
    if (soffit != null) {
      if (soffit.thickness <= 0 || low - soffit.thickness <= level.elevation) return Err("Invalid soffit thickness");
      // Independent wall layouts have no room footprint. Their roof uses the
      // storey envelope, so the inner limit is the same envelope without eaves.
      final footprint = level.spaces.length == 0 && !level.walls.exists(w -> !w.independent())
        ? RoofFootprint(level, 0, [{
          l: west + s.overhang,
          b: south + s.overhang,
          r: east - s.overhang,
          t: north - s.overhang
        }])
        : RoofFootprint(level, 0);
      final underside = RoofPanels([for (face in surface.faces) [for (i in face) surface.vertices[i]]]);
      final faces:Array<Array<RoofVertex>> = [];
      final returns:Array<RoofPrism> = [];
      final along = s.ridge == "x";
      final rake = s.form == "gable" || s.form == "mono";
      final start = along ? footprint.west() : footprint.south();
      final end = along ? footprint.east() : footprint.north();
      final t = soffit.thickness;
      function line(strip:RoofPanels, flat:Bool):Void {
        for (face in strip.faces) {
          var z = face[0].z;
          for (p in face) z = Math.min(z, p.z);
          faces.push([for (p in face) {x: p.x, y: p.y, z: (flat ? z : p.z) - t}]);
        }
      }
      for (gap in footprint.outside(west, south, east, north)) {
        final strip = underside.band(true, gap.l, gap.r).band(false, gap.b, gap.t);
        if (!trim.horizontal || !rake) {
          if (trim.horizontal) {
            for (face in strip.faces)
              faces.push([for (p in face) {x: p.x, y: p.y, z: low - t}]);
          }
          else {
            line(strip, false);
          }
          continue;
        }
        // The rake lining reaches the corners. Only the eave between the
        // gable walls is level, with a triangular closure at either end.
        line(strip.band(along, along ? west : south, start), false);
        line(strip.band(along, end, along ? east : north), false);
        line(strip.band(along, start, end), true);
      }
      if (trim.horizontal && rake && footprint.rectangular()) {
        final profiles = surface.sections(!along, (start + end) / 2);
        for (path in profiles) {
          for (i in 1...path.length) {
            final a = path[i - 1];
            final b = path[i];
            if (b.u <= a.u || a.z == b.z) continue;
            for (lower in [true, false]) {
              final wall = if (along)(if (lower) footprint.south() else footprint.north()) else if (lower)
                footprint.west() else footprint.east();
              final l = lower ? a.u : Math.max(a.u, wall);
              final h = lower ? Math.min(b.u, wall) : b.u;
              if (h <= l) continue;
              final slope = (b.z - a.z) / (b.u - a.u);
              final z = a.z + (l - a.u) * slope;
              final high = a.z + (h - a.u) * slope;
              final base = Math.min(z, high);
              if (2 * t > end - start) return Err("Soffit is too thick for the eave returns");
              for (at in [start, end - t]) {
                returns.push(RoofPrism(along, at, at + t,
                  [{u: l, z: base}, {u: h, z: base}, {u: slope > 0 ? h : l, z: Math.max(z, high)}]));
              }
            }
          }
        }
      }
      final panels = RoofPanels(faces);
      if (panels.area > 0) result.push(RoofTrim(s.id + ":derived:soffit", "Soffit", soffit, panels, t, returns));
    }
    return Ok(result);
  }
}
