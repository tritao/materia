import materia.process.pressbrake.PressBrakeAlarm;
import materia.process.pressbrake.PressBrakeChannels;
import materia.process.pressbrake.PressBrakeCommand;
import materia.process.pressbrake.PressBrakeInput;
import materia.process.pressbrake.PressBrakeInterface;
import materia.process.pressbrake.PressBrakeOutputs;
import materia.process.pressbrake.PressBrakePhase;

/** Controller-image tests independent of flow speeds and simulation backends. */
class PressBrakeInterfaceTests {
  static var assertions:Int = 0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function fresh():PressBrakeInterface return PressBrakeInterface(0.05);

  static function tick(fsm:PressBrakeInterface, image:PressImage):PressBrakeOutputs
    return fsm.update(image.sample(), 0.01);

  static function fault(output:PressBrakeOutputs, expected:PressBrakeAlarm, message:String):Void {
    check(output.alarm == expected && output.phase == Fault && output.command == Hold && !output.ready,
      message + ': ${output.alarm}');
  }

  static function clamp(fsm:PressBrakeInterface, image:PressImage, only:Bool = false):PressBrakeOutputs {
    image.requestStroke = !only;
    image.requestClampOnly = only;
    var output = tick(fsm, image);
    check(output.command == CloseToClamp && !output.clamping, "valid registration starts approach");
    image.atTop = false;
    image.atClamp = true;
    image.decompressed = false;
    image.ramPositionMm = 78.5;
    output = tick(fsm, image);
    check(output.clamping && output.retractBackgauge == !only && output.command == Hold,
      "clamp-only retains registration; a stroke requests backgauge withdrawal at the measured pinch point");
    return output;
  }

  static function bottom(fsm:PressBrakeInterface, image:PressImage):PressBrakeOutputs {
    var output = clamp(fsm, image);
    image.backgaugeWithdrawn = true;
    image.axesInPosition = false;
    // Registration is no longer required after the press takes ownership.
    image.fingerLeft = false;
    image.fingerRight = false;
    image.holding = false;
    output = tick(fsm, image);
    check(output.command == CloseToDepth && output.phase == Working,
      "working stroke waits for measured gauge withdrawal");
    image.atClamp = false;
    image.atBottom = true;
    image.ramPositionMm = 83;
    output = tick(fsm, image);
    check(output.phase == Bottom && output.atBottom && output.command == Hold, "bottom feedback stops closing");
    return output;
  }

  static function timeout(fsm:PressBrakeInterface, image:PressImage, expected:PressBrakeAlarm):Void {
    var output = tick(fsm, image);
    for (_ in 0...6) output = tick(fsm, image);
    fault(output, expected, "each unacknowledged phase reaches its named timeout");
  }

  static function extraction(fsm:PressBrakeInterface, image:PressImage):PressBrakeOutputs {
    var output = bottom(fsm, image);
    image.requestStroke = false;
    image.holding = true;
    image.clear = false;
    image.holdAfterDecompression = true;
    image.requestOpen = true;
    output = tick(fsm, image);
    check(output.phase == Decompressing && output.command == Decompress,
      "extraction still waits for measured unloading");
    image.atBottom = false;
    image.decompressed = true;
    image.ramPositionMm = 82.4;
    output = tick(fsm, image);
    check(output.phase == AwaitingExtraction && output.command == Hold && output.decompressed && !output.clamping
      && !output.atTop && !output.ready,
      "a requested extraction holds the unloaded ram without claiming top or press ownership");
    return output;
  }

  static function extractionChecks():Void {
    var image = PressImage();
    var fsm = fresh();
    var output = extraction(fsm, image);
    image.holdAfterDecompression = false;
    check(tick(fsm, image).phase == AwaitingExtraction, "dropping extraction hold alone cannot open the press");
    image.clear = true;
    output = tick(fsm, image);
    check(output.phase == Opening && output.command == Open, "fresh clearance releases the decompression hold");
    image.atTop = true;
    image.ramPositionMm = 0;
    check(tick(fsm, image).phase == Idle, "extraction return still needs the real top switch");
    image = PressImage();
    fsm = fresh();
    output = extraction(fsm, image);
    image.clear = true;
    check(tick(fsm, image).command == Open,
      "fresh clearance resumes the latched return mode without changing the program");
    for (condition in 0...7) {
      image = PressImage();
      fsm = fresh();
      output = extraction(fsm, image);
      var expected:PressBrakeAlarm = None;
      switch condition {
        case 0:
          image.safetyReady = false;
          expected = SafetyInterlock;
        case 1:
          image.holding = false;
          expected = RobotHoldLost;
        case 2:
          image.decompressed = false;
          expected = OpenInterlock;
        case 3:
          image.depthStopInPosition = false;
          expected = PositioningLost;
        case 4:
          image.programStep = 1;
          expected = ProgramChanged;
        case 5:
          image.configuredStep = 1;
          expected = ProgramChanged;
        case 6:
          image.requestStroke = true;
          expected = Busy;
      }
      fault(tick(fsm, image), expected, "extraction interlocks stop with neutral valves");
    }
    image = PressImage();
    fsm = fresh();
    output = extraction(fsm, image);
    timeout(fsm, image, ExtractionTimeout);
    image = PressImage();
    fsm = fresh();
    output = bottom(fsm, image);
    image.requestStroke = false;
    image.requestOpen = true;
    image.holding = true;
    image.holdAfterDecompression = true;
    tick(fsm, image);
    image.holdAfterDecompression = false;
    image.clear = true;
    image.decompressed = true;
    image.atBottom = false;
    check(tick(fsm, image).phase == AwaitingExtraction, "the requested return mode is latched before decompression");
    check(tick(fsm, image).command == Hold, "clearance asserted before the hold acknowledgement is stale");
    image.clear = false;
    tick(fsm, image);
    image.clear = true;
    check(tick(fsm, image).command == Open, "clearance must rise after the extraction hold is acknowledged");
    image = PressImage();
    fsm = fresh();
    output = bottom(fsm, image);
    image.requestStroke = false;
    image.requestOpen = true;
    image.holding = true;
    tick(fsm, image);
    image.holdAfterDecompression = true;
    fault(tick(fsm, image), OpenInterlock, "an unlatched late extraction request cannot change a running return");
    for (code in 0...22) {
      final alarm = PressBrakeChannels.alarmFromCode(code);
      check(alarm != null && PressBrakeChannels.alarmCode(alarm) == code,
        "press alarm codes retain their stable wire values");
    }
    check(PressBrakeChannels.alarmCode(ExtractionTimeout) == 21, "extraction timeout has its own named wire alarm");
  }

  static function stationaryExtractionChecks():Void {
    var image = PressImage();
    var fsm = fresh();
    image.ramStationary = false;
    var output = extraction(fsm, image);
    check(!output.extractionReady, "unloading alone does not establish measured standstill");
    image.clear = true;
    output = tick(fsm, image);
    check(output.phase == AwaitingExtraction && output.command == Hold && !output.extractionReady,
      "clearance during residual ram motion cannot resume opening");
    image.ramStationary = true;
    output = tick(fsm, image);
    check(output.extractionReady && output.phase == AwaitingExtraction,
      "a held early clearance cannot consume the first standstill acknowledgement");
    image.clear = false;
    tick(fsm, image);
    image.clear = true;
    check(tick(fsm, image).command == Open, "clearance must rise after measured extraction readiness");

    image = PressImage();
    fsm = fresh();
    image.ramStationary = false;
    output = extraction(fsm, image);
    image.ramStationary = true;
    image.clear = true;
    check(tick(fsm, image).phase == AwaitingExtraction,
      "clearance on the first stationary scan precedes the published readiness acknowledgement");
    image.clear = false;
    tick(fsm, image);
    image.clear = true;
    image.holding = false;
    check(tick(fsm, image).command == Open, "fresh checked clearance permits releasing an already extracted part");

    image = PressImage();
    fsm = fresh();
    output = extraction(fsm, image);
    check(output.extractionReady && !output.atTop,
      "stationary unloading acknowledges extraction without inventing top");
    image.ramStationary = false;
    output = tick(fsm, image);
    fault(output, ExtractionHoldLost, "motion after acknowledged hold is a named neutral-valve fault");
    check(!output.extractionReady, "a failed hold cannot retain extraction readiness");

    image = PressImage();
    fsm = fresh();
    image.ramStationary = false;
    output = extraction(fsm, image);
    image.holding = false;
    image.clear = true;
    fault(tick(fsm, image), RobotHoldLost, "early clearance cannot excuse loss of material ownership");
    image = PressImage();
    fsm = fresh();
    image.ramStationary = false;
    output = extraction(fsm, image);
    timeout(fsm, image, ExtractionTimeout);
    image = PressImage();
    fsm = fresh();
    output = bottom(fsm, image);
    image.requestStroke = false;
    image.requestOpen = true;
    image.holdAfterDecompression = true;
    image.holding = true;
    output = tick(fsm, image);
    check(output.phase == Decompressing, "the robot re-establishes its grip before requesting an extraction return");
    image.holding = false;
    image.clear = true;
    fault(tick(fsm, image), RobotHoldLost, "clearance during decompression cannot excuse lost ownership");
    final unknown = PressBrakeInput({
      requestStroke: false,
      requestClampOnly: false,
      requestOpen: false,
      programStep: 0,
      clear: false,
      holding: true,
      faultReset: false,
      safetyReady: true,
      fingerLeft: true,
      fingerRight: true,
      configuredStep: 0,
      axesInPosition: true,
      depthStopInPosition: true,
      backgaugeWithdrawn: false,
      atTop: true,
      atClamp: false,
      atBottom: false,
      decompressed: true,
      ramPositionMm: 0,
      holdAfterDecompression: true
    });
    check(!unknown.ramStationary, "an omitted standstill measurement remains unacknowledged");
    for (code in 0...23) {
      final alarm = PressBrakeChannels.alarmFromCode(code);
      check(alarm != null && PressBrakeChannels.alarmCode(alarm) == code,
        "standstill faults preserve existing alarm codes");
    }
    check(PressBrakeChannels.alarmCode(ExtractionHoldLost) == 22, "hold motion has a distinct five-bit wire code");
  }

  public static function main():Void run();

  public static function run():Void {
    assertions = 0;
    var image = PressImage();
    var fsm = fresh();
    var output = tick(fsm, image);
    check(output.ready && output.atTop && output.backgaugeInPosition && output.ramPositionMm == 0,
      "idle publishes the complete observed image");
    image.fingerLeft = true;
    image.fingerRight = false;
    output = tick(fsm, image);
    check(output.ready && output.fingerLeft && !output.fingerRight,
      "machine readiness does not fabricate both registration contacts");
    image.fingerLeft = false;
    image.fingerRight = true;
    output = tick(fsm, image);
    check(output.ready && !output.fingerLeft && output.fingerRight,
      "the controller preserves each measured finger independently");
    for (condition in 0...9) {
      image = PressImage();
      fsm = fresh();
      image.requestStroke = true;
      switch condition {
        case 0: image.axesInPosition = false;
        case 1: image.fingerLeft = false;
        case 2: image.fingerRight = false;
        case 3: image.holding = false;
        case 4: image.atTop = false;
        case 5: image.decompressed = false;
        case 6: image.programStep = 1;
        case 7: image.safetyReady = false;
        case 8: image.depthStopInPosition = false;
      }
      fault(tick(fsm, image), condition == 7 ? SafetyInterlock : StrokeInterlock, "every closing interlock is checked");
    }
    image = PressImage();
    fsm = fresh();
    image.requestStroke = true;
    image.requestClampOnly = true;
    fault(tick(fsm, image), ConflictingRequests, "simultaneous requests do not pick a winner");
    image = PressImage();
    fsm = fresh();
    image.requestOpen = true;
    fault(tick(fsm, image), OpenInterlock, "open is refused without a held clamp or completed bend");
    for (condition in 0...5) {
      image = PressImage();
      fsm = fresh();
      image.requestStroke = true;
      output = tick(fsm, image);
      switch condition {
        case 0: image.fingerLeft = false;
        case 1: image.holding = false;
        case 2: image.axesInPosition = false;
        case 3: image.configuredStep = 1;
        case 4: image.safetyReady = false;
      }
      final expected:PressBrakeAlarm = switch condition {
        case 0: RegistrationLost;
        case 1: RobotHoldLost;
        case 2: PositioningLost;
        case 3: ProgramChanged;
        case _: SafetyInterlock;
      };
      fault(tick(fsm, image), expected, "approach observations retain their failure cause");
    }
    image = PressImage();
    fsm = fresh();
    output = bottom(fsm, image);
    image.requestOpen = true;
    image.clear = true;
    output = tick(fsm, image);
    check(output.phase == Decompressing && output.command == Decompress, "open first requests decompression");
    image.decompressed = true;
    output = tick(fsm, image);
    check(output.phase == Opening && output.command == Open && output.retractBackgauge,
      "observed decompression permits opening");
    image.atBottom = false;
    image.atTop = true;
    output = tick(fsm, image);
    check(output.phase == Idle && output.command == Hold, "top feedback ends the stroke");
    image.axesInPosition = true;
    output = tick(fsm, image);
    check(output.ready && output.phase == Idle, "maintained request does not repeat a stroke");
    image.requestStroke = false;
    image.requestOpen = false;
    tick(fsm, image);
    image.requestStroke = true;
    image.fingerLeft = true;
    image.fingerRight = true;
    image.holding = true;
    check(tick(fsm, image).command == CloseToClamp, "fresh request can start the next stroke");

    image = PressImage();
    fsm = fresh();
    output = clamp(fsm, image, true);
    for (_ in 0...10) output = tick(fsm, image);
    check(output.phase == Clamped && output.alarm == None, "acknowledged clamp-only dwell does not expire");
    image.requestOpen = true;
    output = tick(fsm, image);
    check(output.command == Decompress, "held clamp accepts an open request");
    image = PressImage();
    fsm = fresh();
    output = clamp(fsm, image, true);
    image.requestClampOnly = false;
    image.holding = false;
    image.fingerLeft = false;
    image.fingerRight = false;
    output = tick(fsm, image);
    check(output.phase == Clamped && output.alarm == None,
      "the confirmed clamp carries stock during a deliberate robot regrip");
    image.holding = true;
    image.requestStroke = true;
    output = tick(fsm, image);
    check(output.phase == Withdrawing && output.alarm == None,
      "a fresh held stroke request resumes a clamp-only operation");
    image.backgaugeWithdrawn = true;
    image.axesInPosition = false;
    check(tick(fsm, image).phase == Working, "resumed bending waits for observed backgauge withdrawal");
    for (missing in 0...3) {
      image = PressImage();
      fsm = fresh();
      output = clamp(fsm, image, true);
      image.requestClampOnly = false;
      tick(fsm, image);
      if (missing == 0) image.holding = false;
      if (missing == 1) image.atClamp = false;
      if (missing == 2) image.decompressed = true;
      image.requestStroke = true;
      fault(tick(fsm, image), StrokeInterlock, "clamp resume requires a held tool and measured loaded clamp");
    }
    image = PressImage();
    fsm = fresh();
    output = clamp(fsm, image);
    image.requestStroke = false;
    tick(fsm, image);
    image.requestStroke = true;
    fault(tick(fsm, image), Busy, "a fresh stroke during a stroke is refused");

    image = PressImage();
    fsm = fresh();
    image.requestStroke = true;
    timeout(fsm, image, ClampTimeout);
    image = PressImage();
    fsm = fresh();
    output = clamp(fsm, image);
    timeout(fsm, image, WithdrawalTimeout);
    image = PressImage();
    fsm = fresh();
    output = clamp(fsm, image);
    image.backgaugeWithdrawn = true;
    output = tick(fsm, image);
    image.atClamp = false;
    timeout(fsm, image, DepthTimeout);
    image = PressImage();
    fsm = fresh();
    output = bottom(fsm, image);
    image.requestOpen = true;
    image.clear = true;
    timeout(fsm, image, DecompressionTimeout);
    image = PressImage();
    fsm = fresh();
    output = bottom(fsm, image);
    image.requestOpen = true;
    image.clear = true;
    tick(fsm, image);
    image.decompressed = true;
    timeout(fsm, image, OpenTimeout);

    image = PressImage();
    fsm = fresh();
    image.requestStroke = true;
    image.holding = false;
    output = tick(fsm, image);
    image.faultReset = true;
    fault(tick(fsm, image), StrokeInterlock, "reset with an asserted motion request is refused");
    image.requestStroke = false;
    image.clear = true;
    image.faultReset = false;
    tick(fsm, image);
    image.faultReset = true;
    output = tick(fsm, image);
    check(output.alarm == None && output.ready, "safe fresh reset clears the latched alarm");
    for (condition in 0...4) {
      image = PressImage();
      fsm = fresh();
      switch condition {
        case 0: image.atClamp = true;
        case 1: image.ramPositionMm = Math.NaN;
        case 2: image.programStep = -1;
        case 3: image.configuredStep = -1;
      }
      fault(tick(fsm, image), InvalidFeedback, "invalid feedback is diagnosed before motion");
    }
    image = PressImage();
    fsm = fresh();
    output = clamp(fsm, image);
    image.backgaugeWithdrawn = true;
    tick(fsm, image);
    image.depthStopInPosition = false;
    fault(tick(fsm, image), PositioningLost, "depth stop remains positioned during the working stroke");
    image = PressImage();
    fsm = fresh();
    output = bottom(fsm, image);
    image.requestOpen = true;
    fault(tick(fsm, image), OpenInterlock, "opening requires a held or clear robot");
    image = PressImage();
    fsm = fresh();
    output = clamp(fsm, image);
    image.requestOpen = true;
    check(tick(fsm, image).command == Decompress, "open can cancel a full stroke at the held pinch point");
    image = PressImage();
    fsm = fresh();
    output = bottom(fsm, image);
    image.requestOpen = true;
    image.clear = true;
    tick(fsm, image);
    image.decompressed = true;
    tick(fsm, image);
    image.decompressed = false;
    image.atBottom = false;
    image.atTop = true;
    check(tick(fsm, image).phase == Opening, "top alone does not acknowledge a still-pressurized return");
    for (point in 0...5) {
      image = PressImage();
      fsm = fresh();
      if (point == 0) {
        image.requestStroke = true;
        tick(fsm, image);
      } else if (point == 1) output = clamp(fsm, image, true);
      else if (point == 2) {
        output = clamp(fsm, image);
        image.backgaugeWithdrawn = true;
        tick(fsm, image);
      } else {
        output = bottom(fsm, image);
        image.requestOpen = true;
        image.clear = true;
        tick(fsm, image);
        if (point == 4) {
          image.decompressed = true;
          tick(fsm, image);
        }
      }
      image.safetyReady = false;
      fault(tick(fsm, image), SafetyInterlock, "safety loss holds every active hydraulic phase");
    }
    for (condition in 0...4) {
      image = PressImage();
      fsm = fresh();
      image.requestOpen = true;
      tick(fsm, image);
      image.requestOpen = false;
      image.faultReset = true;
      image.clear = true;
      switch condition {
        case 0: image.atTop = false;
        case 1: image.decompressed = false;
        case 2: image.clear = false;
        case 3: image.safetyReady = false;
      }
      fault(tick(fsm, image), OpenInterlock, "reset does not bypass any recovery interlock");
    }
    for (seconds in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      var rejected = false;
      try {
        PressBrakeInterface(seconds);
      } catch (_:Exception) rejected = true;
      check(rejected, "timeout configuration must be finite and positive");
      rejected = false;
      try {
        fresh().update(PressImage().sample(), seconds);
      } catch (_:Exception) rejected = true;
      check(rejected, "controller time must be finite and positive");
    }
    image = PressImage();
    fsm = fresh();
    image.programStep = 1;
    output = tick(fsm, image);
    check(output.phase == Positioning && !output.ready && output.command == Hold,
      "program selection waits for the positioned step without moving the ram");
    image.configuredStep = 1;
    image.axesInPosition = false;
    output = tick(fsm, image);
    check(output.phase == Positioning, "accepted program still waits for measured axes");
    image.axesInPosition = true;
    image.depthStopInPosition = false;
    output = tick(fsm, image);
    check(output.phase == Positioning, "positioning includes the depth stop independently");
    image.depthStopInPosition = true;
    output = tick(fsm, image);
    check(output.ready && output.phase == Idle, "positioned program acknowledges readiness");
    image = PressImage();
    fsm = fresh();
    image.axesInPosition = false;
    timeout(fsm, image, PositionTimeout);
    image = PressImage();
    fsm = fresh();
    image.programStep = 1;
    tick(fsm, image);
    image.programStep = 2;
    fault(tick(fsm, image), ProgramChanged, "pending positioning does not silently replace the selected step");
    image = PressImage();
    fsm = fresh();
    image.axesInPosition = false;
    tick(fsm, image);
    image.atTop = false;
    fault(tick(fsm, image), PositioningLost, "ram must remain open while the axes position");
    image = PressImage();
    fsm = fresh();
    fsm.trip(AxisMotionFailure);
    fsm.trip(RuntimeFailure);
    fault(tick(fsm, image), AxisMotionFailure, "hosting trips preserve the first named cause");
    final channels = PressBrakeChannels.declarations();
    var alarmSafe = false;
    var safeCode = 0;
    final bits = PressBrakeChannels.alarmCodeBits();
    for (channel in channels) {
      if (channel.id == PressBrakeChannels.ALARM) {
        switch channel.safeValue {
          case Digital(value): alarmSafe = value;
          case _: throw "Press alarm must be digital";
        }
      }
      final bit = bits.indexOf(channel.id);
      if (bit >= 0) {
        switch channel.safeValue {
          case Digital(on): if (on) safeCode |= 1 << bit;
          case _: throw "Press alarm code bits must be digital";
        }
      }
    }
    check(alarmSafe && safeCode == PressBrakeChannels.alarmCode(RuntimeFailure),
      "native safe outputs report a stopped press controller");
    extractionChecks();
    stationaryExtractionChecks();
    println('Press brake interface tests passed ($assertions assertions)');
  }
}

private class PressImage {
  public var requestStroke = false;
  public var requestClampOnly = false;
  public var requestOpen = false;
  public var holdAfterDecompression = false;
  public var ramStationary = true;
  public var programStep = 0;
  public var clear = false;
  public var holding = true;
  public var faultReset = false;
  public var safetyReady = true;
  public var fingerLeft = true;
  public var fingerRight = true;
  public var configuredStep = 0;
  public var axesInPosition = true;
  public var depthStopInPosition = true;
  public var backgaugeWithdrawn = false;
  public var atTop = true;
  public var atClamp = false;
  public var atBottom = false;
  public var decompressed = true;
  public var ramPositionMm = 0.0;

  public function new() {}

  public function sample():PressBrakeInput return PressBrakeInput({
    requestStroke: requestStroke,
    requestClampOnly: requestClampOnly,
    requestOpen: requestOpen,
    programStep: programStep,
    clear: clear,
    holding: holding,
    faultReset: faultReset,
    safetyReady: safetyReady,
    fingerLeft: fingerLeft,
    fingerRight: fingerRight,
    configuredStep: configuredStep,
    axesInPosition: axesInPosition,
    depthStopInPosition: depthStopInPosition,
    backgaugeWithdrawn: backgaugeWithdrawn,
    atTop: atTop,
    atClamp: atClamp,
    atBottom: atBottom,
    decompressed: decompressed,
    ramPositionMm: ramPositionMm,
    holdAfterDecompression: holdAfterDecompression,
    ramStationary: ramStationary
  });
}
