package machinekit.authoring;

/**
 * Explicit intent that the part placed by a concentric mate turns in it. The mate still places the
 * part and defines the axis; `angle` is the turn from the orientation the source gives it.
 */
class RevoluteJoint {
  public final id:String;
  public final mate:CoaxialMate;

  /** Degrees about the mate's line, positive about its positive travel coordinate. */
  public final angle:Float;

  /** Optional travel limits in the units of `angle`. Null is unbounded. */
  public final lower:Null<Float>;
  public final upper:Null<Float>;

  internal function new(id:String, mate:CoaxialMate, angle:Float, ?lower:Float, ?upper:Float) {
    this.lower = lower;
    this.upper = upper;
    this.id = id;
    this.mate = mate;
    this.angle = angle;
  }

  /** Why `mate` does not leave its child exactly one turn, or null when it does. */
  internal static function refusal(mate:CoaxialMate, faces:Array<FaceMate>, cylinders:Array<CoaxialMate>):Null<String> {
    if (mate.offset == null) return 'Set an offset on mate #${mate.id}: #${mate.child} can still slide';
    if (mate.twist != null) return 'Free the twist of mate #${mate.id}: it fixes the turn of #${mate.child}';
    // An offset drives all three coordinates, so a face mate on the child is already a second driver.
    return PrismaticJoint.followerRefusal(mate, faces, cylinders);
  }
}
