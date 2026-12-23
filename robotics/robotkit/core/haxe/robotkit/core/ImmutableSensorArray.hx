package robotkit.core;



/** Read-only collection of sensor frames, which are immutable and so shared, not copied. */
class ImmutableSensorArray {
  final values:Array<SensorFrame>;
  public var length(get, never):Int;

  /** Shared empty immutable sensor frame sequence. */
  @:allow(robotkit.runtime.RobotSnapshot) static final EMPTY:ImmutableSensorArray = new ImmutableSensorArray([],
    false);

  public function new(source:Null<Array<SensorFrame>>, copy:Bool = true) {
    values = source == null ? [] : (copy ? source.copy() : source);
  }

  /** Internal zero-copy wrapper for freshly allocated arrays that are never mutated again. */
  @:allow(robotkit.runtime.RobotSnapshot) static function wrapOwned(owned:Array<SensorFrame>):ImmutableSensorArray {
    return new ImmutableSensorArray(owned, false);
  }

  public function get(index:Int):SensorFrame return values[index];
  public function toArray():Array<SensorFrame> return values.copy();

  inline function get_length():Int return values.length;
}
