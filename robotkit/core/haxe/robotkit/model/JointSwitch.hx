package robotkit.model;

import materia.hardware.JointSwitchSpec;
import materia.hardware.JointSwitchSpec.SwitchRole;

/** A physical home or limit switch, expressed in the monitored joint's SI coordinate. */
class JointSwitch {
  public final id:String;
  public final joint:JointId;
  public final frameId:FrameId;
  public final role:String;
  /** -1 trips toward decreasing coordinates, +1 toward increasing coordinates. */
  public final side:Int;
  public final trip:Float;
  public final hysteresis:Float;
  /** Bounded closing-position variation, rather than noise on every tick. */
  public final repeatability:Float;
  public final seed:Int;
  /** Optional motor follower sensed by this physical side, rather than the shared leader. */
  public final driveJoint:Null<JointId>;
  public final homeAfter:Array<String>;
  /**
   * A home switch that is also its end's limit once its coordinate is referenced, the way a Mach3-style machine wires one
   * input for both: during homing it is the home it seeks, after it a trip stops motion.
   */
  public final limitOnceReferenced:Bool;

  public function new(id:String,
      joint:JointId,
      frameId:FrameId,
      role:String,
      side:Int,
      trip:Float,
      hysteresis:Float,
      repeatability:Float,
      seed:Int = 1,
      ?driveJoint:JointId,
      ?homeAfter:Array<String>,
      limitOnceReferenced:Bool = false) {
    if (id == null
      || id.trim().length == 0 || joint == null || joint.trim().length == 0 || frameId == null
      || frameId.trim().length == 0) throw "A joint switch needs an ID, monitored joint and physical frame";
    if (role != "home" && role != "limit") throw "A joint switch is home or limit";
    if (side != -1 && side != 1) throw "A joint switch side must be -1 or 1";
    if (limitOnceReferenced && role != "home") throw "Only a home switch can also be its end's limit";
    if (!Math.isFinite(trip) || !Math.isFinite(hysteresis) || hysteresis < 0 || !Math.isFinite(repeatability)
      || repeatability < 0) throw "Switch trip and non-negative hysteresis/repeatability must be finite";
    if (driveJoint != null && driveJoint.trim().length == 0) throw "Switch drive joint is empty";
    this.homeAfter = homeAfter == null ? [] : homeAfter.copy();
    var seen = new Map<String, Bool>();
    for (homeId in this.homeAfter) {
      if (role != "home" || homeId == null || homeId.trim().length == 0
        || homeId == joint || seen.exists(homeId)) throw "Home dependencies must name distinct other coordinates";
      seen.set(homeId, true);
    }
    this.driveJoint = driveJoint;
    this.id = id;
    this.joint = joint;
    this.frameId = frameId;
    this.role = role;
    this.side = side;
    this.trip = trip;
    this.hysteresis = hysteresis;
    this.repeatability = repeatability;
    this.seed = seed;
    this.limitOnceReferenced = limitOnceReferenced;
  }

  public static function fromSpec(spec:JointSwitchSpec):JointSwitch return new JointSwitch(spec.id,
    spec.joint,
    spec.frameId,
    switch spec.role {
      case Home: "home";
      case Limit: "limit";
    },
      spec.side,
      spec.trip,
      spec.hysteresis,
      spec.repeatability,
      spec.seed,
      spec.driveJoint,
      spec.homeAfter,
      spec.limitOnceReferenced == true);

  public function toSpec():JointSwitchSpec return {
    id: id,
    joint: joint,
    frameId: frameId,
    role: role == "home" ? SwitchRole.Home : SwitchRole.Limit,
    side: side,
    trip: trip,
    hysteresis: hysteresis,
    repeatability: repeatability,
    seed: seed,
    driveJoint: driveJoint,
    homeAfter: homeAfter.length > 0 ? homeAfter.copy() : null,
    limitOnceReferenced: limitOnceReferenced ? true : null
  };
}
