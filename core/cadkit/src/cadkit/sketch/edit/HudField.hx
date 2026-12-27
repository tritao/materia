package cadkit.sketch.edit;

/** One number the heads-up display shows beside the cursor: what it is, its live value, and whether the user fixed it. */
class HudField {
  /** "length", "angle", "width", "height" or "radius". */
  public final name:String;
  public final label:String;
  /** `ParameterKind.Length` or `ParameterKind.Angle`. */
  public final kind:String;
  /** The value the cursor gives now, or the locked one: in the sketch's unit, or degrees for an angle. */
  public final value:Float;
  public final locked:Bool;
  /** What the user has typed in the field and not yet locked; empty when nothing. */
  public var typed:String = "";
  /** Why `typed` was not accepted; empty when it was or nothing was typed. */
  public var error:String = "";

  public function new(name:String, label:String, kind:String, value:Float, locked:Bool) {
    this.name = name;
    this.label = label;
    this.kind = kind;
    this.value = value;
    this.locked = locked;
  }
}
