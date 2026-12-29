package materia.process.screwdriving;

import materia.process.screwdriving.ScrewdriverAcquisitionSource.ScrewdriverAcquisition;
import materia.robot.manipulation.FasteningEvidence;
import materia.robot.manipulation.FasteningObservation;
import materia.robot.manipulation.FasteningPhase;
import materia.robot.manipulation.FasteningPolicy;
import std.Int64;

typedef ScrewTorqueSource = materia.robot.manipulation.FasteningEvidence.FasteningTorqueSource;

/**
 * Actual screw motion relative to its threaded member and tool-owner stop
 * acknowledgement, acquired synchronously with the screwdriver frame.
 * Null means unavailable, never nominal or zero.
 * Independent clocks need a qualified synchronization adapter before this boundary.
 */
typedef ScrewJointAcquisition = {
  var clockId:String;
  var acquiredAt:Float;
  var fastenerId:String;
  var present:Bool;
  var advanceM:Null<Float>;
  var axialSpeedMps:Null<Float>;
  var clampForceN:Null<Float>;
  /** Existing tool owner's applied-zero acknowledgement, not a zero request. */
  var driveStopped:Null<Bool>;
}

typedef ScrewFasteningSample = materia.robot.manipulation.FasteningEvidence.FasteningAcquisition;

typedef ScrewFasteningReceipt = {
  var clockId:String;
  var receivedAt:Float;
}

/**
 * Passive bridge from exactly-once shared device acquisitions to independent
 * clamp-retention acceptance. Owns no outputs and cannot acknowledge drive stop.
 * Hardware and simulation producers must supply actual joint observations;
 * feed stroke and controller OK are deliberately unused.
 */
class ScrewFasteningEvidence {
  final monitor:FasteningEvidence;
  public var phase:FasteningPhase {
    get return monitor.phase;
  }
  public var failure:Null<String> {
    get return monitor.failure;
  }

  public function new(policy:FasteningPolicy,
      fastenerId:String,
      final torqueSource:ScrewTorqueSource,
      final domain:String) {
    monitor = FasteningEvidence(policy, fastenerId, torqueSource, domain);
  }

  /**
   * Receipt time must be in the acquisition clock, not replay time.
   * Repeated frames must be filtered by their owner; a repeated sequence here
   * cannot count as another observed settling interval.
   */
  public function observe(acquired:Null<ScrewdriverAcquisition>,
      joint:Null<ScrewJointAcquisition>,
      actualTorqueSource:ScrewTorqueSource,
      receipt:Null<ScrewFasteningReceipt>):FasteningPhase {
    if (phase == Complete || phase == Failed) return phase;
    if (acquired == null || !ScrewdriverSensor.valid(acquired.values)
      || acquired.clockId == null || acquired.clockId == "" || acquired.clockId == "unspecified"
      || !Math.isFinite(acquired.acquiredAt) || acquired.acquiredAt < 0
      || Int64.compare(acquired.sequence, Int64.ofInt(0)) <= 0) {
      return monitor.refuse("Fastening screwdriver acquisition invalid or repeated");
    }
    if (receipt == null || receipt.clockId != acquired.clockId)
      return monitor.refuse("Fastening receipt clock differs from the acquisition clock");
    if (actualTorqueSource != torqueSource)
      return monitor.refuse("Fastening torque provenance differs from the qualified policy");
    final reading = ScrewdriverSensor.reading(acquired.values);
    if (reading.result != materia.robot.tool.ScrewdriverContract.NONE
      && reading.result != materia.robot.tool.ScrewdriverContract.OK) {
      return monitor.refuse('Fastening controller refused: ${ScrewdriverSensor.faultMessage(reading.result)}');
    }
    if (joint == null) return monitor.refuse("Fastening joint observation unavailable");
    if (joint.clockId != acquired.clockId || joint.acquiredAt != acquired.acquiredAt)
      return monitor.refuse("Fastening joint and screwdriver acquisitions are not synchronized");
    final advanceM = joint.advanceM;
    final axialSpeedMps = joint.axialSpeedMps;
    if (advanceM == null || axialSpeedMps == null)
      return monitor.refuse("Fastening relative screw motion unavailable");
    final clampForceN = joint.clampForceN;
    if (clampForceN == null) return monitor.refuse("Fastening clamp measurement unavailable");
    final driveStopped = joint.driveStopped;
    if (driveStopped == null) return monitor.refuse("Fastening drive-stop acknowledgement unavailable");
    final observation:FasteningObservation = {
      sourceClock: acquired.clockId,
      fastenerId: joint.fastenerId,
      timeSeconds: acquired.acquiredAt,
      present: joint.present,
      angleRad: reading.angle,
      driveStopped: driveStopped,
      angularSpeedRadps: reading.speed,
      advanceM: advanceM,
      axialSpeedMps: axialSpeedMps,
      torqueNm: reading.torqueNm,
      clampForceN: clampForceN
    };
    return monitor.observe({
      domain: domain,
      sequence: Int64.toStr(acquired.sequence),
      receivedClock: receipt.clockId,
      receivedAt: receipt.receivedAt,
      torqueSource: actualTorqueSource,
      observation: observation
    });
  }

  /**
   * Detached evidence includes live receipt time; replay cannot prove freshness
   * by assigning acquisition time to now. A failed/incomplete bridge is not a
   * recipe result, even when the controller reports OK.
   */
  public function snapshot():Array<ScrewFasteningSample> return monitor.snapshot();

  /**
   * Only a completed live evaluator can provide a trace for recipe replay.
   * Keep snapshot() alongside it to retain receipt and torque provenance.
   */
  public function acceptedObservations():Array<FasteningObservation> return monitor.acceptedObservations();
}
