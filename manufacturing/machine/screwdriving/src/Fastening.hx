package materia.machine.screwdriving;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.threads.ThreadSpec;
import materia.machine.standard.FastenerTightening.TighteningTableRow;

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

/** Participating assembly faces for one seated fastening. */
typedef FasteningFaces = {
  screw:FasteningFace,
  clamped:FasteningFace,
  threaded:FasteningFace
}

/** Seated thread geometry and engagement values, in assembly millimetres. */
typedef FasteningEngagement = {
  frame:Plane,
  tip:Vector,
  length:Float,
  minimumLength:Float,
  thread:ThreadSpec
}

/** Catalog guidance and optional joint-qualified tightening limits for `Fastening`. */
typedef FasteningQualification = {
  tightening:TighteningTableRow,
  ?angleWindow:TighteningAngleWindow,
  ?torqueTarget:TighteningTorqueTarget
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

  public function new(faces:FasteningFaces,
      engagement:FasteningEngagement,
      qualification:FasteningQualification) {
    this.screw = faces.screw;
    this.clamped = faces.clamped;
    this.threaded = faces.threaded;
    this.frame = engagement.frame;
    this.tip = engagement.tip;
    this.engagementLength = engagement.length;
    this.minimumEngagement = engagement.minimumLength;
    this.thread = engagement.thread;
    this.tightening = qualification.tightening;
    this.torqueTarget = copyTorqueTarget(qualification.torqueTarget);
    final angleWindow = qualification.angleWindow;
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
    final values = [screw.member, screw.faceName, clamped.member, clamped.faceName, threaded.member, threaded.faceName];
    return "fastening:" + [for (value in values) value.byteLength() + ":" + value].join("|");
  }
}
