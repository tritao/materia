package materia.cad;

import CadKit;
import materia.cad.SelectionErrorKind;
import materia.cad.Shape;

/** Deterministic, lazy vertex selector. Returned vertices are caller-owned. */
class VertexQuery implements std.Disposable {
  private var hasPoint:Bool;
  private var pointX:Float;
  private var pointY:Float;
  private var pointZ:Float;
  private var pointTolerance:Float;

  private function new(private final owner:Shape) {
    hasPoint = false;
    pointX = 0.0;
    pointY = 0.0;
    pointZ = 0.0;
    pointTolerance = 0.0;
  }

  public static function from(shape:Shape):VertexQuery {
    return VertexQuery(shape.cloneShape());
  }

  /** Release the query owner without evaluating it. */
  public function close():Bool {
    return owner.close();
  }

  public function dispose():Void {
    close();
  }

  public function near(point:CadKit.Vec3, tolerance:Float):VertexQuery {
    validateTolerance(tolerance);
    hasPoint = true;
    pointX = point.get_x();
    pointY = point.get_y();
    pointZ = point.get_z();
    pointTolerance = tolerance;
    return this;
  }

  public function count():Int {
    final values = all();
    final result = values.length;
    for (value in values) value.close();
    return result;
  }

  public function all():Array<Vertex> {
    defer owner.close();
    final values:Array<Vertex> = [];
    final collection = owner.vertices();
    try {
      for (index in 0...collection.count()) {
        final candidate = collection.at(index);
        values.push(candidate);
        if (!matches(candidate)) {
          values.pop();
          candidate.close();
        }
      }
      return values;
    } catch (error:Exception) {
      for (value in values) value.close();
      throw error;
    }
  }

  public function first():Null<Vertex> {
    defer owner.close();
    return owner.vertices().first(matches);
  }

  public function unique():Vertex {
    final values = all();
    if (values.length == 1) return values[0];
    for (value in values) value.close();
    if (values.length == 0) throw SelectionError(SelectionErrorKind.Empty, "vertex selector matched no vertices");
    throw SelectionError(SelectionErrorKind.Ambiguous, "vertex selector matched multiple vertices");
  }

  private function matches(value:Vertex):Bool {
    if (!hasPoint) return true;
    final position = value.position();
    final dx = position.get_x() - pointX;
    final dy = position.get_y() - pointY;
    final dz = position.get_z() - pointZ;
    return dx * dx + dy * dy + dz * dz <= pointTolerance * pointTolerance;
  }

  private function validateTolerance(tolerance:Float):Void {
    if (!Math.isFinite(tolerance) || tolerance < 0.0) invalid("selector tolerance is invalid");
  }

  private function invalid(message:String):Void {
    owner.close();
    throw SelectionError(SelectionErrorKind.Invalid, message);
  }
}
