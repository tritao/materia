package materia.robot.model;

import materia.hardware.JointSwitchSpec;
import materia.hardware.JointSwitchSpec.SwitchRole;

/** Physical trip side, coordinate, hysteresis, and repeatability of a joint switch. */
typedef JointSwitchTrigger = {
  side:Int,
  trip:Float,
  hysteresis:Float,
  repeatability:Float
}

/** Optional deterministic seed, follower drive joint, homing order, and shared limit behavior. */
typedef JointSwitchOptions = {
  ?seed:Int,
  ?driveJoint:JointId,
  ?homeAfter:Array<String>,
  ?limitOnceReferenced:Bool
}

/** A physical home or limit switch, expressed in the monitored joint's SI coordinate. */
class JointSwitch {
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

  public function new(public final id:String,
      public final joint:JointId,
      public final frameId:FrameId,
      public final role:String,
      trigger:JointSwitchTrigger,
      ?options:JointSwitchOptions) {
    final side = trigger.side;
    final trip = trigger.trip;
    final hysteresis = trigger.hysteresis;
    final repeatability = trigger.repeatability;
    final seed = options?.seed ?? 1;
    final driveJoint = options?.driveJoint;
    final homeAfter = options?.homeAfter;
    final limitOnceReferenced = options?.limitOnceReferenced ?? false;
    if (id == null
      || id.trim() == "" || joint == null || joint.trim() == "" || frameId == null
      || frameId.trim() == "") {
      throw "A joint switch needs an ID, monitored joint and physical frame";
    }
    if (role != "home" && role != "limit") throw "A joint switch is home or limit";
    if (side != -1 && side != 1) throw "A joint switch side must be -1 or 1";
    if (limitOnceReferenced && role != "home") throw "Only a home switch can also be its end's limit";
    if (!Math.isFinite(trip) || !Math.isFinite(hysteresis) || hysteresis < 0 || !Math.isFinite(repeatability)
      || repeatability < 0) {
      throw "Switch trip and non-negative hysteresis/repeatability must be finite";
    }
    if (driveJoint != null && driveJoint.trim() == "") throw "Switch drive joint is empty";
    this.homeAfter = homeAfter?.copy() ?? [];
    final seen = Map<String, Bool>();
    for (homeId in this.homeAfter) {
      if (role != "home" || homeId == null || homeId.trim() == ""
        || homeId == joint || seen.exists(homeId)) {
        throw "Home dependencies must name distinct other coordinates";
      }
      seen.set(homeId, true);
    }
    this.driveJoint = driveJoint;
    this.side = side;
    this.trip = trip;
    this.hysteresis = hysteresis;
    this.repeatability = repeatability;
    this.seed = seed;
    this.limitOnceReferenced = limitOnceReferenced;
  }

  public static function fromSpec(spec:JointSwitchSpec):JointSwitch return JointSwitch(spec.id,
    spec.joint,
    spec.frameId,
    switch spec.role {
      case Home: "home";
      case Limit: "limit";
    },
      {
        side: spec.side,
        trip: spec.trip,
        hysteresis: spec.hysteresis,
        repeatability: spec.repeatability
      },
      {
        seed: spec.seed,
        driveJoint: spec.driveJoint,
        homeAfter: spec.homeAfter,
        limitOnceReferenced: spec.limitOnceReferenced == true
      });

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
