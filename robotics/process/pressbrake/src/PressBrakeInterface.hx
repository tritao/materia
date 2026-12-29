package materia.process.pressbrake;

/** Pure press-side handshake; progress follows observations, never nominal flow time. */
class PressBrakeInterface {
  var phase:PressBrakePhase = Idle;
  public private(set) var alarm:PressBrakeAlarm = None;
  var elapsed:Float = 0;
  var previous:Null<PressBrakeInput> = null;
  var step:Int = -1;
  var clampOnly:Bool = false;
  var extractionRequested:Bool = false;
  var extractionReadyPublished:Bool = false;

  public function new(public final requestTimeoutSeconds:Float) {
    if (!Math.isFinite(requestTimeoutSeconds) || requestTimeoutSeconds <= 0)
      throw "Press interface timeout must be finite and positive";
  }

  /** Consume one sampled image. A maintained request never starts a second stroke. */
  public function update(input:PressBrakeInput, dt:Float):PressBrakeOutputs {
    if (input == null || !Math.isFinite(dt) || dt <= 0)
      throw "Press interface needs finite positive controller time";
    final old = previous;
    final stroke = input.requestStroke && (old == null || !old.requestStroke);
    final clamp = input.requestClampOnly && (old == null || !old.requestClampOnly);
    final resume = stroke && phase == Clamped && clampOnly;
    final open = input.requestOpen && (old == null || !old.requestOpen);
    final reset = input.faultReset && (old == null || !old.faultReset);
    final clearance = input.clear && (old == null || !old.clear);
    final extractionClearance = clearance && phase == AwaitingExtraction && extractionReadyPublished
      && input.ramStationary;
    previous = input;
    final valid = Math.isFinite(input.ramPositionMm) && input.programStep >= 0 && input.configuredStep >= 0
      && !(input.atTop && (input.atClamp || input.atBottom)) && !(input.atClamp && input.atBottom);
    if (alarm == None && !valid) fail(InvalidFeedback);
    if (alarm == None && !input.safetyReady) fail(SafetyInterlock);
    if (alarm != None && reset && valid && input.safetyReady && input.atTop && input.decompressed && input.clear
      && !input.requestStroke && !input.requestClampOnly && !input.requestOpen) {
      alarm = None;
      begin(Idle);
      step = -1;
      extractionRequested = false;
    }
    if (alarm == None) {
      if ((stroke ? 1 : 0) + (clamp ? 1 : 0) + (open ? 1 : 0) > 1) fail(ConflictingRequests);
      else if (phase != Idle && (input.programStep != step || (phase != Positioning && input.configuredStep != step)))
        fail(ProgramChanged);
      else if (phase == Positioning && (!input.atTop || !input.decompressed)) fail(PositioningLost);
      else if ((phase == Decompressing || phase == Opening) && input.holdAfterDecompression && !extractionRequested)
        fail(OpenInterlock);
      else if (phase == AwaitingExtraction && !input.decompressed) fail(OpenInterlock);
      else if (phase == AwaitingExtraction && extractionReadyPublished && !input.ramStationary)
        fail(ExtractionHoldLost);
      else if ((phase == AwaitingExtraction || (phase == Decompressing && extractionRequested)) && !input.holding
        && !extractionClearance) {
        fail(RobotHoldLost);
      }
      else if (phase == ClosingToClamp && (!input.fingerLeft || !input.fingerRight)) fail(RegistrationLost);
      else if (phase == ClosingToClamp && !input.holding) fail(RobotHoldLost);
      else if (phase != Idle && phase != Positioning && !input.depthStopInPosition) fail(PositioningLost);
      else if ((phase == ClosingToClamp || phase == Clamped) && !input.axesInPosition) fail(PositioningLost);
      else if (phase != Idle && (stroke || clamp) && !resume) fail(Busy);
    }
    // A deliberate clamp-only regrip can resume the same configured stroke after the robot re-seals.
    if (alarm == None && resume) {
      if (!input.atClamp || input.decompressed || !input.holding) {
        fail(StrokeInterlock);
      }
      else {
        clampOnly = false;
        begin(Withdrawing);
      }
    } else if (alarm == None && (stroke || clamp)) {
      if (!input.atTop || !input.decompressed || !input.axesInPosition || !input.depthStopInPosition
        || input.programStep != input.configuredStep || !input.fingerLeft || !input.fingerRight || !input.holding) {
        fail(StrokeInterlock);
      }
      else {
        step = input.programStep;
        clampOnly = clamp;
        begin(ClosingToClamp);
      }
    }
    if (alarm == None && open) {
      if (!(((phase == Clamped || phase == Withdrawing) && input.atClamp) || (phase == Bottom && input.atBottom))
        || (!input.holding && !input.clear) || (input.holdAfterDecompression && !input.holding)) {
        fail(OpenInterlock);
      }
      else {
        extractionRequested = input.holdAfterDecompression;
        begin(Decompressing);
      }
    }
    if (alarm == None && phase == Idle && input.atTop && input.decompressed
      && (input.programStep != input.configuredStep || !input.axesInPosition || !input.depthStopInPosition)) {
      step = input.programStep;
      begin(Positioning);
    }
    if (alarm == None) {
      final entered = phase;
      switch phase {
        case Positioning:
          if (input.configuredStep == step && input.axesInPosition && input.depthStopInPosition) {
            begin(Idle);
            step = -1;
          }
        case ClosingToClamp:
          if (input.atClamp) begin(clampOnly ? Clamped : Withdrawing);
        case Withdrawing:
          if (input.backgaugeWithdrawn) begin(Working);
        case Working:
          if (input.atBottom) begin(Bottom);
        case Decompressing:
          if (input.decompressed) begin(extractionRequested ? AwaitingExtraction : Opening);
        case AwaitingExtraction:
          if (extractionClearance) begin(Opening);
        case Opening:
          if (input.atTop && input.decompressed) {
            begin(Idle);
            step = -1;
          }
        case _:
      }
      if (phase == entered && pending()) {
        elapsed += dt;
        if (elapsed >= requestTimeoutSeconds) fail(timeoutAlarm());
      }
    }
    final command:PressBrakeCommand = switch phase {
      case ClosingToClamp:
        CloseToClamp;
      case Working:
        CloseToDepth;
      case Decompressing:
        Decompress;
      case Opening:
        Open;
      case _:
        Hold;
    };
    final owned = phase == Clamped || phase == Withdrawing || phase == Working || phase == Bottom
      || phase == Decompressing;
    final extractionReady = alarm == None && phase == AwaitingExtraction && input.decompressed && input.ramStationary;
    extractionReadyPublished = extractionReady;
    return PressBrakeOutputs({
      phase: phase,
      alarm: alarm,
      command: command,
      ready: alarm == None && phase == Idle && input.atTop && input.decompressed && input.axesInPosition
        && input.depthStopInPosition && input.programStep == input.configuredStep,
      backgaugeInPosition: input.axesInPosition,
      atTop: input.atTop,
      clamping: owned,
      atBottom: input.atBottom,
      decompressed: input.decompressed,
      retractBackgauge: (owned && phase != Clamped) || phase == Opening,
      ramPositionMm: input.ramPositionMm,
      fingerLeft: input.fingerLeft,
      fingerRight: input.fingerRight,
      extractionReady: extractionReady
    });
  }

  /** Hosting faults enter the same latched hold state as an interlock failure. */
  public function trip(code:PressBrakeAlarm):Void {
    if (code == None) throw "A press trip needs a named failure";
    if (alarm == None) fail(code);
  }

  function begin(next:PressBrakePhase):Void {
    phase = next;
    elapsed = 0;
    extractionReadyPublished = false;
  }

  function fail(code:PressBrakeAlarm):Void {
    alarm = code;
    begin(Fault);
  }

  function pending():Bool return switch phase {
    case Positioning, ClosingToClamp, Withdrawing, Working, Decompressing, AwaitingExtraction, Opening:
      true;
    case _:
      false;
  };

  function timeoutAlarm():PressBrakeAlarm return switch phase {
    case Positioning:
      PositionTimeout;
    case ClosingToClamp:
      ClampTimeout;
    case Withdrawing:
      WithdrawalTimeout;
    case Working:
      DepthTimeout;
    case Decompressing:
      DecompressionTimeout;
    case AwaitingExtraction:
      ExtractionTimeout;
    case Opening:
      OpenTimeout;
    case _:
      None;
  };
}
