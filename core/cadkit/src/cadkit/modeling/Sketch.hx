package cadkit.modeling;

import CadKit;
import cadkit.Operation;
import cadkit.Shape;
import cadkit.ShapeKey;
import cadkit.modeling.Plane as Plane;

/** Planar faces with a workplane, including disconnected regions and holes. */
class Sketch extends Model {

  public function new(shape:Shape, public final plane:Plane, operation:Null<Operation> = null) {
    super(shape, operation);
    try {
      final count = shape.subshapeCount(CadKit.ShapeKind.Face);
      if (count == 0 && !isEmpty()) throw "sketch requires planar faces";
      if (shape.subshapeCount(CadKit.ShapeKind.Solid) > 0) throw "sketch cannot contain solids";
      for (i in 0...count) {
        final face = shape.subshape(CadKit.ShapeKind.Face, i);
        defer face.close();
        if (face.surfaceKind() != CadKit.SurfaceKind.Plane
          || Math.abs(Math.abs(Vector.fromNative(face.faceNormal()).dot(plane.normal)) - 1) > 1e-10
          || Math.abs(Vector.fromNative(face.center()).subtract(plane.origin).dot(plane.normal))
          > 1e-7) {
          throw "sketch faces must lie on its workplane";
        }
      }
    } catch (error:Exception) {
      close();
      throw error;
    }
  }

  /** `sketch`, a single face, with that face named `id` (a sketch region). Takes ownership of `sketch`. */
  public static function named(sketch:Sketch, id:String):Sketch {
    defer sketch.close();
    final result = Sketch(sketch.shape.withElementNames(CadKit.ShapeKind.Face, [id]), sketch.plane);
    return result;
  }

  public static function face(outer:Curve, ?holes:Array<Curve>, ?plane:Plane):Sketch {
    if (holes == null) holes = [];
    if (plane == null) plane = Plane.XY();
    final wires:Array<Curve> = [];
    defer {
      for (wire in wires) wire.close();
    }
    final boundary = outer.asWire();
    wires.push(boundary);
    final holeShapes:Array<Shape> = [];
    for (hole in holes) {
      final wire = hole.asWire();
      wires.push(wire);
      holeShapes.push(wire.shape);
    }
    final faceShape = Shape.fromOwnedHandle(CadKit.planarFaceChecked(boundary.shape.borrowHandle(),
      Model.refs(holeShapes)));
    // The face is a function of its boundary wire and its hole wires; the plane only validates it.
    final faceKey = ShapeKey.op("planar-face", "", [boundary.shape].concat(holeShapes));
    faceShape.key = faceKey;
    faceShape.gap = faceKey == null ? ShapeKey.gapOf("planar-face", [boundary.shape].concat(holeShapes)) : null;
    final result = Sketch(faceShape, plane);
    return result;
  }

  public static function polygon(points:Array<Vector>, ?plane:Plane):Sketch {
    if (plane == null) plane = Plane.XY();
    final world:Array<Vector> = [];
    for (point in points) {
      if (Math.abs(point.z) > 1e-10) throw "sketch polygon points must lie in local XY";
      world.push(plane.toWorld(point));
    }
    final wire = Curve.polyline(world, true);
    defer wire.close();
    final result = face(wire, [], plane);
    return result;
  }

  public static function rectangle(width:Float,
      height:Float,
      ?plane:Plane,
      alignX:Align = Center,
      alignY:Align = Center):Sketch {
    Model.positive(width);
    Model.positive(height);
    final x = Model.alignment(width, alignX);
    final y = Model.alignment(height, alignY);
    return polygon([
      Vector(x, y),
      Vector(x + width, y),
      Vector(x + width, y + height),
      Vector(x, y + height)
    ],
      plane);
  }

  /** Rectangle centred on the origin with four equal corner arcs; the radius must be below half the smaller side. */
  public static function roundedRectangle(width:Float, height:Float, radius:Float, ?plane:Plane):Sketch {
    Model.positive(width);
    Model.positive(height);
    Model.positive(radius);
    if (radius * 2 >= Math.min(width, height)) throw "rounded rectangle radius must be below half its smaller side";
    final resolvedPlane = plane ?? Plane.XY();
    final hx = width / 2;
    final hy = height / 2;
    final k = radius * (1 - Math.sqrt(0.5));
    function at(x:Float, y:Float):Vector return resolvedPlane.toWorld(Vector(x, y));
    final edges:Array<Curve> = [];
    try {
      edges.push(Curve.named(Curve.line(at(-hx + radius, -hy), at(hx - radius, -hy)), "rounded.bottom"));
      edges.push(Curve.named(Curve.arc(at(hx - radius, -hy), at(hx - k, -hy + k), at(hx, -hy + radius)),
        "rounded.corner-br"));
      edges.push(Curve.named(Curve.line(at(hx, -hy + radius), at(hx, hy - radius)), "rounded.right"));
      edges.push(Curve.named(Curve.arc(at(hx, hy - radius), at(hx - k, hy - k), at(hx - radius, hy)),
        "rounded.corner-tr"));
      edges.push(Curve.named(Curve.line(at(hx - radius, hy), at(-hx + radius, hy)), "rounded.top"));
      edges.push(Curve.named(Curve.arc(at(-hx + radius, hy), at(-hx + k, hy - k), at(-hx, hy - radius)),
        "rounded.corner-tl"));
      edges.push(Curve.named(Curve.line(at(-hx, hy - radius), at(-hx, -hy + radius)), "rounded.left"));
      edges.push(Curve.named(Curve.arc(at(-hx, -hy + radius), at(-hx + k, -hy + k), at(-hx + radius, -hy)),
        "rounded.corner-bl"));
      final wire = Curve.wire(edges);
      try {
        final result = face(wire, [], resolvedPlane);
        wire.close();
        for (edge in edges) edge.close();
        return result;
      } catch (error:Exception) {
        wire.close();
        throw error;
      }
    } catch (error:Exception) {
      for (edge in edges) edge.close();
      throw error;
    }
  }

  public static function circle(radius:Float, ?plane:Plane):Sketch {
    if (plane == null) plane = Plane.XY();
    final curve = Curve.named(Curve.circle(radius, plane), "circle");
    defer curve.close();
    final result = face(curve, [], plane);
    return result;
  }

  /** Horizontal capsule, length includes the round ends. */
  public static function slot(length:Float, width:Float, ?plane:Plane):Sketch {
    Model.positive(width);
    Model.positive(length);
    if (length < width) throw "slot length must be at least its width";
    if (length == width) return circle(width / 2, plane);
    if (plane == null) plane = Plane.XY();
    final r = width / 2;
    final c = (length - width) / 2;
    final edges:Array<Curve> = [];
    var wire:Null<Curve> = null;
    try {
      edges.push(Curve.named(Curve.line(plane.toWorld(Vector(-c, -r)), plane.toWorld(Vector(c, -r))),
        "slot.bottom"));
      edges.push(Curve.named(Curve.arc(plane.toWorld(Vector(c, -r)),
        plane.toWorld(Vector(c + r, 0)),
        plane.toWorld(Vector(c, r))),
        "slot.right"));
      edges.push(Curve.named(Curve.line(plane.toWorld(Vector(c,
        r)), plane.toWorld(Vector(-c, r))), "slot.top"));
      edges.push(Curve.named(Curve.arc(plane.toWorld(Vector(-c, r)),
        plane.toWorld(Vector(-c - r, 0)),
        plane.toWorld(Vector(-c, -r))),
        "slot.left"));
      wire = Curve.wire(edges);
      final result = face(wire, [], plane);
      wire.close();
      for (edge in edges) edge.close();
      return result;
    } catch (error:Exception) {
      wire?.close();
      for (edge in edges) edge.close();
      throw error;
    }
  }

  public function placed(location:Location):Sketch {
    final world = location.compose(plane.location()).plane;
    final op = location.applyOperation(shape);
    try {
      return Sketch(op.resultShape(), world, op);
    } catch (error:Exception) {
      op.close();
      throw error;
    }
  }

  public function combine(other:Sketch, mode:Mode = Add):Sketch {
    if (Math.abs(Math.abs(plane.normal.dot(other.plane.normal)) - 1) > 1e-10
      || Math.abs(other.plane.origin.subtract(plane.origin).dot(plane.normal))
      > 1e-7) {
      throw "sketches must be coplanar";
    }
    final op = switch (mode) {
      case Add:
        shape.fuseOperation(other.shape);
      case Subtract:
        shape.cutOperation(other.shape);
      case Intersect:
        shape.commonOperation(other.shape);
    };
    try {
      return Sketch(op.resultShape(), plane, op);
    } catch (error:Exception) {
      op.close();
      throw error;
    }
  }

  public function extrude(amount:Float):Part {
    return Part.fromOperation(shape.extrudeOperation(plane.normal.scale(amount).native()));
  }

  public function revolve(axis:Axis, angle:Float = 6.283185307179586):Part {
    return Part.fromOperation(shape.revolveOperation(axis.origin.native(), axis.direction.native(), angle));
  }

  public function sweep(path:Curve):Part {
    final wire = path.asWire();
    defer wire.close();
    final result = Part.fromOperation(Operation(CadKit.sweepOperationChecked(shape.borrowHandle(),
      wire.shape.borrowHandle()), null, null, "sweep"));
    return result;
  }
}
