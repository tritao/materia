package materia.process.screwdriving;

import materia.robot.manipulation.FasteningEvidence.FasteningAcquisition;
import materia.robot.manipulation.FasteningPolicy;
import materia.spatial.Vec3;

/**
 * CAD entry/seat and measured socket at drive start, all in the same threaded
 * member body frame, metres. Geometry is separate from the acceptance trace.
 */
typedef ScrewStartObservation = {
  fastenerId:String,
  sourceClock:String,
  timeSeconds:Float,
  sequence:String,
  axisMember:Array<Float>,
  entryHeadMember:Array<Float>,
  seatHeadMember:Array<Float>,
  startHeadMember:Array<Float>
}

/**
 * Bind travel to an observed start within the authored lead-in. No force,
 * torque, settling, freshness or geometric tolerance is relaxed. Replay uses
 * the same binding and first acquisition rather than accepting an edited policy.
 */
class ScrewStartBinding {
  public static function policy(nominal:FasteningPolicy,
      maximumEntryOffsetM:Float,
      start:ScrewStartObservation,
      first:FasteningAcquisition):FasteningPolicy {
    if (nominal == null || start == null || first == null || first.observation == null
      || !Math.isFinite(maximumEntryOffsetM) || maximumEntryOffsetM <= 0) {
      throw "Physical start binding needs its nominal policy, qualified lead-in and first acquisition";
    }
    final observation = first.observation;
    if (start.fastenerId != observation.fastenerId || start.sourceClock != observation.sourceClock
      || start.timeSeconds != observation.timeSeconds || start.sequence != first.sequence
      || observation.advanceM != 0 || observation.angleRad != 0) {
      throw "Physical start binding differs from its first screw acquisition";
    }
    final axis = vector(start.axisMember);
    final entry = vector(start.entryHeadMember);
    final seat = vector(start.seatHeadMember);
    final head = vector(start.startHeadMember);
    if (Math.abs(axis.norm() - 1) > 1e-9) throw "Physical start binding needs a unit thread axis";
    final span = seat.sub(entry);
    final offset = head.sub(entry);
    final nominalTravel = span.dot(axis);
    final axialOffset = offset.dot(axis);
    final radialOffset = offset.sub(axis.scale(axialOffset)).norm();
    if (Math.abs(nominalTravel - nominal.advanceM) > 1e-10 || span.sub(axis.scale(nominalTravel)).norm() > 1e-10)
      throw "Physical start binding changed the authored entry/seat travel";
    if (Math.abs(axialOffset) > maximumEntryOffsetM || radialOffset > maximumEntryOffsetM)
      throw "Physical start lies outside the qualified thread lead-in";
    return nominal.withAdvanceM(nominalTravel - axialOffset);
  }

  public static function copy(value:ScrewStartObservation):ScrewStartObservation return {
    fastenerId: value.fastenerId,
    sourceClock: value.sourceClock,
    timeSeconds: value.timeSeconds,
    sequence: value.sequence,
    axisMember: value.axisMember.copy(),
    entryHeadMember: value.entryHeadMember.copy(),
    seatHeadMember: value.seatHeadMember.copy(),
    startHeadMember: value.startHeadMember.copy()
  };

  static function vector(value:Array<Float>):Vec3 {
    if (value == null || value.length != 3) throw "Physical start binding needs three-component member-frame positions";
    for (v in value) {
      if (!Math.isFinite(v)) throw "Physical start geometry must be finite";
    }
    return Vec3.fromArray(value);
  }
}
