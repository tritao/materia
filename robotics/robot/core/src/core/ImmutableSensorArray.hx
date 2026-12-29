package materia.robot.core;

/** Read-only collection of sensor frames, which are immutable and so shared, not copied. */
class ImmutableSensorArray {
  final values:Array<SensorFrame>;
  public var length:Int {
    inline get return values.length;
  }

  /** Shared empty immutable sensor frame sequence. */
  @:processWide("immutable empty sensor frame sequence sentinel, never mutated")
  internal static final EMPTY:ImmutableSensorArray = ImmutableSensorArray([],
    false);

  public function new(source:Null<Array<SensorFrame>>, copy:Bool = true) {
    values = if (source == null) [] else if (copy) source.copy() else source;
  }

  /** Internal zero-copy wrapper for freshly allocated arrays that are never mutated again. */
  internal static function wrapOwned(owned:Array<SensorFrame>):ImmutableSensorArray {
    return ImmutableSensorArray(owned, false);
  }

  public function get(index:Int):SensorFrame return values[index];
  public function toArray():Array<SensorFrame> return values.copy();

}
