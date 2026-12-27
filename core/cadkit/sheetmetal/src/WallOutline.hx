package cadkit.sheetmetal;

import drawingkit.dxf.Segment;

import materia.sheetmetal.BoundaryOrigin;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;

/** Exact loops with authored segment order: outer CCW, holes CW. No implicit reversal renames edges. */
class WallOutline {
  final boundaries:Array<Array<Segment>>;
  final segmentIds:Array<Array<String>>;
  final boundaryOrigins:Array<Array<BoundaryOrigin>>;

  public function new(outer:Array<Segment>,
      ?holes:Array<Array<Segment>>,
      ?identities:Array<Array<String>>,
      ?origins:Array<Array<BoundaryOrigin>>) {
    boundaries = [outer.copy()];
    if (holes != null) {
      for (hole in holes) boundaries.push(hole.copy());
    }
    if (identities != null
      && identities.length != boundaries.length) {
      throw new SheetDiagnosis("sheet.invalid-outline-identity",
        "Segment identities must cover every loop");
    }
    if (origins != null
      && origins.length != boundaries.length) {
      throw new SheetDiagnosis("sheet.invalid-boundary-origin",
        "Boundary origins must cover every loop");
    }
    segmentIds = [];
    boundaryOrigins = [];
    var seen:Map<String, Bool> = new Map();
    for (i in 0...boundaries.length) {
      var ids = identities == null ? [for (j in 0...boundaries[i].length) i + ":" + j] : identities[i].copy();
      if (ids.length != boundaries[i].length) {
        throw new SheetDiagnosis("sheet.invalid-outline-identity",
          "Segment identities must cover every segment");
      }
      for (id in ids) {
        if (id == null || id == "" || seen.exists(id)) {
          throw new SheetDiagnosis("sheet.invalid-outline-identity",
            "Segment identities must be nonempty and unique",
            [id]);
        }
        seen.set(id, true);
      }
      segmentIds.push(ids);
      var roles:Array<BoundaryOrigin> = origins == null ? [for (_ in boundaries[i]) Authored] : origins[i].copy();
      if (roles.length != boundaries[i].length) {
        throw new SheetDiagnosis("sheet.invalid-boundary-origin",
          "Boundary origins must cover every segment");
      }
      for (role in roles) {
        switch (role) {
          case Cut(owner), Relief(owner):
            if (owner == null || owner == "") {
              throw new SheetDiagnosis("sheet.invalid-boundary-origin",
                "Cut and relief boundaries need an authored owner");
            }
          case Authored:
            {}
        }
      }
      boundaryOrigins.push(roles);
    }
    for (i in 0...boundaries.length) {
      var loop = boundaries[i];
      if (loop.length == 0) throw new SheetDiagnosis("sheet.invalid-outline", "An outline loop cannot be empty");
      var area = 0.0;
      for (j in 0...loop.length) {
        if (loop[j].end.distanceTo(loop[(j + 1) % loop.length].start) > 1e-8) {
          throw new SheetDiagnosis("sheet.invalid-outline",
            "Outline segments must join in authored order");
        }
        area += loop[j].area();
      }
      if ((i == 0 && area <= 1e-12) || (i > 0 && area >= -1e-12)) {
        throw new SheetDiagnosis("sheet.invalid-outline",
          "Outer loops must be CCW and holes CW, with nonzero area");
      }
    }
    if (area() <= 1e-12) throw new SheetDiagnosis("sheet.invalid-outline", "Holes cannot consume the entire wall");
    OutlineGeometry.validate(boundaries);
  }
  public static function rectangle(width:Float, height:Float):WallOutline {
    if (!Math.isFinite(width) || !Math.isFinite(height) || width <= 0
      || height <= 0) {
      throw new SheetDiagnosis("sheet.invalid-outline",
        "Rectangle dimensions must be finite and positive");
    }
    return polygon([new Vec2(0, 0), new Vec2(width, 0), new Vec2(width, height), new Vec2(0, height)]);
  }
  public static function polygon(points:Array<Vec2>):WallOutline {
    var edges:Array<Segment> = [];
    for (i in 0...points.length) edges.push(Segment.line(points[i], points[(i + 1) % points.length]));
    return new WallOutline(edges);
  }
  public function loops():Array<Array<Segment>> {
    return [for (loop in boundaries) loop.copy()];
  }
  public function segment(loop:Int, index:Int):Segment {
    if (loop < 0
      || loop >= boundaries.length || index < 0
      || index >= boundaries[loop].length) {
      throw new SheetDiagnosis("sheet.bend-edge-mismatch",
        "The referenced wall segment does not exist");
    }
    return boundaries[loop][index];
  }
  /** Authored identity for naming; it need not equal the segment's current contour index. */
  public function identity(loop:Int, index:Int):String {
    segment(loop, index);
    return segmentIds[loop][index];
  }
  public function identities():Array<Array<String>> {
    return [for (ids in segmentIds) ids.copy()];
  }
  /** Typed purpose survives splitting, contour mapping and naming independently. */
  public function origin(loop:Int, index:Int):BoundaryOrigin {
    segment(loop, index);
    return boundaryOrigins[loop][index];
  }
  public function origins():Array<Array<BoundaryOrigin>> {
    return [for (roles in boundaryOrigins) roles.copy()];
  }
  /** Material membership away from the boundary, accounting for every authored hole. */
  public function contains(point:Vec2):Bool {
    if (!OutlineGeometry.contains(boundaries[0], point)) return false;
    for (i in 1...boundaries.length) {
      if (OutlineGeometry.contains(boundaries[i], point)) return false;
    }
    return true;
  }
  public function area():Float {
    var result = 0.0;
    for (loop in boundaries) {
      for (segment in loop) result += segment.area();
    }
    return result;
  }
  public function withHole(hole:Array<Segment>):WallOutline {
    var holes = [for (i in 1...boundaries.length) boundaries[i]];
    holes.push(hole);
    var ids = identities();
    ids.push([for (j in 0...hole.length) boundaries.length + ":" + j]);
    var roles = origins();
    roles.push([for (_ in hole) Authored]);
    return new WallOutline(boundaries[0], holes, ids, roles);
  }
}
