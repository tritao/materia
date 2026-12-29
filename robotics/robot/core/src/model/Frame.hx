package materia.robot.model;

/** Editable link_T_frame mount, in meters and unit xyzw quaternion. */
class Frame {
  public final id:FrameId;
  /** Owning include when this is a standard robot flange; null for other frames. */
  public var flangeIncludePath:Null<String> = null;
  public var position:Array<Float> = [0.0, 0.0, 0.0];
  public var rotation:Array<Float> = [0.0, 0.0, 0.0, 1.0];

  public function new(public var name:String, public final link:Link, ?id:FrameId) {
    this.id = id ?? name;
  }
}
