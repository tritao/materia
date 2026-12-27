package robotkit.manipulation;

import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;
import robotkit.manipulation.FasteningEvidence.FasteningTorqueSource;
import std.Int64;

/**
 * Acquisition provenance and continuity shared by drive and withdrawal gates.
 * Successful receipt advances this stream; it never supplies a measurement.
 */
class FasteningAcquisitionStream {
  final maximumAge:Float;
  final torqueSource:FasteningTorqueSource;
  final domain:String;
  var sequence:Int64 = Int64.ofInt(0);
  var receivedAt:Null<Float>;
  var acquisitionTime:Null<Float>;
  var clock:Null<String>;

  public function new(maximumAge:Float, torqueSource:FasteningTorqueSource, domain:String) {
    if (!Math.isFinite(maximumAge) || maximumAge <= 0) throw "Fastening acquisition age must be finite and positive";
    FasteningEvidence.parseTorqueSource(torqueSource);
    if ((switch domain {
      case "simulation" | "physical": false;
      default: true;
    })) {
      throw "Fastening evidence needs a simulation or physical domain";
    }
    if (domain == "physical" && torqueSource == ProcessModel)
      throw "Physical fastening acceptance cannot use simulation process-model torque";
    this.maximumAge = maximumAge;
    this.torqueSource = torqueSource;
    this.domain = domain;
  }

  public function fork():FasteningAcquisitionStream {
    var result = new FasteningAcquisitionStream(maximumAge, torqueSource, domain) {
      sequence,
      receivedAt,
      acquisitionTime,
      clock
    };
    return result;
  }

  public function observe(sample:FasteningAcquisition):FasteningAcquisition {
    if (sample == null || sample.observation == null) throw "Fastening acquisition unavailable";
    sample = FasteningEvidence.copy(sample);
    if (sample.domain != domain) throw "Fastening evidence domain differs from the assembly run";
    if (sample.torqueSource != torqueSource) throw "Fastening torque provenance differs from the qualified policy";
    var observation = sample.observation;
    if (!Math.isFinite(observation.timeSeconds) || observation.timeSeconds < 0)
      throw "Fastening acquisition time invalid";
    if (observation.sourceClock == null || observation.sourceClock == ""
      || observation.sourceClock == "unspecified" || sample.receivedClock != observation.sourceClock) {
      throw "Fastening receipt clock differs from the acquisition clock";
    }
    if (!Math.isFinite(sample.receivedAt) || sample.receivedAt < observation.timeSeconds
      || sample.receivedAt - observation.timeSeconds > maximumAge) {
      throw "Fastening feedback stale or invalid";
    }
    var lastReceived = receivedAt;
    if (lastReceived != null && sample.receivedAt < lastReceived) throw "Fastening receipt time moved backwards";
    var lastAcquisition = acquisitionTime;
    if (lastAcquisition != null && (clock != observation.sourceClock || observation.timeSeconds <= lastAcquisition
      || observation.timeSeconds - lastAcquisition > maximumAge)) {
      throw "Fastening feedback clock changed or discontinuous";
    }
    var next:Int64;
    try {
      next = Int64.parseString(sample.sequence);
      if (Int64.toStr(next) != sample.sequence || Int64.compare(next, sequence) <= 0)
        throw "Fastening acquisition sequence invalid or repeated";
    } catch (_:Exception) {
      throw "Fastening acquisition sequence invalid or repeated";
    }
    sequence = next;
    receivedAt = sample.receivedAt;
    acquisitionTime = observation.timeSeconds;
    clock = observation.sourceClock;
    return sample;
  }
}
