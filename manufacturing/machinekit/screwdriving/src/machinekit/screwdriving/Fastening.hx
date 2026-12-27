package machinekit.screwdriving;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.threads.ThreadSpec;
import machinekit.standard.FastenerTightening.TighteningTableRow;

/** Joint-qualified limits, in radians from snug; CAD dimensions cannot supply them. */
typedef TighteningAngleWindow = {
  var minimum:Float;
  var maximum:Float;
}

/** Authored target for this assembled joint, independent of screw catalog guidance. */
typedef TighteningTorqueTarget = {
  var torqueNm:Float;
  var source:String;
}

/** A face of a particular occurrence; reusable component names alone are not identities. */
typedef FasteningFace = {
  var member:String;
  var faceName:String;
}

/** Derived seated connection. Frames and lengths are in assembly millimetres. */
class Fastening {
  public final screw:FasteningFace;
  public final clamped:FasteningFace;
  public final threaded:FasteningFace;
  public final frame:Plane;
  /** Actual solid tip in the source assembly's millimetres, rebuilt with the seat connection. */
  public final tip:Vector;
  public final engagementLength:Float;
  public final minimumEngagement:Float;
  public final thread:ThreadSpec;
  /** Catalog guidance only; never supplies the execution target implicitly. */
  public final tightening:TighteningTableRow;
  public final torqueTarget:Null<TighteningTorqueTarget>;
  public final angleWindow:Null<TighteningAngleWindow>;

  public function new(screw:FasteningFace,
      clamped:FasteningFace,
      threaded:FasteningFace,
      frame:Plane,
      tip:Vector,
      engagementLength:Float,
      minimumEngagement:Float,
      thread:ThreadSpec,
      tightening:TighteningTableRow,
      angleWindow:Null<TighteningAngleWindow>,
      ?torqueTarget:TighteningTorqueTarget) {
    this.screw = screw;
    this.clamped = clamped;
    this.threaded = threaded;
    this.frame = frame;
    this.engagementLength = engagementLength;
    this.tip = tip;
    this.minimumEngagement = minimumEngagement;
    this.thread = thread;
    this.tightening = tightening;
    this.torqueTarget = copyTorqueTarget(torqueTarget);
    this.angleWindow = angleWindow == null ? null : {minimum: angleWindow.minimum, maximum: angleWindow.maximum};
  }

  public static function copyTorqueTarget(value:Null<TighteningTorqueTarget>):Null<TighteningTorqueTarget> {
    if (value == null) return null;
    if (!Math.isFinite(value.torqueNm) || value.torqueNm <= 0 || value.source == null
      || value.source.trim() == "" || value.source.byteLength() > 4096) {
      throw "Joint torque target needs a positive finite torque and an identified source";
    }
    return {torqueNm: value.torqueNm, source: value.source};
  }

  /** Length prefixes make occurrence/face combinations unambiguous even when names contain separators. */
  public function name():String {
    var values = [screw.member, screw.faceName, clamped.member, clamped.faceName, threaded.member, threaded.faceName];
    return "fastening:" + [for (value in values) value.byteLength() + ":" + value].join("|");
  }
}
