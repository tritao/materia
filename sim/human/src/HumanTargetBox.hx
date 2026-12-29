package materia.human;

/** World-space oriented box, with yaw around the vertical Z axis. */
typedef HumanTargetBox = {
  var center:Array<Float>;
  var halfExtents:Array<Float>;
  var yaw:Float;
}
