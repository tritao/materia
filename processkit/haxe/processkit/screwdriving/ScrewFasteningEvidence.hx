package processkit.screwdriving;

import haxe.Int64;
import processkit.screwdriving.ScrewdriverAcquisitionSource.ScrewdriverAcquisition;
import robotkit.manipulation.FasteningAcceptance;
import robotkit.manipulation.FasteningObservation;
import robotkit.manipulation.FasteningPhase;
import robotkit.manipulation.FasteningPolicy;

/** Quantities must be compared against a policy qualified for that source. */
enum abstract ScrewTorqueSource(String) to String {
  var MeasuredSpindle = "measured-spindle";
  var Actuator = "actuator";
  var ProcessModel = "process-model";
}

/** Actual screw motion relative to its threaded member and tool-owner stop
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

typedef ScrewFasteningSample = {
  var sequence:String;
  var receivedClock:String;
  var receivedAt:Float;
  var torqueSource:ScrewTorqueSource;
  var observation:FasteningObservation;
}

typedef ScrewFasteningReceipt = {var clockId:String; var receivedAt:Float;}

/** Passive bridge from exactly-once shared device acquisitions to independent
 * clamp-retention acceptance. Owns no outputs and cannot acknowledge drive stop.
 * Hardware and simulation producers must supply actual joint observations;
 * feed stroke and controller OK are deliberately unused.
 */
class ScrewFasteningEvidence {
  final monitor:FasteningAcceptance;
  final torqueSource:ScrewTorqueSource;
  final samples:Array<ScrewFasteningSample> = [];
  var sequence:Int64 = Int64.ofInt(0);
  public var phase(get,never):FasteningPhase;
  function get_phase():FasteningPhase return monitor.phase;
  public var failure(get,never):Null<String>;
  function get_failure():Null<String> return monitor.failure;

  public function new(policy:FasteningPolicy,fastenerId:String,torqueSource:ScrewTorqueSource) {
    if (torqueSource == null || ["measured-spindle","actuator","process-model"].indexOf(torqueSource) < 0)
      throw "Fastening evidence needs an explicit qualified torque source";
    monitor=new FasteningAcceptance(policy,fastenerId);
    this.torqueSource=torqueSource;
  }

  /** Receipt time must be in the acquisition clock, not replay time.
   * Repeated frames must be filtered by their owner; a repeated sequence here
   * cannot count as another observed settling interval.
   */
  public function observe(acquired:ScrewdriverAcquisition,joint:ScrewJointAcquisition,
      actualTorqueSource:ScrewTorqueSource,receipt:ScrewFasteningReceipt):FasteningPhase {
    if (monitor.stopped()) return phase;
    if (acquired == null || !ScrewdriverSensor.valid(acquired.values) ||
        acquired.clockId == null || acquired.clockId.length == 0 || acquired.clockId == "unspecified" ||
        !Math.isFinite(acquired.acquiredAt) || acquired.acquiredAt < 0 ||
        Int64.compare(acquired.sequence,sequence) <= 0)
      return monitor.refuse("Fastening screwdriver acquisition invalid or repeated");
    if (receipt == null || receipt.clockId != acquired.clockId)
      return monitor.refuse("Fastening receipt clock differs from the acquisition clock");
    if (actualTorqueSource != torqueSource)
      return monitor.refuse("Fastening torque provenance differs from the qualified policy");
    var reading=ScrewdriverSensor.reading(acquired.values);
    if (reading.result != robotkit.tool.ScrewdriverContract.NONE && reading.result != robotkit.tool.ScrewdriverContract.OK)
      return monitor.refuse('Fastening controller refused: ${ScrewdriverSensor.faultMessage(reading.result)}');
    if (joint == null) return monitor.refuse("Fastening joint observation unavailable");
    if (joint.clockId != acquired.clockId || joint.acquiredAt != acquired.acquiredAt)
      return monitor.refuse("Fastening joint and screwdriver acquisitions are not synchronized");
    if (joint.advanceM == null || joint.axialSpeedMps == null)
      return monitor.refuse("Fastening relative screw motion unavailable");
    if (joint.clampForceN == null) return monitor.refuse("Fastening clamp measurement unavailable");
    if (joint.driveStopped == null) return monitor.refuse("Fastening drive-stop acknowledgement unavailable");
    var observation:FasteningObservation={sourceClock:acquired.clockId,fastenerId:joint.fastenerId,
      timeSeconds:acquired.acquiredAt,present:joint.present,angleRad:reading.angle,
      driveStopped:cast joint.driveStopped,
      angularSpeedRadps:reading.speed,advanceM:cast joint.advanceM,axialSpeedMps:cast joint.axialSpeedMps,
      torqueNm:reading.torqueNm,clampForceN:cast joint.clampForceN};
    sequence=acquired.sequence;
    var next=monitor.observe(observation,receipt.receivedAt);
    if (next != Failed) samples.push({sequence:Int64.toStr(sequence),receivedClock:receipt.clockId,
      receivedAt:receipt.receivedAt,torqueSource:actualTorqueSource,observation:observation});
    return next;
  }

  /** Detached evidence includes live receipt time; replay cannot prove freshness
   * by assigning acquisition time to now. A failed/incomplete bridge is not a
   * recipe result, even when the controller reports OK.
   */
  public function snapshot():Array<ScrewFasteningSample> return [for (sample in samples) {
    var s=sample.observation;
    {sequence:sample.sequence,receivedClock:sample.receivedClock,receivedAt:sample.receivedAt,torqueSource:sample.torqueSource,
      observation:{sourceClock:s.sourceClock,fastenerId:s.fastenerId,timeSeconds:s.timeSeconds,present:s.present,
        driveStopped:s.driveStopped,
        angleRad:s.angleRad,advanceM:s.advanceM,angularSpeedRadps:s.angularSpeedRadps,axialSpeedMps:s.axialSpeedMps,
        torqueNm:s.torqueNm,clampForceN:s.clampForceN}}
  }];

  /** Only a completed live evaluator can provide a trace for recipe replay.
   * Keep snapshot() alongside it to retain receipt and torque provenance.
   */
  public function acceptedObservations():Array<FasteningObservation> {
    if (phase != Complete) throw 'Fastening evidence is not accepted: $failure';
    return [for (sample in snapshot()) sample.observation];
  }
}
