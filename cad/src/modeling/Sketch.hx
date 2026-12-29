package materia.cad.modeling;

import CadKit;
import materia.cad.Operation;
import materia.cad.Shape;
import materia.cad.ShapeKey;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.ir.PartFeatureSemantics.ResolvedSketchPrimitive2D;
import materia.cad.modeling.Plane as Plane;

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

  /** Regular N-gon centered at `(cx, cy)` on `plane` rotated by `angleRad` radians. */
  public static function regularPolygon(sides:Int, circumradius:Float, angleRad:Float = 0.0, cx:Float = 0.0,
      cy:Float = 0.0, ?plane:Plane):Sketch {
    Model.positive(circumradius);
    if (sides < 3) throw "regular polygon requires at least 3 sides";
    final resolvedPlane = plane ?? Plane.XY();
    final apothem = circumradius * Math.cos(Math.PI / sides);
    final pts2 = PartFeatureSemantics.polygonVertices2D(PartFeatureSemantics.ResolvedPolygon2D(cx, cy, sides,
      circumradius, apothem, angleRad));
    return polygon([for (pt in pts2) Vector(pt.x, pt.y)], resolvedPlane);
  }

  /** Analytical OCCT ellipse centered at `(cx, cy)` on `plane` with semi-axes `(rx, ry)` rotated by `angleRad`. */
  public static function ellipse(rx:Float, ry:Float, angleRad:Float = 0.0, cx:Float = 0.0, cy:Float = 0.0,
      ?plane:Plane):Sketch {
    Model.positive(rx);
    Model.positive(ry);
    final resolvedPlane = plane ?? Plane.XY();
    final wire = ellipseWire(rx, ry, angleRad, cx, cy, resolvedPlane);
    defer wire.close();
    final result = face(wire, [], resolvedPlane);
    return result;
  }

  /** Analytical OCCT wire for any `ResolvedSketchPrimitive2D` (lines, arcs, circles, or exact `Geom_Ellipse`). */
  public static function primitiveWire(prim:ResolvedSketchPrimitive2D, plane:Plane):Curve {
    return switch prim {
      case PrimRect(cx, cy, w, h, angleRad):
        final local = localFrame(plane, cx, cy, angleRad);
        final hx = w * 0.5;
        final hy = h * 0.5;
        final edges:Array<Curve> = [];
        defer {
          for (e in edges) e.close();
        }
        edges.push(Curve.named(Curve.line(local.toWorld(Vector(-hx, -hy)), local.toWorld(Vector(hx, -hy))),
          "rect.bottom"));
        edges.push(Curve.named(Curve.line(local.toWorld(Vector(hx, -hy)), local.toWorld(Vector(hx, hy))),
          "rect.right"));
        edges.push(Curve.named(Curve.line(local.toWorld(Vector(hx, hy)), local.toWorld(Vector(-hx, hy))),
          "rect.top"));
        edges.push(Curve.named(Curve.line(local.toWorld(Vector(-hx, hy)), local.toWorld(Vector(-hx, -hy))),
          "rect.left"));
        final result = Curve.wire(edges);
        result;
      case PrimRoundedRect(cx, cy, w, h, r, angleRad):
        final local = localFrame(plane, cx, cy, angleRad);
        final hx = w * 0.5;
        final hy = h * 0.5;
        final k = r * (1.0 - Math.sqrt(0.5));
        function at(x:Float, y:Float):Vector return local.toWorld(Vector(x, y));
        final edges:Array<Curve> = [];
        defer {
          for (e in edges) e.close();
        }
        edges.push(Curve.named(Curve.line(at(-hx + r, -hy), at(hx - r, -hy)), "rounded.bottom"));
        edges.push(Curve.named(Curve.arc(at(hx - r, -hy), at(hx - k, -hy + k), at(hx, -hy + r)),
          "rounded.corner-br"));
        edges.push(Curve.named(Curve.line(at(hx, -hy + r), at(hx, hy - r)), "rounded.right"));
        edges.push(Curve.named(Curve.arc(at(hx, hy - r), at(hx - k, hy - k), at(hx - r, hy)),
          "rounded.corner-tr"));
        edges.push(Curve.named(Curve.line(at(hx - r, hy), at(-hx + r, hy)), "rounded.top"));
        edges.push(Curve.named(Curve.arc(at(-hx + r, hy), at(-hx + k, hy - k), at(-hx, hy - r)),
          "rounded.corner-tl"));
        edges.push(Curve.named(Curve.line(at(-hx, hy - r), at(-hx, -hy + r)), "rounded.left"));
        edges.push(Curve.named(Curve.arc(at(-hx, -hy + r), at(-hx + k, -hy + k), at(-hx + r, -hy)),
          "rounded.corner-bl"));
        final result = Curve.wire(edges);
        result;
      case PrimCircle(cx, cy, r):
        final local = localFrame(plane, cx, cy, 0.0);
        final curve = Curve.named(Curve.circle(r, local), "circle");
        defer curve.close();
        final result = curve.asWire();
        result;
      case PrimSlot(slot):
        if (slot.isCircle || (slot.overallLength - slot.width) <= 1e-9) {
          final local = localFrame(plane, slot.cx, slot.cy, 0.0);
          final curve = Curve.named(Curve.circle(slot.width * 0.5, local), "circle");
          defer curve.close();
          final result = curve.asWire();
          result;
        } else {
          final local = localFrame(plane, slot.cx, slot.cy, slot.angleRad);
          final r = slot.width * 0.5;
          final c = (slot.overallLength - slot.width) * 0.5;
          final edges:Array<Curve> = [];
          defer {
            for (e in edges) e.close();
          }
          edges.push(Curve.named(Curve.line(local.toWorld(Vector(-c, -r)), local.toWorld(Vector(c, -r))),
            "slot.bottom"));
          edges.push(Curve.named(Curve.arc(local.toWorld(Vector(c, -r)), local.toWorld(Vector(c + r, 0)),
            local.toWorld(Vector(c, r))), "slot.right"));
          edges.push(Curve.named(Curve.line(local.toWorld(Vector(c, r)), local.toWorld(Vector(-c, r))),
            "slot.top"));
          edges.push(Curve.named(Curve.arc(local.toWorld(Vector(-c, r)), local.toWorld(Vector(-c - r, 0)),
            local.toWorld(Vector(-c, -r))), "slot.left"));
          final result = Curve.wire(edges);
          result;
        }
      case PrimPolygon(poly):
        final pts2 = PartFeatureSemantics.polygonVertices2D(poly);
        final world = [for (pt in pts2) plane.toWorld(Vector(pt.x, pt.y))];
        final result = Curve.polyline(world, true);
        result;
      case PrimEllipse(ell):
        ellipseWire(ell.rx, ell.ry, ell.angleRad, ell.cx, ell.cy, plane);
    };
  }

  /** Analytical OCCT planar face from an outer `ResolvedSketchPrimitive2D` and optional inner cutouts. */
  public static function fromPrimitive(outer:ResolvedSketchPrimitive2D,
      ?cutouts:Array<ResolvedSketchPrimitive2D>, ?plane:Plane):Sketch {
    final resolvedPlane = plane ?? Plane.XY();
    final outerWire = primitiveWire(outer, resolvedPlane);
    final holeWires:Array<Curve> = [];
    defer {
      outerWire.close();
      for (h in holeWires) h.close();
    }
    if (cutouts != null) {
      for (cut in cutouts) holeWires.push(primitiveWire(cut, resolvedPlane));
    }
    final result = face(outerWire, holeWires, resolvedPlane);
    return result;
  }

  static function localFrame(plane:Plane, cx:Float, cy:Float, angleRad:Float):Plane {
    if (Math.abs(cx) <= 1e-12 && Math.abs(cy) <= 1e-12 && Math.abs(angleRad) <= 1e-12) return plane;
    final origin = plane.toWorld(Vector(cx, cy, 0.0));
    final cosA = Math.cos(angleRad);
    final sinA = Math.sin(angleRad);
    final xDir = plane.xDirection.scale(cosA).add(plane.yDirection.scale(sinA)).normalized();
    return Plane(origin, xDir, plane.normal);
  }

  static function ellipseWire(rx:Float, ry:Float, angleRad:Float, cx:Float, cy:Float, plane:Plane):Curve {
    if (Math.abs(rx - ry) <= 1e-12) {
      final local = localFrame(plane, cx, cy, angleRad);
      final curve = Curve.named(Curve.circle(rx, local), "ellipse");
      defer curve.close();
      final result = curve.asWire();
      return result;
    }
    final useYMajor = ry > rx;
    final effAngle = useYMajor ? (angleRad + Math.PI * 0.5) : angleRad;
    final major = useYMajor ? ry : rx;
    final minor = useYMajor ? rx : ry;
    final local = localFrame(plane, cx, cy, effAngle);
    final curve = Curve.named(Curve.ellipse(local, local.xDirection, major, minor, true), "ellipse");
    defer curve.close();
    final result = curve.asWire();
    return result;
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
