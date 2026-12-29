package materia.machine.pressbrake;

import materia.cad.modeling.Curve;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import std.collections.ReadonlyArray;

/** One tooling section extruded along the bed's X axis, with the same section for collision pieces. */
class ToolProfilePrism {

  public function new(public final section:ToolProfilePolygon, public final start:Float, public final end:Float) {
    if (section == null) throw "Tool profile prism needs a section";
    if (!Math.isFinite(start)
      || !Math.isFinite(end) || !(end > start)) {
      throw "Tool profile prism needs a finite positive bed interval";
    }
  }

  /** A new owned solid; the caller closes it. */
  public function geometry():Part return extrude(section.points());

  /** New owned convex solids whose union is the section extrusion; the caller closes them. */
  public function convexGeometry():Array<Part> {
    final result:Array<Part> = [];
    try {
      for (piece in section.convexPieces()) result.push(extrude(piece));
      return result;
    } catch (error:Exception) {
      for (part in result) part.close();
      throw error;
    }
  }

  function extrude(points:ReadonlyArray<ToolProfilePoint>):Part {
    final plane = Plane.YZ().offset(start);
    final edges:Array<Curve> = [];
    var wire:Null<Curve> = null;
    var sketch:Null<Sketch> = null;
    try {
      for (i in 0...points.length) {
        final next = points[(i + 1) % points.length];
        edges.push(Curve.named(Curve.line(plane.toWorld(Vector(points[i].y, points[i].z)),
          plane.toWorld(Vector(next.y, next.z))),
          'tool-section.edge.$i'));
      }
      wire = Curve.wire(edges);
      sketch = Sketch.named(Sketch.face(wire, [], plane), "tool-section");
      final part = sketch.extrude(end - start);
      sketch.close();
      wire.close();
      for (edge in edges) edge.close();
      return part;
    } catch (error:Exception) {
      sketch?.close();
      wire?.close();
      for (edge in edges) edge.close();
      throw error;
    }
  }
}
