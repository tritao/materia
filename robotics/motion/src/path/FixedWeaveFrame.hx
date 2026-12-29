package materia.motion.path;

class FixedWeaveFrame implements WeaveFrame {
  final direction:WeaveDirection;
  public function new(axis:Array<Float>) direction = WeaveDirection(axis, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]);
  public function at(distance:Float):WeaveDirection return direction;
}
