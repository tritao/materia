package materia.human.quality;

import haxeon.animation.rig.HumanPose;
import materia.human.Mat4;

/** What a run of poses did to one arm, in model space (+Z up, +X forward). */
struct ArmQuality {
  /** Fastest turn of the elbow's bend plane, in radians per second; a flip shows as a spike. */
  public final planeTurnRate:Float;
  /** Highest the elbow rose above the shoulder, in metres (negative while it stays below). */
  public final elbowAboveShoulder:Float;
  /** Sharpest elbow bend, as the angle between upper arm and forearm in degrees (180 is straight). */
  public final minElbowAngle:Float;
  /** Fastest wrist, in metres per second. */
  public final maxHandSpeed:Float;
  /** Hardest wrist acceleration, in metres per second squared. */
  public final maxHandAcceleration:Float;
  /** Closest the wrist came to the front of the chest, in metres; negative is behind it. */
  public final handAheadOfChest:Float;
  /** The sample index at which the plane turn, hand speed and hand acceleration peaked. */
  public final planeTurnAt:Int;
  public final handSpeedAt:Int;
  public final handAccelerationAt:Int;
  /** The sample index at which the elbow bent sharpest. */
  public final minElbowAt:Int;
}

/**
 * Measures how natural a motion is from its poses, one sample per tick: arms that flip, fold up to
 * the shoulder, bend too sharply, whip, or are dragged behind the torso. A motion's tests can
 * hold these to limits, and a regression then shows up as a number.
 */
class MotionQuality {
  public static inline final LEFT = 0;
  public static inline final RIGHT = 1;

  /** A bend plane is only defined while the elbow is bent: straighter than this has none. */
  static inline final STRAIGHT_DEGREES = 165.0;

  final arms:Array<ArmQualityState> = [for (_ in 0...2) ArmQualityState()];
  final normals:Array<Null<Array<Float>>> = [null, null];
  final hands:Array<Null<Array<Float>>> = [null, null];
  final velocities:Array<Null<Array<Float>>> = [null, null];
  public private(set) var samples:Int = 0;

  public function new() {}

  public function arm(side:Int):ArmQuality return arms[side].toQuality();

  /** Adds the pose reached `seconds` after the previous sample (any value the first time). */
  public function sample(pose:HumanPose, seconds:Float):Void {
    samples++;
    var chest = pose.bonePosition(Chest);
    if (chest == null) chest = pose.bonePosition(Pelvis);
    for (side in 0...2) {
      final left = side == LEFT;
      final shoulder = pose.bonePosition(left ? UpperArmL : UpperArmR);
      final elbow = pose.bonePosition(left ? ForearmL : ForearmR);
      final hand = pose.bonePosition(left ? HandL : HandR);
      if (shoulder == null || elbow == null || hand == null) continue;
      final result = arms[side];
      final upper = Mat4.subtract(shoulder, elbow);
      final lower = Mat4.subtract(hand, elbow);
      final cosine = Mat4.dot(upper, lower) / Math.max(1e-9, length(upper) * length(lower));
      final angle = Math.acos(Math.max(-1.0, Math.min(1.0, cosine))) * 180.0 / Math.PI;
      if (angle < result.minElbowAngle) {
        result.minElbowAngle = angle;
        result.minElbowAt = samples;
      }
      result.elbowAboveShoulder = Math.max(result.elbowAboveShoulder, elbow[2] - shoulder[2]);
      if (chest != null) result.handAheadOfChest = Math.min(result.handAheadOfChest, hand[0] - chest[0]);

      var normal:Null<Array<Float>> = null;
      if (angle < STRAIGHT_DEGREES) {
        final across = Mat4.cross(Mat4.subtract(elbow, shoulder), lower);
        if (length(across) > 1e-9) normal = Mat4.normalize(across);
      }
      final before = normals[side];
      if (normal != null && before != null && seconds > 0.0) {
        final turn = Math.acos(Math.max(-1.0, Math.min(1.0, Mat4.dot(normal, before))));
        if (turn / seconds > result.planeTurnRate) {
          result.planeTurnRate = turn / seconds;
          result.planeTurnAt = samples;
        }
      }
      normals[side] = normal;

      final last = hands[side];
      if (last != null && seconds > 0.0) {
        final velocity = [for (axis in 0...3)(hand[axis] - last[axis]) / seconds];
        if (length(velocity) > result.maxHandSpeed) {
          result.maxHandSpeed = length(velocity);
          result.handSpeedAt = samples;
        }
        final previous = velocities[side];
        if (previous != null) {
          final acceleration = length([for (axis in 0...3)(velocity[axis] - previous[axis]) / seconds]);
          if (acceleration > result.maxHandAcceleration) {
            result.maxHandAcceleration = acceleration;
            result.handAccelerationAt = samples;
          }
        }
        velocities[side] = velocity;
      }
      hands[side] = hand;
    }
  }

  /** Forgets the previous sample, so a jump the caller caused (a reset) is not counted as motion. */
  public function breakContinuity():Void {
    for (side in 0...2) {
      normals[side] = null;
      hands[side] = null;
      velocities[side] = null;
    }
  }

  static function length(v:Array<Float>):Float return Math.sqrt(Mat4.dot(v, v));
}

private class ArmQualityState {
  public var planeTurnRate:Float = 0.0;
  public var elbowAboveShoulder:Float;
  public var minElbowAngle:Float = 180.0;
  public var maxHandSpeed:Float = 0.0;
  public var maxHandAcceleration:Float = 0.0;
  public var handAheadOfChest:Float;
  public var planeTurnAt:Int = -1;
  public var handSpeedAt:Int = -1;
  public var handAccelerationAt:Int = -1;
  public var minElbowAt:Int = -1;

  public function new() {
    elbowAboveShoulder = Math.NEGATIVE_INFINITY;
    handAheadOfChest = Math.POSITIVE_INFINITY;
  }

  public function toQuality():ArmQuality return ArmQuality(planeTurnRate:,
    elbowAboveShoulder:,
    minElbowAngle:,
    maxHandSpeed:,
    maxHandAcceleration:,
    handAheadOfChest:,
    planeTurnAt:,
    handSpeedAt:,
    handAccelerationAt:,
    minElbowAt:);
}
