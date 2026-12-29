package materia.motion.robot;

import materia.motion.kinematics.AffineJointMap;
import materia.motion.planner.JointPathSamples;
import materia.motion.robot.TimedMotionTransforms.MotionFilterSettings;
import materia.motion.trajectory.InputShaper;
import materia.motion.trajectory.ShaperImpulses;

/** Coordinated per-joint input shaping state derived from an exact affine tool-point map. */
typedef CoordinatedShaping = {
  var impulses:Null<Array<ShaperImpulses>>;
  var sources:Null<Array<Null<ShaperImpulses>>>;
  var delay:Float;
  var tail:Float;
  var deviation:Float;
}

/** Input shaping coordination and per-motion filter settings for `ProgramCompiler`. */
class ProgramShaping {
  public static function empty():CoordinatedShaping return {
    impulses: null,
    sources: null,
    delay: 0.0,
    tail: 0.0,
    deviation: 0.0
  };

  /**
    Shapes the motion of the joints that have a shaper (`shapers`, one entry per joint in joint order, null for a joint
    that is not shaped): each path's motion is convolved with the shaper's impulses, which keeps the carriage from
    ringing at the machine's resonance. A joint without a shaper (the other axis, the extruder) is delayed by the same
    average, so everything stays in step, and the path's events with it. Joints that follow others are shaped through
    their leaders. Shaping is only meaningful where a joint's motion is the tool's (Cartesian axes): the task-space
    check allows the shaped tool the spread that the impulses can open between the motion and its delayed copy.
   **/
  public static function coordinate(shapers:Null<Array<Null<InputShaper>>>,
      maxVelocity:Array<Float>,
      maxAcceleration:Array<Float>,
      map:Null<AffineJointMap>):CoordinatedShaping {
    if (shapers == null) return empty();
    if (shapers.length != maxVelocity.length) throw "Input shaping needs a shaper or null for each joint";
    var any = false;
    for (shaper in shapers) {
      if (shaper != null) any = true;
    }
    if (!any) return empty();
    // The deviation is the tool's, in metres: each shaped joint is one Cartesian axis of an exact affine machine.
    if (map
      == null) {
      throw "Input shaping needs a machine whose joints are an exact affine map of the tool (Cartesian axes)";
    }
    final sources:Array<Null<ShaperImpulses>> = [for (shaper in shapers) shaper == null
      ? null : ShaperImpulses(shaper.impulses.delays,
      shaper.impulses.amplitudes)];
    final coordinated = ShaperImpulses.coordinated(sources);
    final impulses = coordinated.impulses;
    final reference = coordinated.meanDelay;
    final tail = coordinated.tail;
    var squares = 0.0;
    for (joint in 0...shapers.length) {
      final shaper = shapers[joint];
      final lined = impulses[joint];
      // Taylor: |sum a_i x(t - T_i) - x(t - d)| <= A / 2 * sum a_i (T_i - d)^2, with d the mean delay and A the
      // largest acceleration (the velocity term cancels because d is the mean).
      if (shaper != null) {
        var sum = 0.0;
        for (index in 0...lined.delays.length) {
          sum += lined.amplitudes[index]
            * Math.pow(lined.delays[index] - reference,
            2);
        }
        // The joint's travel per metre of its axis; a shaped joint that moves with more than one axis (a CoreXY motor)
        // is shaped through its axes instead.
        var perMetre = 0.0;
        var axes = 0;
        for (column in map.columns) {
          if (column[joint] != 0.0) {
            perMetre = Math.abs(column[joint]);
            axes++;
          }
        }
        if (axes != 1) throw 'Joint $joint is shaped but is not one Cartesian axis: shape the axes it follows';
        final metres = 0.5 * sum * maxAcceleration[joint] / perMetre;
        // The axes' deviations are independent components of the tool's.
        squares += metres * metres;
      }
    }
    return {
      sources: sources,
      impulses: impulses,
      delay: reference,
      tail: tail,
      deviation: Math.sqrt(squares)
    };
  }

  public static function filterSettings(shaping:Null<Array<ShaperImpulses>>,
      shapingSources:Null<Array<Null<ShaperImpulses>>>,
      shapingDelay:Float,
      pressureAdvance:Float,
      pressureAdvanceWindow:Float,
      ?geometry:JointPathSamples):MotionFilterSettings {
    if (shapingSources != null && geometry != null) {
      final active = ShaperImpulses.coordinated(shapingSources, geometry.constantJoints());
      return MotionFilterSettings(pressureAdvance:,
        pressureAdvanceWindow:,
        shaping: active.impulses,
        shapingDelay: active.meanDelay);
    }
    return MotionFilterSettings(pressureAdvance:,
      pressureAdvanceWindow:,
      shaping:,
      shapingDelay:);
  }
}
