package materia.cad.parametric.features;

import CadKit;
import materia.cad.Geometry;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;

/** 2D geometry parameters for constructing a `ProjectedCurve`. */
typedef ProjectedCurveSpec = {
  shape:String,
  x0:Float,
  y0:Float,
  ?x1:Float,
  ?y1:Float,
  ?cx:Float,
  ?cy:Float,
  ?radius:Float,
  ?clockwise:Bool
}

/** A model curve, vertex or axis as it lies in the sketch: sketch coordinates in the sketch's unit. */
class ProjectedCurve {
  /** "line", "circle", "arc", "point" or "axis". */
  public final shape:String;
  /** A line's or axis's start, an arc's start, a point's position, a circle's centre. */
  public final x0:Float;
  public final y0:Float;
  /** A line's or axis's end, an arc's end. */
  public final x1:Float;
  public final y1:Float;
  /** An arc's centre. */
  public final cx:Float;
  public final cy:Float;
  public final radius:Float;
  public final clockwise:Bool;

  public function new(spec:ProjectedCurveSpec) {
    this.shape = spec.shape;
    this.x0 = spec.x0;
    this.y0 = spec.y0;
    this.x1 = spec.x1 ?? 0.0;
    this.y1 = spec.y1 ?? 0.0;
    this.cx = spec.cx ?? 0.0;
    this.cy = spec.cy ?? 0.0;
    this.radius = spec.radius ?? 0.0;
    this.clockwise = spec.clockwise ?? false;
  }
}

/**
  Projecting model geometry onto a sketch plane, and writing it into a sketch as fixed points and entities. Lines, and
  circles and arcs whose axis is perpendicular to the plane, project to lines, circles and arcs; a tilted circle projects to an
  ellipse and a curve of any other kind is not a line or circle, so they are refused with a message that says so.
 */
class ExternalProjection {
  /** How long an axis is drawn (millimetres, each way from the origin): an axis is a construction line, not an infinite one. */
  public static inline final AXIS_LENGTH:Float = 100.0;

  /** A model edge on the sketch plane. Throws `ParametricError` for a curve that cannot be a line, circle or arc here. */
  public static function edge(edge:Shape, plane:Plane, factor:Float):ProjectedCurve {
    final kind = edge.curveKind();
    final start = local(plane, factor, edge.positionAt(0));
    final end = local(plane, factor, edge.positionAt(1));
    final middle = local(plane, factor, edge.positionAt(0.5));
    if (kind == CadKit.CurveKind.Line) {
      if (distance(start, end) < 1e-9 * Math.max(1, Math.abs(start[0]) + Math.abs(start[1])))
        throw ParametricError("the edge is perpendicular to the sketch plane, so it projects to a point: use its vertex");
      return ProjectedCurve({shape: "line", x0: start[0], y0: start[1], x1: end[0], y1: end[1]});
    }
    if (kind == CadKit.CurveKind.Circle) {
      final axis = edge.edgeAxis();
      final direction = Vector(axis.get_direction().get_x(), axis.get_direction().get_y(),
        axis.get_direction().get_z()).normalized();
      if (Math.abs(direction.dot(plane.normal)) < 1 - 1e-9)
        throw ParametricError("the circle is tilted to the sketch plane, so it projects to an ellipse (not supported yet)");
      final centre = local(plane, factor, axis.get_origin());
      final radius = axis.get_radius() / factor;
      if (distance(start, end) <= 1e-9 * radius) {
        return ProjectedCurve({
          shape: "circle",
          x0: centre[0],
          y0: centre[1],
          cx: centre[0],
          cy: centre[1],
          radius: radius
        });
      }
      // Start, middle, end turn counterclockwise exactly when the arc does.
      final turn = (middle[0] - start[0]) * (end[1] - start[1]) - (middle[1] - start[1]) * (end[0] - start[0]);
      return ProjectedCurve({
        shape: "arc",
        x0: start[0],
        y0: start[1],
        x1: end[0],
        y1: end[1],
        cx: centre[0],
        cy: centre[1],
        radius: radius,
        clockwise: !(turn > 0)
      });
    }
    throw ParametricError("only lines, circles and arcs can be projected so far");
  }

  /** All boundary loops, including holes. The callback borrows the edges only for its duration. */
  public static function withOutline<T>(face:Shape, plane:Plane, factor:Float, use:(Array<Shape>) -> T):T {
    final owned:Array<Shape> = [];
    defer {
      for (edge in owned) edge.close();
    }
    final visible:Array<Shape> = [];
    for (index in 0...face.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = face.subshape(CadKit.ShapeKind.Edge, index);
      owned.push(edge);
      if (!perpendicular(edge, plane, factor)) visible.push(edge);
    }
    if (visible.length == 0) throw ParametricError("The face has no edge that shows in the sketch plane");
    return use(visible);
  }

  /** True for a straight edge square to the plane, which projects to a point. */
  public static function perpendicular(edge:Shape, plane:Plane, factor:Float):Bool {
    if (edge.curveKind() != CadKit.CurveKind.Line)
      return false;
    final start = local(plane, factor, edge.positionAt(0));
    final end = local(plane, factor, edge.positionAt(1));
    return distance(start, end) < 1e-9 * Math.max(1, Math.abs(start[0]) + Math.abs(start[1]));
  }

  public static function vertex(vertex:Shape, plane:Plane, factor:Float):ProjectedCurve {
    final at = local(plane, factor, vertex.position());
    return ProjectedCurve({shape: "point", x0: at[0], y0: at[1]});
  }

  /** The model's origin on the sketch plane. */
  public static function origin(plane:Plane, factor:Float):ProjectedCurve {
    final at = local(plane, factor, Geometry.vec3(0, 0, 0));
    return ProjectedCurve({shape: "point", x0: at[0], y0: at[1]});
  }

  /** The model's x, y or z axis (0, 1, 2) on the sketch plane, as a line through the projected origin. */
  public static function axis(plane:Plane, factor:Float, which:Int):ProjectedCurve {
    final from = local(plane, factor, Geometry.vec3(0, 0, 0));
    final to = local(plane, factor, Geometry.vec3(which == 0 ? 1 : 0, which == 1 ? 1 : 0, which == 2 ? 1 : 0));
    final dx = to[0] - from[0];
    final dy = to[1] - from[1];
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length < 1e-9)
      throw ParametricError("that axis is perpendicular to the sketch plane, so it projects to a point");
    final reach = AXIS_LENGTH / factor;
    return ProjectedCurve({
      shape: "axis",
      x0: from[0] - dx / length * reach,
      y0: from[1] - dy / length * reach,
      x1: from[0] + dx / length * reach,
      y1: from[1] + dy / length * reach
    });
  }

  /** Adds the external's points, entity and hidden constraints to `sketch`, where `projected` puts them. */
  public static function build(external:ExternalGeometry, projected:ProjectedCurve, sketch:ConstrainedSketch):Void {
    final construction = external.mode == "reference";
    final id = external.id;
    switch external.shape {
      case "point":
        sketch.addPoint(SketchPoint(id + ".p", projected.x0, projected.y0));
      case "circle":
        sketch.addPoint(SketchPoint(id + ".c", projected.cx, projected.cy));
        sketch.addPoint(SketchPoint(id + ".r", projected.cx + projected.radius, projected.cy));
        sketch.addEntity(SketchEntity.circle(id, id + ".c", projected.radius, construction));
      case "arc":
        sketch.addPoint(SketchPoint(id + ".c", projected.cx, projected.cy));
        sketch.addPoint(SketchPoint(id + ".a", projected.x0, projected.y0));
        sketch.addPoint(SketchPoint(id + ".b", projected.x1, projected.y1));
        sketch.addEntity(SketchEntity.arc(id, id + ".c", id + ".a", id + ".b", projected.clockwise, construction));
      default:
        sketch.addPoint(SketchPoint(id + ".a", projected.x0, projected.y0));
        sketch.addPoint(SketchPoint(id + ".b", projected.x1, projected.y1));
        sketch.addEntity(SketchEntity.line(id, id + ".a", id + ".b", construction));
    }
    for (point in external.pointIds())
      sketch.addConstraint(SketchConstraint.fixed("ext." + point + ".fixed", point));
    // A circle's radius is held by a fixed point on its rim, so it needs no dimension of its own.
    if (external.shape == "circle")
      sketch.addConstraint(SketchConstraint.pointOn("ext." + id + ".on", id + ".r", id));
  }

  /** Moves the external's points (and a circle's radius, an arc's direction) in `sketch` to where `projected` puts them now. */
  public static function refresh(external:ExternalGeometry, projected:ProjectedCurve, sketch:ConstrainedSketch):Void {
    final id = external.id;
    final places:Array<Array<Float>> = switch external.shape {
      case "point": [[projected.x0, projected.y0]];
      case "circle": [[projected.cx, projected.cy], [projected.cx + projected.radius, projected.cy]];
      case "arc": [[projected.cx, projected.cy], [projected.x0, projected.y0], [projected.x1, projected.y1]];
      default: [[projected.x0, projected.y0], [projected.x1, projected.y1]];
    };
    final ids = external.pointIds();
    for (index in 0...ids.length)
      sketch.replacePoint(SketchPoint(ids[index], places[index][0], places[index][1]));
    for (entity in sketch.entities()) {
      if (entity.id != id)
        continue;
      if (entity.kind == "circle")
        sketch.replaceEntity(SketchEntity.circle(id, entity.first, projected.radius, entity.construction));
      else if (entity.kind == "arc") {
        final second = entity.second;
        final third = entity.third;
        if (second != null && third != null) {
          sketch.replaceEntity(SketchEntity.arc(id, entity.first, second, third,
            projected.clockwise, entity.construction));
        }
      }
    }
  }

  /** The point in the sketch's coordinates and unit. */
  private static function local(plane:Plane, factor:Float, world:CadKit.Vec3):Array<Float> {
    final at = plane.toLocal(Vector(world.get_x(), world.get_y(), world.get_z()));
    return [at.x / factor, at.y / factor];
  }

  private static function distance(a:Array<Float>, b:Array<Float>):Float
    return Math.sqrt((a[0] - b[0]) * (a[0] - b[0]) + (a[1] - b[1]) * (a[1] - b[1]));
}
