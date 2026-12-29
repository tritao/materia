package materia.cad.modeling;

struct Axis implements Hashable {
  public final direction:Vector;

  public function new(public final origin:Vector, direction:Vector) {
    this.direction = direction.normalized();
  }

  public static function X():Axis {
    return Axis(Vector(), Vector.X());
  }

  public static function Y():Axis {
    return Axis(Vector(), Vector.Y());
  }

  public static function Z():Axis {
    return Axis(Vector(), Vector.Z());
  }
}
