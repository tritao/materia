package robotkit.core;



/** Owning, read-only view over a finite sequence of floating-point values. */
class ImmutableFloatArray {
  final values:Array<Float>;

  public var length(get, never):Int;

  public function new(source:Null<Array<Float>>, copy:Bool = true) {
    values = source == null ? [] : (copy ? source.copy() : source);
  }

  /** Shared empty immutable float sequence. */
  @:allow(robotkit.runtime.RobotSnapshot,
    robotkit.core.SensorFrame) static final EMPTY:ImmutableFloatArray = new ImmutableFloatArray([],
    false);

  /** Internal zero-copy wrapper for freshly allocated arrays that are never mutated again. */
  @:allow(robotkit.runtime.RobotSnapshot,
    robotkit.core.SensorFrame) static function wrapOwned(owned:Array<Float>):ImmutableFloatArray {
    return new ImmutableFloatArray(owned, false);
  }

  inline function get_length():Int return values.length;

  @:arrayAccess public inline function get(index:Int):Float return values[index];

  /** Returns independent mutable storage for adapters or serialization. */
  public function toArray():Array<Float> return values.copy();

  public function iterator():Iterator<Float> return values.iterator();
}
