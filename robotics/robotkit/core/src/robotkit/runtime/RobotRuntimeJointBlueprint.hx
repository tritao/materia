package robotkit.runtime;

import RobotKitRuntime;

/** Position, effort, and kinematic derivative bounds for a compiled runtime joint. */
typedef JointBlueprintLimits = {
  lower:Float,
  upper:Float,
  maxEffort:Null<Float>,
  ?maxRate:Float,
  ?maxAcceleration:Float,
  ?maxJerk:Float
}

/** Optional parent/child mount transforms and joint axis for a compiled runtime joint. */
typedef JointBlueprintFrames = {
  ?parentPosition:Array<Float>,
  ?parentRotation:Array<Float>,
  ?childPosition:Array<Float>,
  ?childRotation:Array<Float>,
  ?axis:Array<Float>
}

/**
 * Compiled joint limits and default control rate for one runtime joint.
 * `maxRate` is the joint's speed limit; the runtime also enforces it on
 * buffered trajectory chunks.
 */
class RobotRuntimeJointBlueprint {
  /** Physical motion without host position targets or a power-on hold. */
  public var passive:Bool = false;
  public final lowerLimit:Float;
  public final upperLimit:Float;
  public final maxEffort:Null<Float>;
  public final maxRate:Null<Float>;
  public final maxAcceleration:Null<Float>;
  /** Stated model jerk rating; null remains unknown in the native blueprint. */
  public final maxJerk:Null<Float>;
  public final parentFramePosition:Array<Float>;
  public final parentFrameRotation:Array<Float>;
  public final childFramePosition:Array<Float>;
  public final childFrameRotation:Array<Float>;
  public final axis:Array<Float>;
  /* Passive dynamics: reflected inertia, viscous damping and dry friction. */
  /** How far past its limits the joint's end stops sit; see `JointLimits.overtravel`. */
  public var overtravel:Float = 0.0;
  /**
   * How the joint's servo holds it (`MotorHold`: its drive's gains; torque per unit
   * of joint position and of joint speed); zero stiffness is no servo. The joints coupled to it take no commands of
   * their own in a simulation.
   */
  public var servoStiffness:Float = 0.0;
  public var servoDamping:Float = 0.0;
  public var servoGravityCompensation:Float = 0.0;
  public var reflectedInertia:Float = 0.0;
  public var positionLoopRate:Float = 0.0;
  /** The motor drives a screw or pulley a compliant coupling stretches from: its reflected inertia is its own, not the load's. */
  public var compliantLoad:Bool = false;
  /** Open-loop rotor counter: steps = joint position * scale + offset; zero scale keeps physical feedback. */
  public var stepperStepsPerUnit:Float = 0.0;
  public var stepperOffset:Float = 0.0;
  public var armature:Float = 0.0;
  public var damping:Float = 0.0;
  public var frictionLoss:Float = 0.0;
  /** Constant effort along the joint that no controller commands (a counterbalance); see `Joint.biasForce`. */
  public var biasForce:Float = 0.0;
  public var limitTimeConstant:Float = 0.0;
  public var limitDampingRatio:Float = 0.0;
  public var limitImpedance:Array<Float> = [0.0, 0.0, 0.0, 0.0, 0.0];

  public function new(public final joint:Int,
      public final type:Int,
      public final parentLink:Int,
      public final childLink:Int,
      limits:JointBlueprintLimits,
      ?frames:JointBlueprintFrames) {
    lowerLimit = limits.lower;
    upperLimit = limits.upper;
    maxEffort = limits.maxEffort;
    maxRate = limits.maxRate;
    maxAcceleration = limits.maxAcceleration;
    maxJerk = limits.maxJerk;
    parentFramePosition = frames?.parentPosition?.copy() ?? [0.0, 0.0, 0.0];
    parentFrameRotation = frames?.parentRotation?.copy() ?? [0.0, 0.0, 0.0, 1.0];
    childFramePosition = frames?.childPosition?.copy() ?? [0.0, 0.0, 0.0];
    childFrameRotation = frames?.childRotation?.copy() ?? [0.0, 0.0, 0.0, 1.0];
    axis = frames?.axis?.copy() ?? [0.0, 0.0, 1.0];
  }

  public function requireRate():Float {
    final value = maxRate;
    if (value == null) throw "Compiled joint has no speed limit";
    return value;
  }

  public function requireEffort():Float {
    final value = maxEffort;
    if (value == null) throw "Compiled joint has no effort limit";
    return value;
  }

  @:allow(robotkit.runtime.RobotRuntimeBlueprint) function nativeValue():rk_robot_runtime_joint {
    final value = new rk_robot_runtime_joint();
    value.set_joint(joint);
    value.set_type(type);
    value.set_parent_link(parentLink);
    value.set_child_link(childLink);
    value.set_lower_limit(lowerLimit);
    value.set_upper_limit(upperLimit);
    value.set_max_effort(maxEffort ?? 0.0);
    value.set_max_acceleration(maxAcceleration ?? 0.0);
    value.set_max_velocity(maxRate ?? 0.0);
    value.set_max_jerk(maxJerk ?? 0.0);
    value.set_limit_flags((maxEffort == null ? 0 : RobotKitRuntimeConstants.RK_LIMIT_EFFORT) | (maxRate
      == null ? 0 : RobotKitRuntimeConstants.RK_LIMIT_VELOCITY) | (maxAcceleration
      == null ? 0 : RobotKitRuntimeConstants.RK_LIMIT_ACCELERATION) | (maxJerk
      == null ? 0 : RobotKitRuntimeConstants.RK_LIMIT_JERK));
    for (i in 0...3) {
      value.set_parent_frame_position(i, parentFramePosition[i]);
      value.set_child_frame_position(i, childFramePosition[i]);
      value.set_axis(i, axis[i]);
    }
    for (i in 0...4) {
      value.set_parent_frame_rotation(i, parentFrameRotation[i]);
      value.set_child_frame_rotation(i, childFrameRotation[i]);
    }
    return value;
  }
}
