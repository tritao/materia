package materia.cad.modeling;

/** Explicit callback builder. Points are local to the workplane. */
class BuildLine implements std.Disposable {
  public final plane:Plane;

  private final curves:Array<Curve>;
  private var closed:Bool;

  public function new(?plane:Plane) {
    this.plane = plane ?? Plane.XY();
    curves = [];
    closed = false;
  }

  public function add(curve:Curve):Void {
    if (closed) throw "builder is closed";
    curves.push(Curve(curve.shape.cloneShape()));
  }

  public function line(start:Vector, end:Vector):Void {
    if (closed) throw "builder is closed";
    curves.push(Curve.line(plane.toWorld(start), plane.toWorld(end)));
  }

  public function arc(start:Vector, middle:Vector, end:Vector):Void {
    if (closed) throw "builder is closed";
    curves.push(Curve.arc(plane.toWorld(start), plane.toWorld(middle), plane.toWorld(end)));
  }

  public function spline(points:Array<Vector>):Void {
    if (closed) throw "builder is closed";
    final world:Array<Vector> = [];
    for (p in points) world.push(plane.toWorld(p));
    curves.push(Curve.spline(world));
  }

  public function finish():Curve {
    if (closed) throw "builder is closed";
    return Curve.wire(curves);
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    for (curve in curves) curve.close();
    curves.truncate(0);
  }

  public function dispose():Void {
    close();
  }

  public static function build(callback:(BuildLine) -> Void, ?plane:Plane):Curve {
    final builder = BuildLine(plane);
    defer builder.close();
    callback(builder);
    final result = builder.finish();
    return result;
  }
}
