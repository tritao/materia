package cadkit.modeling;

import CadKit;
import cadkit.Operation;
import cadkit.Shape;
import cadkit.ShapeKey;
import cadkit.modeling.Plane;

class Curve extends Model {
  public function new(shape:Shape, operation:Null<Operation> = null) {
    super(shape, operation);
    try {
      if (shape.subshapeCount(CadKit.ShapeKind.Face) > 0
        || (!isEmpty() && shape.subshapeCount(CadKit.ShapeKind.Edge) == 0)) throw "curve requires edges or wires";
    } catch (error:Exception) {
      close();
      throw error;
    }
  }

  public static function fromOperation(operation:Operation):Curve {
    try {
      return new Curve(operation.resultShape(), operation);
    } catch (error:Exception) {
      operation.close();
      throw error;
    }
  }

  /**
		`curve`, a single edge, with that edge named `id` (a sketch entity, a template role), so the faces swept from it
		are named after it (plans/TOPOLOGICAL_NAMING.md). Takes ownership of `curve`.
	**/
  public static function named(curve:Curve, id:String):Curve {
    try {
      var result = new Curve(curve.shape.withElementNames(CadKit.ShapeKind.Edge, [id]));
      curve.close();
      return result;
    } catch (error:Exception) {
      curve.close();
      throw error;
    }
  }

  static function vec(v:Vector):String return ShapeKey.number(v.x)
    + "," + ShapeKey.number(v.y) + "," + ShapeKey.number(v.z);

  static function leaf(shape:Shape, name:String, params:String):Shape {
    shape.key = ShapeKey.leaf("curve-" + name, params);
    shape.gap = null;
    return shape;
  }

  public static function line(start:Vector, end:Vector):Curve {
    return new Curve(leaf(Shape.fromOwnedHandle(CadKit.lineChecked(start.native(), end.native())),
      "line",
      vec(start) + "|" + vec(end)));
  }

  public static function arc(start:Vector, middle:Vector, end:Vector):Curve {
    return new Curve(leaf(Shape.fromOwnedHandle(CadKit.arcChecked(start.native(), middle.native(), end.native())),
      "arc",
      vec(start) + "|" + vec(middle) + "|" + vec(end)));
  }

  public static function circle(radius:Float, ?plane:Plane):Curve {
    if (plane == null) plane = Plane.XY();
    return new Curve(leaf(Shape.fromOwnedHandle(CadKit.circleChecked(plane.origin.native(), plane.normal.native(),
      radius)),
      "circle",
      vec(plane.origin) + "|" + vec(plane.normal) + "|" + ShapeKey.number(radius)));
  }

  /**
   * An ellipse about the plane's origin, with its major semi-axis `major` along `majorDirection` (in the plane) and the minor one `minor`; or, unless
   * `full`, the part of it from eccentric angle `start` to `end` counterclockwise (seen against the plane's normal).
   */
  public static function ellipse(plane:Plane, majorDirection:Vector, major:Float, minor:Float, full:Bool = true,
      start:Float = 0, end:Float = 0):Curve {
    return new Curve(leaf(Shape.fromOwnedHandle(CadKit.ellipseChecked(plane.origin.native(), plane.normal.native(),
      majorDirection.native(), major, minor, start, end, full ? 1 : 0)),
      "ellipse",
      vec(plane.origin) + "|" + vec(plane.normal) + "|" + vec(majorDirection) + "|" + ShapeKey.number(major) + "|"
      + ShapeKey.number(minor) + "|" + (full ? "full" : ShapeKey.number(start) + "|" + ShapeKey.number(end))));
  }

  /**
   * A clamped uniform B-spline (unit weights, parameter 0 to 1, the curve of a sketch spline) through the world-space control points `poles`,
   * or the part of it between parameters `start` and `end`.
   */
  public static function bspline(poles:Array<Vector>, degree:Int, start:Float = 0, end:Float = 1):Curve {
    var values:Array<CadKit.Vec3> = [];
    for (p in poles) values.push(p.native());
    return new Curve(leaf(Shape.fromOwnedHandle(CadKit.bsplineChecked(values, degree, start, end)),
      "bspline",
      degree + "|" + ShapeKey.number(start) + "|" + ShapeKey.number(end) + "|" + [for (p in poles) vec(p)].join(";")));
  }

  /** The conic arc from `start` to `end` with apex `apex` and weight `weight` (see `SketchConic`), or the part of it between parameters `t0` and `t1`. */
  public static function conic(start:Vector, apex:Vector, end:Vector, weight:Float, t0:Float = 0, t1:Float = 1):Curve {
    return new Curve(leaf(Shape.fromOwnedHandle(CadKit.conicChecked(start.native(), apex.native(), end.native(), weight,
      t0, t1)),
      "conic",
      vec(start) + "|" + vec(apex) + "|" + vec(end) + "|" + ShapeKey.number(weight) + "|" + ShapeKey.number(t0) + "|"
      + ShapeKey.number(t1)));
  }

  public static function spline(points:Array<Vector>):Curve {
    var values:Array<CadKit.Vec3> = [];
    for (p in points) values.push(p.native());
    // The same points give the same curve: keyed by their exact bits.
    return new Curve(leaf(Shape.fromOwnedHandle(CadKit.splineChecked(values)),
      "spline",
      [for (p in points) vec(p)].join(";")));
  }

  public static function polyline(points:Array<Vector>, closed:Bool = false):Curve {
    var values:Array<CadKit.Vec3> = [];
    for (p in points) values.push(p.native());
    return new Curve(leaf(Shape.fromOwnedHandle(CadKit.polylineChecked(values, closed ? 1 : 0)),
      "polyline",
      (closed ? "closed" : "open") + "|" + [for (p in points) vec(p)].join(";")));
  }

  public static function wire(curves:Array<Curve>):Curve {
    var edges:Array<Shape> = [];
    try {
      for (curve in curves) {
        for (i in 0...curve.shape.subshapeCount(CadKit.ShapeKind.Edge))
          edges.push(curve.shape.subshape(CadKit.ShapeKind.Edge,
            i));
      }
      var wireShape = Shape.fromOwnedHandle(CadKit.wireChecked(Model.refs(edges)));
      // The wire is made of every edge of the curves, in order: keyed by the curves' keys when they all have one.
      var wireKey = ShapeKey.op("wire", "", [for (curve in curves) curve.shape]);
      wireShape.key = wireKey;
      wireShape.gap = wireKey == null ? ShapeKey.gapOf("wire", [for (curve in curves) curve.shape]) : null;
      var result = new Curve(wireShape);
      for (edge in edges) edge.close();
      return result;
    } catch (error:Exception) {
      for (edge in edges) edge.close();
      throw error;
    }
  }

  public function asWire():Curve {
    if (shape.kind() == CadKit.ShapeKind.Wire) return new Curve(shape.cloneShape());
    return wire([this]);
  }

  public function placed(location:Location):Curve {
    return fromOperation(location.applyOperation(shape));
  }

  public function offset(distance:Float):Curve {
    var wire = asWire();
    try {
      var result = fromOperation(new Operation(CadKit.wireOffsetOperationChecked(wire.shape.borrowHandle(), distance),
        null,
        null,
        "wire-offset"));
      wire.close();
      return result;
    } catch (error:Exception) {
      wire.close();
      throw error;
    }
  }

  public function project(target:Model, direction:Vector):Curve {
    return new Curve(Shape.fromOwnedHandle(CadKit.projectChecked(shape.borrowHandle(),
      target.shape.borrowHandle(),
      direction.native())));
  }
}
