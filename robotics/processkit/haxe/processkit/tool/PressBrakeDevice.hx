package processkit.tool;

import motionkit.event.EventValue;
import processkit.pressbrake.PressBrakeChannels;
import processkit.pressbrake.PressBrakeRobotRequest;

/** The wired press image, without an inferred PLC phase or a fabricated ram reading. */
class PressBrakeFeedback {
  public final fingerLeft:Bool;
  public final fingerRight:Bool;
  public final ready:Bool;
  public final backgaugeInPosition:Bool;
  public final atTop:Bool;
  public final clamping:Bool;
  public final atBottom:Bool;
  public final decompressed:Bool;
  public final alarm:Bool;
  public final alarmCode:Int;
  public final ramPositionMm:Float;
  public final configuredStep:Int;
  public final extractionReady:Bool;

  public function new(ready:Bool,
      backgaugeInPosition:Bool,
      atTop:Bool,
      clamping:Bool,
      atBottom:Bool,
      decompressed:Bool,
      alarm:Bool,
      alarmCode:Int,
      ramPositionMm:Float,
      fingerLeft:Bool,
      fingerRight:Bool,
      configuredStep:Int = -1,
      extractionReady:Bool = false) {
    this.fingerLeft = fingerLeft;
    this.fingerRight = fingerRight;
    this.ready = ready;
    this.backgaugeInPosition = backgaugeInPosition;
    this.atTop = atTop;
    this.clamping = clamping;
    this.atBottom = atBottom;
    this.decompressed = decompressed;
    this.alarm = alarm;
    this.alarmCode = alarmCode;
    this.ramPositionMm = ramPositionMm;
    this.configuredStep = configuredStep;
    this.extractionReady = extractionReady;
  }
}

/** Works the press through its declared cabinet wires, never through ram actuator commands. */
class PressBrakeDevice {
  final input:(String) -> Null<EventValue>;
  final output:(String, EventValue) -> Void;
  final extraction:Bool;

  public function new(input:(String) -> Null<EventValue>, output:(String, EventValue) -> Void,
      extraction:Bool = false) {
    if (input == null || output == null) throw "Press handshake needs wired input and output callbacks";
    this.input = input;
    this.output = output;
    this.extraction = extraction;
  }

  public function feedback():PressBrakeFeedback {
    var code = 0, bits = PressBrakeChannels.alarmCodeBits();
    for (index in 0...bits.length) {
      if (digital(input, bits[index])) code |= 1 << index;
    }
    if (PressBrakeChannels.alarmFromCode(code) == null) throw "Press handshake has an invalid alarm code";
    var ram = analog(input, PressBrakeChannels.RAM_POSITION_MM);
    var configured = analog(input, PressBrakeChannels.CONFIGURED_STEP);
    if (configured < -1 || configured > 2147483647 || configured != Math.floor(configured))
      throw "Press handshake has an invalid configured program step";
    return new PressBrakeFeedback(digital(input, PressBrakeChannels.READY),
      digital(input, PressBrakeChannels.BACKGAUGE_IN_POSITION),
      digital(input, PressBrakeChannels.AT_TOP),
      digital(input, PressBrakeChannels.CLAMPING),
      digital(input, PressBrakeChannels.AT_BOTTOM),
      digital(input, PressBrakeChannels.DECOMPRESSED),
      digital(input, PressBrakeChannels.ALARM),
      code,
      ram,
      digital(input, PressBrakeChannels.FINGER_LEFT),
      digital(input, PressBrakeChannels.FINGER_RIGHT),
      configured.toInt(),
      extraction && digital(input, PressBrakeChannels.EXTRACTION_READY));
  }

  public function request(image:PressBrakeRobotRequest):Void {
    if (image == null || image.programStep < 0) throw "Press handshake needs a valid program step";
    output(PressBrakeChannels.PROGRAM_STEP, Analog(image.programStep));
    output(PressBrakeChannels.CLEAR, Digital(image.clear));
    output(PressBrakeChannels.HOLDING, Digital(image.holding));
    output(PressBrakeChannels.SAFETY_READY, Digital(image.safetyReady));
    output(PressBrakeChannels.FAULT_RESET, Digital(image.faultReset));
    output(PressBrakeChannels.REQUEST_CLAMP_ONLY, Digital(image.requestClampOnly));
    output(PressBrakeChannels.REQUEST_OPEN, Digital(image.requestOpen));
    output(PressBrakeChannels.REQUEST_STROKE, Digital(image.requestStroke));
  }

  /** Samples the robot-owned cabinet image for the press PLC, with the same strict wire types. */
  public static function requestFromInputs(input:(String) -> Null<EventValue>):PressBrakeRobotRequest {
    var step = analog(input, PressBrakeChannels.PROGRAM_STEP);
    if (step < 0 || step > 2147483647 || step != Math.floor(step))
      throw "Press handshake has an invalid program step";
    return new PressBrakeRobotRequest(digital(input, PressBrakeChannels.REQUEST_STROKE),
      digital(input, PressBrakeChannels.REQUEST_CLAMP_ONLY),
      digital(input, PressBrakeChannels.REQUEST_OPEN),
      step.toInt(),
      digital(input, PressBrakeChannels.CLEAR),
      digital(input, PressBrakeChannels.HOLDING),
      digital(input, PressBrakeChannels.FAULT_RESET),
      digital(input, PressBrakeChannels.SAFETY_READY));
  }

  static function digital(input:(String) -> Null<EventValue>, channel:String):Bool {
    return switch input(channel) {
      case Digital(value):
        value;
      case _:
        throw 'Press handshake input "$channel" needs a sampled digital value';
    };
  }

  static function analog(input:(String) -> Null<EventValue>, channel:String):Float {
    return switch input(channel) {
      case Analog(value):
        if (!Math.isFinite(value)) throw 'Press handshake input "$channel" is not finite';
        value;
      case _:
        throw 'Press handshake input "$channel" needs a sampled analog value';
    };
  }
}
