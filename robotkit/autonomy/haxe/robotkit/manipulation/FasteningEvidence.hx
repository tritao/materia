package robotkit.manipulation;

/** Quantities must be compared against a policy qualified for that source. */
enum abstract FasteningTorqueSource(String) to String {
  var MeasuredSpindle = "measured-spindle";
  var Actuator = "actuator";
  var ProcessModel = "process-model";
}

/**
 * One acquisition, including its actual receipt in the same declared clock.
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

/**
 * The same passive validation at live receipt and at evidence replay.
 * Producers establish clock synchronization and identity; this boundary never
 * relabels clocks or replaces a receipt timestamp with acquisition time.
 */
@:allow(robotkit.manipulation.FasteningRetentionEvidence)
class FasteningEvidence {
  final monitor:FasteningAcceptance;
  final stream:FasteningAcquisitionStream;
  final samples:Array<FasteningAcquisition> = [];
  public var phase(get, never):FasteningPhase;
  function get_phase():FasteningPhase return monitor.phase;
  public var failure(get, never):Null<String>;
  function get_failure():Null<String> return monitor.failure;

  public static function parseTorqueSource(value:String):FasteningTorqueSource {
    return switch value {
      case "measured-spindle": MeasuredSpindle;
      case "actuator": Actuator;
      case "process-model": ProcessModel;
      case _: throw "Fastening evidence needs an explicit qualified torque source";
    };
  }

  public function new(policy:FasteningPolicy,
      fastenerId:String,
      torqueSource:FasteningTorqueSource,
      domain:String) {
    monitor = new FasteningAcceptance(policy, fastenerId);
    stream = new FasteningAcquisitionStream(policy.maximumSampleAgeSeconds, torqueSource, domain);
  }

  public function refuse(reason:String):FasteningPhase return monitor.refuse(reason);

  public function observe(sample:FasteningAcquisition):FasteningPhase {
    if (monitor.stopped()) return phase;
    try sample = stream.observe(sample) catch (error:Exception) {
      return refuse('$error');
    }
    var observation = sample.observation;
    var nextPhase = monitor.observe(observation, sample.receivedAt);
    if (nextPhase != Failed) samples.push(sample);
    return nextPhase;
  }

  public static function copy(sample:FasteningAcquisition):FasteningAcquisition {
    var s = sample.observation;
    return {
      domain: sample.domain,
      sequence: sample.sequence,
      receivedClock: sample.receivedClock,
      receivedAt: sample.receivedAt,
      torqueSource: sample.torqueSource,
      observation: {
        sourceClock: s.sourceClock,
        fastenerId: s.fastenerId,
        timeSeconds: s.timeSeconds,
        present: s.present,
        driveStopped: s.driveStopped,
        angleRad: s.angleRad,
        advanceM: s.advanceM,
        angularSpeedRadps: s.angularSpeedRadps,
        axialSpeedMps: s.axialSpeedMps,
        torqueNm: s.torqueNm,
        clampForceN: s.clampForceN
      }
    };
  }

  public function snapshot():Array<FasteningAcquisition> return [for (sample in samples) copy(sample)];

  public function acceptedObservations():Array<FasteningObservation> {
    if (phase != Complete) throw 'Fastening evidence is not accepted: $failure';
    return [for (sample in snapshot()) sample.observation];
  }

  public static function replay(policy:FasteningPolicy,
      fastenerId:String,
      torqueSource:FasteningTorqueSource,
      domain:String,
      samples:Array<FasteningAcquisition>):FasteningEvidence {
    if (samples == null || samples.length == 0) throw "Fastening needs acquired process evidence";
    var evidence = new FasteningEvidence(policy, fastenerId, torqueSource, domain);
    for (sample in samples) {
      if (evidence.phase == Complete) throw "Fastening evidence has trailing acquisitions";
      if (evidence.observe(sample) == Failed) throw 'Fastening evidence refused: ${evidence.failure}';
    }
    if (evidence.phase != Complete) throw 'Fastening evidence incomplete: ${evidence.phase}';
    return evidence;
  }
}
