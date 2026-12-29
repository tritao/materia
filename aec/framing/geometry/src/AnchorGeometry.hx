package materia.framing.geometry;

import materia.bim.core.Slab;
import materia.cad.modeling.Part;
import materia.framing.BaseAnchor;
import materia.framing.ConnectionPattern.Rivet;

/** Local origin is the top of the supporting panel. */
class AnchorGeometry {
  public static function hardware(a:BaseAnchor):Part {
    if (!a.concrete()) return CassetteGeometry.rivet(Rivet(a.id, 0, 0, 0, 0, 1, a.upper, a.lower));
    return bolt(a.upper, 0);
  }

  public static function bearing(a:materia.framing.FrameBearing):Part {
    if (a.beam()) return bolt(a.gauge, 0);
    if (!a.hanger()) return CassetteGeometry.rivet(Rivet(a.id, 0, 0, 0, 0, 1, a.gauge, a.other));
    final hi = a.drop + a.other;
    final lo = -a.gauge;
    final rod = Part.cylinderSpan(a.diameter() / 2, lo - 12, hi + 12);
    defer rod.close();
    final lower = Part.cylinderSpan(12, lo - 2, lo);
    defer lower.close();
    final upper = Part.cylinderSpan(12, hi, hi + 2);
    defer upper.close();
    final nut = Part.cylinderSpan(9, lo - 10, lo - 2);
    defer nut.close();
    final cap = Part.cylinderSpan(9, hi + 2, hi + 10);
    defer cap.close();
    return Part.fuseAll([rod, lower, upper, nut, cap]);
  }

  public static function drilledBeam(b:materia.bim.core.Beam, anchors:Array<materia.framing.FrameBearing>):Part
    return drilledBox(b.sizeX(), b.sizeY(), b.spec.depth, [for (a in anchors) {x: a.x - b.left, y: a.y - b.south}]);

  public static function floorBolt(a:materia.framing.FloorAnchor):Part return bolt(a.gauge, a.gap);

  static function bolt(gauge:Float, gap:Float):Part {
    final shaft = Part.cylinderSpan(BaseAnchor.shaft / 2, -BaseAnchor.embed - gap, gauge);
    defer shaft.close();
    final washer = Part.cylinderSpan(12, gauge, gauge + 2);
    defer washer.close();
    final head = Part.cylinderSpan(9, gauge + 2, gauge + 10);
    defer head.close();
    if (gap == 0) return Part.fuseAll([shaft, washer, head]);
    final spacer = Part.cylinderSpan(15, -gap, 0);
    defer spacer.close();
    return Part.fuseAll([shaft, washer, head, spacer]);
  }

  /** Bottom corner origin, matching the IFC slab placement. */
  public static function drilled(panel:Slab, anchors:Array<BaseAnchor>):Part {
    final p = panel.part;
    return foundation(panel, panel.thickness, [for (a in anchors) {x: a.x - p.x, y: a.y - p.y}]);
  }

  /** The BIM foundation origin is (0,0,bottom). Fuse the courses before
      drilling so a bore can cross a band seam or enter a raft downstand. */
  public static function drilledSupport(s:materia.framing.FoundationSupport, anchors:Array<BaseAnchor>):Part {
    final courses:Array<Part>= [];
    defer close(courses);
    var volume = 0.0;
    for (box in s.boxes) {
      if (box.path != null) throw Exception("Unsupported polygon anchor course");
      final block = Part.box(box.east - box.west, box.north - box.south, box.top - box.bottom, Min, Min, Min);
      defer block.close();
      courses.push(block.translated(materia.cad.modeling.Vector(box.west, box.south, box.bottom - s.bottom)));
      volume += box.volume();
    }
    final stock = Part.fuseAll(courses);
    defer stock.close();
    final tools:Array<Part>= [];
    defer close(tools);
    final z = s.top - s.bottom;
    for (a in anchors) {
      if (a.supportId != s.id || !s.covers(a.x, a.y)) throw Exception('Invalid concrete support for ${a.id}');
      tools.push(Part.cylinderSpan(BaseAnchor.bit / 2, z - BaseAnchor.drillDepth, z + 1, a.x, a.y));
    }
    final cut = stock.subtractAll(tools);
    defer cut.close();
    final net = cut.refined();
    final expected = volume - tools.length * Math.PI * BaseAnchor.bit * BaseAnchor.bit / 4 * BaseAnchor.drillDepth;
    if (!Math.isFinite(net.volume()) || Math.abs(net.volume() - expected) > 0.01) {
      net.close();
      throw Exception("Incomplete or overlapping foundation bores");
    }
    return net;
  }

  public static function floorBase(floor:materia.framing.ResolvedFraming.ResolvedFloorFraming):Part
    return foundation(floor.panel, floor.panel.floorFoundation, [for (a in floor.foundations) {x: a.x, y: a.y}]);

  static function foundation(panel:Slab, depth:Int, holes:Array<{x:Float, y:Float}>):Part {
    final p = panel.part;
    return drilledBox(p.width, p.depth, depth, holes);
  }

  static function drilledBox(width:Float, height:Float, depth:Int, holes:Array<{x:Float, y:Float}>):Part {
    final slab = Part.box(width, height, depth, Min, Min, Min);
    defer slab.close();
    final tools:Array<Part> = [];
    defer close(tools);
    for (a in holes) {
      tools.push(Part.cylinderSpan(BaseAnchor.bit / 2, depth - BaseAnchor.drillDepth, depth + 1, a.x,
        a.y));
    }
    final cut = slab.subtractAll(tools);
    defer cut.close();
    return cut.refined();
  }

  static function close(tools:Array<Part>):Void for (tool in tools) tool.close();
}
