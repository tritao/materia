package machinekit.authoring;

/**
 * Explicit intent that the part placed by a concentric mate slides along it. The mate still places the
 * part and defines the axis; `position` is the travel from the placement the source gives it.
 */
class PrismaticJoint {
  public final id:String;
  public final mate:CoaxialMate;

  /** Millimetres along the mate's line, positive toward its positive travel coordinate. */
  public final position:Float;

  /** Optional travel limits in the units of `position`. Null is unbounded. */
  public final lower:Null<Float>;
  public final upper:Null<Float>;

  internal function new(id:String, mate:CoaxialMate, position:Float, ?lower:Float, ?upper:Float) {
    this.lower = lower;
    this.upper = upper;
    this.id = id;
    this.mate = mate;
    this.position = position;
  }

  /**
   * Why `mate` does not leave its child exactly one slide, or null when it does. Only the directed
   * relations are consulted: motion is never inferred from the evaluated pose.
   */
  internal static function refusal(mate:CoaxialMate, faces:Array<FaceMate>, cylinders:Array<CoaxialMate>):Null<String> {
    if (mate.twist == null) return 'Set a twist on mate #${mate.id}: #${mate.child} can still turn';
    if (mate.offset != null) return 'Remove the offset of mate #${mate.id}: it fixes the travel of #${mate.child}';
    final face = faces.find(other -> other.child == mate.child && other.axis == mate.axis);
    if (face != null) return 'Face mate #${face.id} fixes the travel of #${mate.child}';
    return followerRefusal(mate, faces, cylinders);
  }

  /** A part measured from a jointed one would stay behind when consumers move the joint. */
  internal static function followerRefusal(mate:CoaxialMate, faces:Array<FaceMate>,
      cylinders:Array<CoaxialMate>):Null<String> {
    final follower:Null<String> = faces.find(other -> other.parent == mate.child)?.id
      ?? cylinders.find(other -> other.parent == mate.child)?.id;
    return follower == null ? null : 'Mate #$follower is measured from #${mate.child}, which would not follow it';
  }
}
