package cadkit.parametric.features;

import CadKit;
import cadkit.Geometry;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;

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

  public function new(shape:String, x0:Float, y0:Float, x1:Float = 0, y1:Float = 0, cx:Float = 0, cy:Float = 0,
      radius:Float = 0, clockwise:Bool = false) {
    this.shape = shape;
    this.x0 = x0;
    this.y0 = y0;
    this.x1 = x1;
    this.y1 = y1;
    this.cx = cx;
    this.cy = cy;
    this.radius = radius;
    this.clockwise = clockwise;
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
    var kind = edge.curveKind();
    var start = local(plane, factor, edge.positionAt(0)),
      end = local(plane, factor, edge.positionAt(1)),
      middle = local(plane, factor, edge.positionAt(0.5));
    if (kind == CadKit.CurveKind.Line) {
      if (distance(start, end) < 1e-9 * Math.max(1, Math.abs(start[0]) + Math.abs(start[1])))
        throw new ParametricError("the edge is perpendicular to the sketch plane, so it projects to a point: use its vertex");
      return new ProjectedCurve("line", start[0], start[1], end[0], end[1]);
    }
    if (kind == CadKit.CurveKind.Circle) {
      var axis = edge.edgeAxis();
      var direction = new Vector(axis.get_direction().get_x(), axis.get_direction().get_y(),
        axis.get_direction().get_z()).normalized();
      if (Math.abs(direction.dot(plane.normal)) < 1 - 1e-9)
        throw new ParametricError("the circle is tilted to the sketch plane, so it projects to an ellipse (not supported yet)");
      var centre = local(plane, factor, axis.get_origin());
      var radius = axis.get_radius() / factor;
      if (distance(start, end) <= 1e-9 * radius)
        return new ProjectedCurve("circle", centre[0], centre[1], 0, 0, centre[0], centre[1], radius);
      // Start, middle, end turn counterclockwise exactly when the arc does.
      var turn = (middle[0] - start[0]) * (end[1] - start[1]) - (middle[1] - start[1]) * (end[0] - start[0]);
      return new ProjectedCurve("arc", start[0], start[1], end[0], end[1], centre[0], centre[1], radius, !(turn > 0));
    }
    throw new ParametricError("only lines, circles and arcs can be projected so far");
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
    if (visible.length == 0) throw new ParametricError("The face has no edge that shows in the sketch plane");
    return use(visible);
  }

  /** True for a straight edge square to the plane, which projects to a point. */
  public static function perpendicular(edge:Shape, plane:Plane, factor:Float):Bool {
    if (edge.curveKind() != CadKit.CurveKind.Line)
      return false;
    var start = local(plane, factor, edge.positionAt(0)), end = local(plane, factor, edge.positionAt(1));
    return distance(start, end) < 1e-9 * Math.max(1, Math.abs(start[0]) + Math.abs(start[1]));
  }

  public static function vertex(vertex:Shape, plane:Plane, factor:Float):ProjectedCurve {
    var at = local(plane, factor, vertex.position());
    return new ProjectedCurve("point", at[0], at[1]);
  }

  /** The model's origin on the sketch plane. */
  public static function origin(plane:Plane, factor:Float):ProjectedCurve {
    var at = local(plane, factor, Geometry.vec3(0, 0, 0));
    return new ProjectedCurve("point", at[0], at[1]);
  }

  /** The model's x, y or z axis (0, 1, 2) on the sketch plane, as a line through the projected origin. */
  public static function axis(plane:Plane, factor:Float, which:Int):ProjectedCurve {
    var from = local(plane, factor, Geometry.vec3(0, 0, 0));
    var to = local(plane, factor, Geometry.vec3(which == 0 ? 1 : 0, which == 1 ? 1 : 0, which == 2 ? 1 : 0));
    var dx = to[0] - from[0], dy = to[1] - from[1], length = Math.sqrt(dx * dx + dy * dy);
    if (length < 1e-9)
      throw new ParametricError("that axis is perpendicular to the sketch plane, so it projects to a point");
    var reach = AXIS_LENGTH / factor;
    return new ProjectedCurve("axis", from[0] - dx / length * reach, from[1] - dy / length * reach,
      from[0] + dx / length * reach, from[1] + dy / length * reach);
  }

  /** Adds the external's points, entity and hidden constraints to `sketch`, where `projected` puts them. */
  public static function build(external:ExternalGeometry, projected:ProjectedCurve, sketch:ConstrainedSketch):Void {
    var construction = external.mode == "reference";
    var id = external.id;
    switch external.shape {
      case "point":
        sketch.addPoint(new SketchPoint(id + ".p", projected.x0, projected.y0));
      case "circle":
        sketch.addPoint(new SketchPoint(id + ".c", projected.cx, projected.cy));
        sketch.addPoint(new SketchPoint(id + ".r", projected.cx + projected.radius, projected.cy));
        sketch.addEntity(SketchEntity.circle(id, id + ".c", projected.radius, construction));
      case "arc":
        sketch.addPoint(new SketchPoint(id + ".c", projected.cx, projected.cy));
        sketch.addPoint(new SketchPoint(id + ".a", projected.x0, projected.y0));
        sketch.addPoint(new SketchPoint(id + ".b", projected.x1, projected.y1));
        sketch.addEntity(SketchEntity.arc(id, id + ".c", id + ".a", id + ".b", projected.clockwise, construction));
      default:
        sketch.addPoint(new SketchPoint(id + ".a", projected.x0, projected.y0));
        sketch.addPoint(new SketchPoint(id + ".b", projected.x1, projected.y1));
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
    var id = external.id;
    var places:Array<Array<Float>> = switch external.shape {
      case "point": [[projected.x0, projected.y0]];
      case "circle": [[projected.cx, projected.cy], [projected.cx + projected.radius, projected.cy]];
      case "arc": [[projected.cx, projected.cy], [projected.x0, projected.y0], [projected.x1, projected.y1]];
      default: [[projected.x0, projected.y0], [projected.x1, projected.y1]];
    };
    var ids = external.pointIds();
    for (index in 0...ids.length)
      sketch.replacePoint(new SketchPoint(ids[index], places[index][0], places[index][1]));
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
    var at = plane.toLocal(new Vector(world.get_x(), world.get_y(), world.get_z()));
    return [at.x / factor, at.y / factor];
  }

  private static function distance(a:Array<Float>, b:Array<Float>):Float
    return Math.sqrt((a[0] - b[0]) * (a[0] - b[0]) + (a[1] - b[1]) * (a[1] - b[1]));
}
