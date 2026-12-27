package cadkit.sheetmetal;

import CadKit;
import cadkit.Shape;
import cadkit.modeling.Vector;
import materialkit.sheetmetal.SheetDiagnosis;

/**
 * One wall boundary segment by permanent graph identity: the wall id and the segment's authored
 * identity, which survive contour edits that renumber loops (SM-D5). Flanges, hems and corners
 * store these; a picked native face is turned into one once, at pick time (`fromFace`).
 */
class SheetEdgeReference {
  public final wall:Int;
  public final identity:String;

  public function new(wall:Int, identity:String) {
    if (wall <= 0 || identity == null || identity == "") {
      throw new SheetDiagnosis("sheet.edge-selection",
        "An edge reference needs a wall and an authored segment identity");
    }
    this.wall = wall;
    this.identity = identity;
  }

  /** The segment's current loop and index on its wall. */
  public function resolve(sheet:Sheet):WallEdge {
    var names = sheet.wall(wall).outline.identities();
    for (i in 0...names.length) {
      for (j in 0...names[i].length) {
        if (names[i][j] == identity) return new WallEdge(j, i);
      }
    }
    throw new SheetDiagnosis("sheet.edge-selection", "An earlier graph edit removed the selected edge",
      ["wall:" + wall, identity]);
  }

  public function key():String return wall + ":" + identity;

  /**
   * The straight wall-side face `face` lies on, from the folded graph's exact geometry: the face's
   * plane must be that side's plane, and its centre must lie inside the side's segment-by-thickness
   * rectangle. Exactly one side must contain it. Native names stay opaque.
   */
  public static function fromFace(sheet:Sheet, face:Shape):SheetEdgeReference {
    if (face.kind() != CadKit.ShapeKind.Face || face.surfaceKind() != CadKit.SurfaceKind.Plane)
      throw new SheetDiagnosis("sheet.edge-selection", "Selection requires a straight wall-side face");
    var c = face.center(), n = face.faceNormal();
    var center = new Vector(c.get_x(), c.get_y(), c.get_z()),
      normal = new Vector(n.get_x(), n.get_y(), n.get_z()).normalized();
    var evaluated = sheet.evaluate(sheet.folded()), thickness = sheet.thickness(), tolerance = 1e-6;
    var found:Array<SheetEdgeReference> = [];
    for (wall in sheet.walls()) {
      var placement = evaluated.wall(wall.id), loops = wall.outline.loops();
      var depthAxis = placement.direction(Vector.Z());
      for (loop in 0...loops.length) {
        for (index in 0...loops[loop].length) {
          var segment = loops[loop][index];
          if (!segment.isLine()) continue;
          var length = segment.length();
          var tangent = placement.direction(new Vector(segment.end.x - segment.start.x,
            segment.end.y - segment.start.y, 0).normalized());
          var outward = placement.direction(new Vector(segment.end.y - segment.start.y,
            segment.start.x - segment.end.x, 0).normalized());
          if (normal.dot(outward) < 1 - 1e-9) continue;
          var offset = center.subtract(placement.plane.toWorld(new Vector(segment.start.x, segment.start.y, 0)));
          var along = offset.dot(tangent), depth = offset.dot(depthAxis);
          if (Math.abs(offset.dot(outward)) <= tolerance && along >= -tolerance && along <= length + tolerance
            && depth <= tolerance && depth >= -thickness - tolerance) {
            found.push(new SheetEdgeReference(wall.id, wall.outline.identity(loop, index)));
          }
        }
      }
    }
    if (found.length != 1) {
      throw new SheetDiagnosis("sheet.edge-selection", "The picked face lies on " + found.length
        + " straight wall sides; a selection needs exactly one");
    }
    return found[0];
  }
}
