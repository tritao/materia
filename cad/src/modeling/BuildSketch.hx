package materia.cad.modeling;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Plane as Plane;

class BuildSketch implements std.Disposable {
  public final plane:Plane;

  private var current:Null<Sketch>;
  private var closed:Bool;

  public function new(?plane:Plane) {
    this.plane = plane ?? Plane.XY();
    current = null;
    closed = false;
  }

  public function add(sketch:Sketch, mode:Mode = Add):Void {
    if (closed) throw "builder is closed";
    if (Math.abs(Math.abs(plane.normal.dot(sketch.plane.normal)) - 1) > 1e-10
      || Math.abs(sketch.plane.origin.subtract(plane.origin).dot(plane.normal))
      > 1e-7) {
      throw "sketch must lie on builder plane";
    }
    final prev = current;
    if (prev == null) {
      if (mode != Add) throw "first sketch operation must add";
      current = Sketch(sketch.shape.cloneShape(), plane);
      return;
    }
    final next = prev.combine(sketch, mode);
    prev.close();
    current = next;
  }

  private function temporary(sketch:Sketch, mode:Mode):Void {
    defer sketch.close();
    add(sketch, mode);
  }

  public function rectangle(width:Float, height:Float, mode:Mode = Add):Void {
    temporary(Sketch.rectangle(width, height, plane), mode);
  }

  public function circle(radius:Float, center:Vector, mode:Mode = Add):Void {
    if (Math.abs(center.z) > 1e-10) throw "circle center must lie in local XY";
    temporary(Sketch.circle(radius, Plane(plane.toWorld(center), plane.xDirection, plane.normal)), mode);
  }

  public function slot(length:Float, width:Float, mode:Mode = Add):Void {
    temporary(Sketch.slot(length, width, plane), mode);
  }

  /** Placements are expressed in the builder's local coordinate frame. */
  public function circles(radius:Float, locations:Array<Location>, mode:Mode = Add):Void {
    for (location in locations) {
      final world = plane.location().compose(location).plane;
      temporary(Sketch.circle(radius, world), mode);
    }
  }

  public function finish():Sketch {
    if (closed) throw "builder is closed";
    if (current == null) return Sketch(Shape.fromOwnedHandle(CadKit.compoundChecked([])), plane);
    final result = current;
    current = null;
    return result;
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    current?.close();
    current = null;
  }

  public function dispose():Void {
    close();
  }

  public static function build(callback:(BuildSketch) -> Void, ?plane:Plane):Sketch {
    final builder = BuildSketch(plane);
    defer builder.close();
    callback(builder);
    final result = builder.finish();
    return result;
  }
}
