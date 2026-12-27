package robotkit.tool;

import robotkit.core.SensorFrame;
import std.Int64;

/** Controller time and its complete input image; the input frames retain their acquisition times. */
typedef ChangerFeedbackImage = {
  var sourceClockId:String;
  var sourceTimestampNs:Int64;
  var frames:Array<SensorFrame>;
}

/** The same measured lock/identity input contract for physical controllers and simulation. */
class ClockedChangerLock implements ChangerLock {
  final lockedInput:String;
  final identityInputs:Array<String>;
  final identities:Map<Int, String> = new Map();
  final maximumAgeNs:Int64;
  final readImage:() -> ChangerFeedbackImage;
  final command:(Bool, Int64) -> Void;
  var previous:Null<ChangerLockObservation>;
  var previousSequence:Null<Int64>;
  var previousCode:Int = 0;
  var controllerClock:Null<String>;
  var controllerTime:Null<Int64>;

  public function new(lockedInput:String,
      identityInputs:Array<String>,
      identities:Map<Int, String>,
      maximumAgeNs:Int64,
      readImage:() -> ChangerFeedbackImage,
      command:(Bool, Int64) -> Void) {
    if (lockedInput == null || lockedInput == "" || identityInputs == null || identityInputs.length < 1
      || identityInputs.length > 16 || identities == null || maximumAgeNs == null
      || Int64.compare(maximumAgeNs, Int64.ofInt(0)) <= 0 || readImage == null
      || command == null) {
      throw "Changer I/O needs commissioned inputs, identities, clock and freshness bound";
    }
    var names = new Map<String, Bool>();
    names.set(lockedInput, true);
    for (input in identityInputs) {
      if (input == null || input == ""
        || names.exists(input)) {
        throw "Changer feedback input names must be distinct";
      }
      names.set(input, true);
    }
    var toolIds = new Map<String, Bool>();
    for (code => value in identities) {
      var id = value;
      if (code <= 0 || code >= (1 << identityInputs.length) || id == null || id == ""
        || toolIds.exists(id)) {
        throw "Changer identities need unique nonzero codes and tool names";
      }
      this.identities.set(code, id);
      toolIds.set(id, true);
    }
    if (!this.identities.iterator().hasNext()) throw "Changer I/O has no commissioned tool identities";
    this.lockedInput = lockedInput;
    this.identityInputs = identityInputs.copy();
    this.maximumAgeNs = maximumAgeNs;
    this.readImage = readImage;
    this.command = command;
  }

  public function lock(timestampNs:Int64):Void command(true, timestampNs);

  public function unlock(timestampNs:Int64):Void command(false, timestampNs);

  public function observation():ChangerLockObservation {
    var image = readImage();
    if (image == null || image.frames == null || image.sourceClockId == null || image.sourceClockId == ""
      || image.sourceClockId == "unspecified" || image.sourceTimestampNs == null
      || Int64.compare(image.sourceTimestampNs, Int64.ofInt(0)) < 0) {
      throw "Changer feedback is missing its controller clock/input image";
    }
    var clock = controllerClock, time = controllerTime;
    if (clock != null
      && clock != image.sourceClockId) {
      throw "Changer feedback has the wrong source clock after controller restart";
    }
    if (time != null
      && Int64.compare(image.sourceTimestampNs, time) < 0) {
      throw "Changer controller acquisition clock moved backwards";
    }
    controllerClock = image.sourceClockId;
    controllerTime = image.sourceTimestampNs;
    var names = [lockedInput].concat(identityInputs), frames = new Map<String, SensorFrame>();
    for (frame in image.frames) {
      if (frame != null && names.contains(frame.sensorId)) {
        if (frames.exists(frame.sensorId)) throw 'Changer feedback has conflicting duplicate input "${frame.sensorId}"';
        frames.set(frame.sensorId, frame);
      }
    }
    var reference:Null<SensorFrame> = null;
    var bits:Array<Bool> = [];
    for (name in names) {
      var frame = frames.get(name);
      if (frame == null) throw 'Changer feedback is missing input "$name"';
      var digital = switch frame.kind {
        case "digital_input", "presence_input", "joint_switch", "at_speed", "brake_released":
          true;
        case _:
          false;
      };
      if (!digital || frame.values.length != 1
        || (frame.values.get(0) != 0.0 && frame.values.get(0) != 1.0)) {
        throw 'Changer feedback input "$name" is not a measured digital value';
      }
      if (frame.sourceClockId
        != image.sourceClockId) {
        throw 'Changer feedback input "$name" has the wrong source clock';
      }
      if (Int64.compare(frame.sequence, Int64.ofInt(0)) < 0
        || Int64.compare(frame.sourceTimestampNs, Int64.ofInt(0)) < 0
        || Int64.compare(frame.sourceTimestampNs, image.sourceTimestampNs) > 0) {
        throw 'Changer feedback input "$name" has an invalid acquisition clock';
      }
      if (Int64.compare(Int64.sub(image.sourceTimestampNs, frame.sourceTimestampNs), maximumAgeNs) > 0)
        throw 'Changer feedback input "$name" is stale';
      if (reference != null && (Int64.compare(frame.sequence, reference.sequence) != 0
        || Int64.compare(frame.sourceTimestampNs, reference.sourceTimestampNs) != 0)) {
        throw "Changer feedback has conflicting lock/identity acquisitions";
      }
      reference = frame;
      bits.push(frame.values.get(0) == 1.0);
    }
    if (reference == null) throw "Changer feedback has no acquisition";
    var code = 0;
    for (index in 0...identityInputs.length) {
      if (bits[index + 1]) code |= 1 << index;
    }
    var toolId = code == 0 ? null : identities.get(code);
    if (code != 0 && toolId == null) throw 'Changer feedback has unknown tool identity code $code';
    if (bits[0] && code == 0) throw "Changer feedback conflicts: locked with an empty tool identity";
    var last = previous, sequence = previousSequence;
    if (last != null && sequence != null) {
      if (last.sourceClockId != reference.sourceClockId
        || Int64.compare(reference.sourceTimestampNs, last.sourceTimestampNs) < 0
        || Int64.compare(reference.sequence, sequence) < 0) {
        throw "Changer feedback acquisition clock/sequence moved backwards";
      }
      if (Int64.compare(reference.sequence, sequence) == 0
        && (Int64.compare(reference.sourceTimestampNs, last.sourceTimestampNs) != 0 || bits[0] != last.locked
        || code != previousCode)) {
        throw "Changer feedback conflicts with its preceding acquisition";
      }
    }
    var result:ChangerLockObservation = {
      locked: bits[0],
      toolId: toolId,
      sourceClockId: reference.sourceClockId,
      sourceTimestampNs: reference.sourceTimestampNs
    };
    previous = result;
    previousSequence = reference.sequence;
    previousCode = code;
    return {
      locked: result.locked,
      toolId: result.toolId,
      sourceClockId: result.sourceClockId,
      sourceTimestampNs: result.sourceTimestampNs
    };
  }
}
