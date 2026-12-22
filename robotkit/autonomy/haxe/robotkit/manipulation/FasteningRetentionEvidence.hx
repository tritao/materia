package robotkit.manipulation;

import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;

/**
 * Measured tool/socket state from the acquisition's exact frame. Clearance
 * is signed axial separation of the qualified tool datum from the screw head.
 */
typedef FasteningWithdrawalObservation = {
  var sourceClock:String;
  var timeSeconds:Float;
  var sequence:String;
  var fastenerId:String;
  var toolId:String;
  var socketReleased:Bool;
  var clearanceM:Float;
}

typedef FasteningRetentionAcquisition = {
  var acquisition:FasteningAcquisition;
  var withdrawal:FasteningWithdrawalObservation;
}

/**
 * Passive continuation from an accepted drive stop. Observe continuously
 * through release and retreat, then require a fresh stable interval after
 * measured socket release AND qualified tool clearance. No actuator outputs.
 */
class FasteningRetentionEvidence {
  final monitor:FasteningAcceptance;
  final stream:FasteningAcquisitionStream;
  public final toolId:String;
  public final minimumClearanceM:Float;
  final samples:Array<FasteningRetentionAcquisition> = [];
  public var phase(get, never):FasteningPhase;
  function get_phase():FasteningPhase return monitor.phase;
  public var failure(get, never):Null<String>;
  function get_failure():Null<String> return monitor.failure;

  public function new(accepted:FasteningEvidence, toolId:String, minimumClearanceM:Float) {
    if (accepted == null || accepted.phase != Complete) throw "Withdrawal retention needs accepted drive-stop evidence";
    if (toolId == null || toolId.trim().length == 0 || toolId == "unspecified" || !Math.isFinite(minimumClearanceM)
      || minimumClearanceM <= 0)
      throw "Withdrawal retention needs an identified tool and qualified positive clearance";
    this.toolId = toolId;
    this.minimumClearanceM = minimumClearanceM;
    monitor = accepted.monitor.retention();
    stream = accepted.stream.fork();
  }

  public function observe(sample:FasteningRetentionAcquisition):FasteningPhase {
    if (monitor.stopped()) return phase;
    if (sample == null || sample.withdrawal == null) return monitor.refuse("Withdrawal observation unavailable");
    var acquisition:FasteningAcquisition;
    try acquisition = stream.observe(sample.acquisition) catch (error:Exception) {
      return monitor.refuse('$error');
    }
    var w = sample.withdrawal, o = acquisition.observation;
    if (w.sourceClock != o.sourceClock || !Math.isFinite(w.timeSeconds) || w.timeSeconds != o.timeSeconds
      || w.sequence != acquisition.sequence || w.fastenerId != monitor.fastenerId || w.toolId != toolId
      || !Math.isFinite(w.clearanceM))
      return monitor.refuse("Withdrawal identity, frame or measured clearance differs from the screw acquisition");
    if (!o.driveStopped) return monitor.refuse("Withdrawal retention requires continuously acknowledged zero drive");
    var result = monitor.observe(o, acquisition.receivedAt, w.socketReleased && w.clearanceM >= minimumClearanceM);
    if (result != Failed) samples.push(copy({acquisition: acquisition, withdrawal: w}));
    return result;
  }

  public static function copy(sample:FasteningRetentionAcquisition):FasteningRetentionAcquisition {
    var w = sample.withdrawal;
    return {
      acquisition: FasteningEvidence.copy(sample.acquisition),
      withdrawal: {
        sourceClock: w.sourceClock,
        timeSeconds: w.timeSeconds,
        sequence: w.sequence,
        fastenerId: w.fastenerId,
        toolId: w.toolId,
        socketReleased: w.socketReleased,
        clearanceM: w.clearanceM
      }
    };
  }

  public function snapshot():Array<FasteningRetentionAcquisition> return [for (sample in samples) copy(sample)];

  public static function replay(accepted:FasteningEvidence,
      toolId:String,
      minimumClearanceM:Float,
      samples:Array<FasteningRetentionAcquisition>):FasteningRetentionEvidence {
    if (samples == null || samples.length == 0) throw "Withdrawal retention needs continuous acquired evidence";
    var result = new FasteningRetentionEvidence(accepted, toolId, minimumClearanceM);
    for (sample in samples) {
      if (result.phase == Complete) throw "Withdrawal retention evidence has trailing acquisitions";
      if (result.observe(sample) == Failed) throw 'Withdrawal retention refused: ${result.failure}';
    }
    if (result.phase != Complete) throw "Withdrawal retention evidence incomplete";
    return result;
  }
}
