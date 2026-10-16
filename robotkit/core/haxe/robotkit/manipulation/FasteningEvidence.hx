package robotkit.manipulation;

import haxe.Int64;

/** Quantities must be compared against a policy qualified for that source. */
enum abstract FasteningTorqueSource(String) to String {
  var MeasuredSpindle = "measured-spindle";
  var Actuator = "actuator";
  var ProcessModel = "process-model";
}

/** One acquisition, including its actual receipt in the same declared clock.
 * Decimal sequence strings preserve all 64 bits in JSON production records.
 */
typedef FasteningAcquisition = {
  var domain:String;
  var sequence:String;
  var receivedClock:String;
  var receivedAt:Float;
  var torqueSource:FasteningTorqueSource;
  var observation:FasteningObservation;
}

/** The same passive validation at live receipt and at evidence replay.
 * Producers establish clock synchronization and identity; this boundary never
 * relabels clocks or replaces a receipt timestamp with acquisition time.
 */
class FasteningEvidence {
  final monitor:FasteningAcceptance;
  final torqueSource:FasteningTorqueSource;
  final domain:String;
  final samples:Array<FasteningAcquisition> = [];
  var sequence:Int64 = Int64.ofInt(0);
  var receivedAt:Null<Float>;
  public var phase(get,never):FasteningPhase;
  function get_phase():FasteningPhase return monitor.phase;
  public var failure(get,never):Null<String>;
  function get_failure():Null<String> return monitor.failure;

  public static function parseTorqueSource(value:String):FasteningTorqueSource {
    if (["measured-spindle","actuator","process-model"].indexOf(value) < 0)
      throw "Fastening evidence needs an explicit qualified torque source";
    return cast value;
  }

  public function new(policy:FasteningPolicy,fastenerId:String,torqueSource:FasteningTorqueSource,domain:String) {
    parseTorqueSource(torqueSource);
    if (["simulation","physical"].indexOf(domain) < 0)
      throw "Fastening evidence needs a simulation or physical domain";
    if (domain == "physical" && torqueSource == ProcessModel)
      throw "Physical fastening acceptance cannot use simulation process-model torque";
    this.domain=domain;this.torqueSource=torqueSource;
    monitor=new FasteningAcceptance(policy,fastenerId);
  }
  public function refuse(reason:String):FasteningPhase return monitor.refuse(reason);

  public function observe(sample:FasteningAcquisition):FasteningPhase {
    if (monitor.stopped()) return phase;
    if (sample == null || sample.observation == null) return refuse("Fastening acquisition unavailable");
    sample=copy(sample);
    if (sample.domain != domain) return refuse("Fastening evidence domain differs from the assembly run");
    if (sample.torqueSource != torqueSource) return refuse("Fastening torque provenance differs from the qualified policy");
    var observation=sample.observation;
    if (!Math.isFinite(observation.timeSeconds) || observation.timeSeconds < 0)
      return refuse("Fastening acquisition time invalid");
    if (observation.sourceClock == null || observation.sourceClock.length == 0 || observation.sourceClock == "unspecified" ||
        sample.receivedClock != observation.sourceClock)
      return refuse("Fastening receipt clock differs from the acquisition clock");
    if (receivedAt != null && sample.receivedAt < cast(receivedAt,Float))
      return refuse("Fastening receipt time moved backwards");
    var next:Int64;
    try {
      next=Int64.parseString(sample.sequence);
      if (Int64.toStr(next) != sample.sequence || Int64.compare(next,sequence) <= 0)
        return refuse("Fastening acquisition sequence invalid or repeated");
    } catch (_:Dynamic) {return refuse("Fastening acquisition sequence invalid or repeated");}
    sequence=next;
    var phase=monitor.observe(observation,sample.receivedAt);
    if (phase != Failed) {receivedAt=sample.receivedAt;samples.push(sample);}
    return phase;
  }
  public static function copy(sample:FasteningAcquisition):FasteningAcquisition {
    var s=sample.observation;
    return {domain:sample.domain,sequence:sample.sequence,receivedClock:sample.receivedClock,
      receivedAt:sample.receivedAt,torqueSource:sample.torqueSource,
      observation:{sourceClock:s.sourceClock,fastenerId:s.fastenerId,timeSeconds:s.timeSeconds,present:s.present,
        driveStopped:s.driveStopped,angleRad:s.angleRad,advanceM:s.advanceM,angularSpeedRadps:s.angularSpeedRadps,
        axialSpeedMps:s.axialSpeedMps,torqueNm:s.torqueNm,clampForceN:s.clampForceN}};
  }
  public function snapshot():Array<FasteningAcquisition> return [for (sample in samples) copy(sample)];
  public function acceptedObservations():Array<FasteningObservation> {
    if (phase != Complete) throw 'Fastening evidence is not accepted: $failure';
    return [for (sample in snapshot()) sample.observation];
  }
  public static function replay(policy:FasteningPolicy,fastenerId:String,torqueSource:FasteningTorqueSource,
      domain:String,samples:Array<FasteningAcquisition>):FasteningEvidence {
    if (samples == null || samples.length == 0) throw "Fastening needs acquired process evidence";
    var evidence=new FasteningEvidence(policy,fastenerId,torqueSource,domain);
    for (sample in samples) {
      if (evidence.phase == Complete) throw "Fastening evidence has trailing acquisitions";
      if (evidence.observe(sample) == Failed) throw 'Fastening evidence refused: ${evidence.failure}';
    }
    if (evidence.phase != Complete) throw 'Fastening evidence incomplete: ${evidence.phase}';
    return evidence;
  }
}
