package robotkit.core;

/** Immutable authored sensor pose, shared by observations of the same sensor. */
class SensorMount {
  public final position:ImmutableFloatArray;
  public final rotation:ImmutableFloatArray;

  public function new(?position:Array<Float>, ?rotation:Array<Float>) {
    this.position = new ImmutableFloatArray(position ?? [0.0, 0.0, 0.0]);
    this.rotation = new ImmutableFloatArray(rotation ?? [0.0, 0.0, 0.0, 1.0]);
  }
}
