package materia.robot.core;

/** Immutable authored sensor pose, shared by observations of the same sensor. */
class SensorMount {
  public final position:ImmutableFloatArray;
  public final rotation:ImmutableFloatArray;

  public function new(?position:Array<Float>, ?rotation:Array<Float>) {
    this.position = ImmutableFloatArray(position ?? [0.0, 0.0, 0.0]);
    this.rotation = ImmutableFloatArray(rotation ?? [0.0, 0.0, 0.0, 1.0]);
  }
}
