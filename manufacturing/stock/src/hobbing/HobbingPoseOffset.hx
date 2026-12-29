package materia.stock.hobbing;

/** Rigid translations in mm and work-table tilts in radians. Work offsets rotate with C; tool offsets
    rotate with B. Separate frames prevent radial hob error becoming an X-only wobble. */
class HobbingPoseOffset {
  public var workX:Float = 0;
  public var workY:Float = 0;
  public var workZ:Float = 0;
  public var toolX:Float = 0;
  public var toolY:Float = 0;
  public var toolZ:Float = 0;
  public var workTiltX:Float = 0;
  public var workTiltY:Float = 0;
  public var workPivotZ:Float = 0;
  public function new() {}
  public function copy():HobbingPoseOffset {
    final out = HobbingPoseOffset {
      workX,
      workY,
      workZ,
      workTiltX,
      workTiltY,
      workPivotZ,
      toolX,
      toolY,
      toolZ
    };
    return out;
  }
}
