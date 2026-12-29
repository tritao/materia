package materia.machine.process.pressbrake;

import materia.machine.process.pressbrake.PressBrakeMachine.PressAxis;
import materia.machine.process.pressbrake.PressBrakeMachine.PressAxisTarget;
import materia.motion.event.EventValue;
import materia.process.pressbrake.PressBrakeAlarm;
import materia.process.pressbrake.PressBrakeChannels;
import materia.process.pressbrake.PressBrakeDevice;
import materia.process.pressbrake.PressBrakeInput;
import materia.process.pressbrake.PressBrakeInterface;
import materia.process.pressbrake.PressBrakeOutputs;
import materia.process.pressbrake.PressBrakeRobotRequest;
import materia.project.SceneArtifact.SceneArtifactPressBrake;
import materia.project.SceneArtifact.SceneArtifactPressBrakeStep;
import std.wire.JsonWire;
import std.wire.WireFailure;

/**
 * Hosts the press controller program on a machine's clock: step selection and axis positioning,
 * backgauge withdrawal, the declared unloading model, and the ram valve. Only this host writes the
 * ram coils. Robot requests arrive through the controller's wired inputs.
 */
class PressBrakeHost {
  final authored:SceneArtifactPressBrake;
  var logic:PressBrakeInterface;
  var request = PressBrakeRobotRequest();
  var selected:Int = 0;
  var configured:Int = -1;
  var positioning:Bool = false;
  var axisMoves:Array<Array<PressAxisTarget>> = [];
  var withdrawing:Bool = false;
  var wasClosing:Bool = false;
  var releaseFromMm:Null<Float> = null;
  var readyAt:Float;
  var standstill:Null<PressRamStandstill> = null;
  public private(set) var outputs:Null<PressBrakeOutputs> = null;
  /** Last complete measured image submitted to the controller logic. */
  public private(set) var inputs:Null<PressBrakeInput> = null;
  public private(set) var failure:Null<String> = null;

  public function new(authored:SceneArtifactPressBrake,
      final machine:PressBrakeMachine,
      final requests:(String) -> Null<EventValue>) {
    if (authored == null || machine == null || requests == null)
      throw "A hosted press controller needs its program, machine and wired request inputs";
    if (authored.fingerSwitches.length != 2) throw "A hosted press controller needs both finger switches";
    if ((authored.gaugeR != null) != machine.hasGaugeR()) throw "Press program and machine disagree on the R axis";
    this.authored = switch JsonWire.decode<SceneArtifactPressBrake>(JsonWire.encode(authored)) {
      case Ok(copied): copied;
      case Err(error): throw WireFailure(error);
    };
    final limits = this.authored.extraction;
    if (limits != null) {
      if (limits.stationarySeconds < 2 * machine.timestep() || !Math.isFinite(machine.ramReturnSpeedMmPerSecond())
        || limits.stationarySpeedMmPerSecond >= machine.ramReturnSpeedMmPerSecond()) {
        throw "Extraction standstill needs at least two controller scans and a speed below return travel";
      }
      standstill = PressRamStandstill(limits.stationarySpeedMmPerSecond,
        limits.stationarySeconds,
        this.authored.positionToleranceMm);
    }
    logic = PressBrakeInterface(this.authored.requestTimeoutSeconds);
    readyAt = machine.simulationTime() + machine.timestep();
    final clearance = this.authored.gaugeClearanceRmm;
    for (step in this.authored.steps) {
      if (step.holdAfterDecompression == true && standstill == null)
        throw "Press extraction needs configured measured standstill";
      bound(Depth, step.depthTravelMm);
      bound(GaugeX, step.gaugeXmm);
      bound(GaugeX, step.gaugeXmm + step.withdrawalMm);
      if (this.authored.gaugeR != null) bound(GaugeR, step.gaugeRmm);
      if (step.gaugeRmm < 0 && clearance == null) throw "Lowered R positioning needs an assembly clearance datum";
      if (step.depthTravelMm > machine.strokeMm()) throw "Press program exceeds hydraulic travel";
    }
    if (clearance != null) bound(GaugeR, clearance);
  }

  function bound(axis:PressAxis, mm:Float):Void {
    if (mm < machine.axisLowerMm(axis) || mm > machine.axisUpperMm(axis))
      throw 'Press program exceeds axis $axis travel';
  }

  function closeTo(actualMm:Float, targetMm:Float):Bool return Math.abs(actualMm - targetMm)
    <= authored.positionToleranceMm;

  function sensor(id:String):Null<Bool> {
    final value = machine.switchClosed(id);
    if (value == null) fail(InvalidFeedback, 'Press switch "$id" has no valid sampled feedback');
    return value;
  }

  function move(step:SceneArtifactPressBrakeStep, withdraw:Bool):Void {
    axisMoves = [];
    final clearance = authored.gaugeClearanceRmm;
    final route = !withdraw && authored.gaugeR != null && clearance != null
      ? PressGaugeRoute.registration(machine.axisMm(GaugeX), machine.axisMm(GaugeR), step, clearance)
      : [{x: step.gaugeXmm + (withdraw ? step.withdrawalMm : 0), r: step.gaugeRmm}];
    for (point in route) {
      final targets:Array<PressAxisTarget> = [
        PressAxisTarget(axis: Depth, mm: step.depthTravelMm),
        PressAxisTarget(axis: GaugeX, mm: point.x)
      ];
      if (authored.gaugeR != null) targets.push(PressAxisTarget(axis: GaugeR, mm: point.r));
      axisMoves.push(targets);
    }
    advanceMove();
    positioning = true;
  }

  function advanceMove():Void {
    final next = axisMoves.shift();
    if (next == null) throw "Press positioning route has no next axis move";
    machine.moveAxes(next, authored.positionToleranceMm);
  }

  /** Runs before each machine tick. */
  public function feed():Void {
    if (failure != null) return;
    try request = PressBrakeDevice.requestFromInputs(requests) catch (error:Exception) {
      fail(InvalidFeedback, 'Press robot request image: $error');
      return;
    }
    machine.sample();
    final fault = machine.runtimeFault();
    if (fault != null) {
      fail(RuntimeFailure, 'Press runtime: $fault');
      return;
    }
    if (request.programStep < 0 || request.programStep >= authored.steps.length) {
      fail(InvalidProgramStep, 'Unknown press program step ${request.programStep}');
      return;
    }
    final axes = [Depth, GaugeX].concat(authored.gaugeR == null ? [] : [GaugeR]);
    if (!Math.isFinite(machine.ramTravelMm()) || !Math.isFinite(machine.ramVelocityMmPerSecond())
      || [for (axis in axes) if (!Math.isFinite(machine.axisMm(axis))) axis].length > 0) {
      fail(InvalidFeedback, "Press axis feedback is not finite");
      return;
    }
    if (!Math.isFinite(machine.closingForceN())) {
      fail(InvalidFeedback, "Press cylinder effort feedback is not finite");
      return;
    }
    final prior = outputs;
    // Motion consumes events while it runs. The controller keeps consuming between axis moves,
    // when sampled analogue outputs still generate process events every tick.
    if (!positioning || !machine.axesRunning()) {
      if (!machine.drainEvents()) {
        fail(EventOverflow, "Press runtime process event queue overflowed");
        return;
      }
    }
    if (request.programStep != selected && (prior == null || prior.phase == Idle)) {
      selected = request.programStep;
      configured = -1;
      positioning = false;
      withdrawing = false;
    }
    final step = authored.steps[selected];
    if (configured != selected && (prior == null || prior.phase == Idle || prior.phase == Positioning)) {
      if (!positioning) move(step, false);
    }
    if (prior != null && prior.retractBackgauge && prior.alarm == None && !withdrawing) {
      withdrawing = true;
      move(step, true);
    } else if (prior != null && (prior.phase == Idle || prior.phase == Positioning) && withdrawing) {
      withdrawing = false;
      configured = -1;
      move(step, false);
    }
    if (positioning && (prior == null || prior.alarm == None)) {
      final moveFailure = machine.feedAxes();
      if (moveFailure != null) {
        fail(AxisMotionFailure, 'Press positioning failed: $moveFailure');
        return;
      }
      if (machine.axesReached() && !withdrawing) {
        if (axisMoves.length > 0) advanceMove();
        else configured = selected;
      }
    }
    // Establish axis control before the first tick; switch frames arrive afterwards.
    if (machine.simulationTime() < readyAt) return;
    final x = machine.axisMm(GaugeX);
    final depthInPosition = closeTo(machine.axisMm(Depth), step.depthTravelMm);
    final rInPosition = authored.gaugeR == null || closeTo(machine.axisMm(GaugeR), step.gaugeRmm);
    final registered = closeTo(x, step.gaugeXmm) && rInPosition;
    final withdrawn = closeTo(x, step.gaugeXmm + step.withdrawalMm) && rInPosition;
    final travelMm = machine.ramTravelMm();
    final atTop = sensor(authored.topSwitch);
    if (atTop == null) return;
    final fingerLeft = sensor(authored.fingerSwitches[0]);
    if (fingerLeft == null) return;
    final fingerRight = sensor(authored.fingerSwitches[1]);
    if (fingerRight == null) return;
    // Loaded depth determines the manufactured angle. Axis positioning tolerance must
    // not acknowledge the stroke before the ram has reached that programmed depth.
    final atBottom = travelMm >= step.depthTravelMm;
    // A clamp-only handoff must reach actual sheet contact before stopping closing flow.
    // A position-tolerance acknowledgement can stop short and leave the robot as the only carrier.
    final atClamp = !atBottom && travelMm >= step.clampTravelMm;
    // Quasi-static unloading: measured lift plus low net closing actuator load. This is the
    // simulation's declared unloading model, not inferred chamber pressure.
    final releaseOrigin = releaseFromMm;
    final unloaded = !wasClosing || (releaseOrigin != null && travelMm <= releaseOrigin - authored.releaseTravelMm
      && Math.max(0, machine.closingForceN()) <= authored.releaseClosingForceN && prior != null
      && (prior.phase == Decompressing || prior.phase == AwaitingExtraction || prior.phase == Opening
      || prior.phase == Idle || prior.phase == Positioning));
    final activeStandstill = standstill;
    final stationary = activeStandstill != null && activeStandstill.update(machine.sampleSequence(),
      machine.simulationTime(),
      travelMm,
      machine.ramVelocityMmPerSecond(),
      prior != null && prior.phase == AwaitingExtraction && prior.command == Hold);
    final image = PressBrakeInput({
      requestStroke: request.requestStroke,
      requestClampOnly: request.requestClampOnly,
      requestOpen: request.requestOpen,
      programStep: request.programStep,
      clear: request.clear,
      holding: request.holding,
      faultReset: request.faultReset,
      safetyReady: request.safetyReady,
      fingerLeft: fingerLeft,
      fingerRight: fingerRight,
      configuredStep: configured < 0 ? selected : configured,
      axesInPosition: registered,
      depthStopInPosition: depthInPosition,
      backgaugeWithdrawn: withdrawn,
      atTop: atTop,
      atClamp: atClamp,
      atBottom: atBottom,
      decompressed: unloaded,
      ramPositionMm: travelMm,
      holdAfterDecompression: step.holdAfterDecompression == true,
      ramStationary: stationary
    });
    inputs = image;
    final result = logic.update(image, machine.timestep());
    outputs = result;
    if (result.alarm != None && (prior == null || prior.alarm == None)) machine.stop();
    if (result.command == CloseToClamp || result.command == CloseToDepth) wasClosing = true;
    if (result.command == Decompress && (prior == null || prior.phase != Decompressing)) releaseFromMm = travelMm;
    publish(result);
    // Stop fluid displacement at measured home. Continuing return flow can compress the
    // compliant end stop beyond the switch window; acknowledgement still uses the switch.
    machine.setValves(result.command == CloseToClamp || result.command == CloseToDepth,
      result.command == Decompress || (result.command == Open && travelMm > 0));
  }

  function publish(image:PressBrakeOutputs):Void {
    for (channel => on in [
      PressBrakeChannels.FINGER_LEFT => image.fingerLeft,
      PressBrakeChannels.FINGER_RIGHT => image.fingerRight,
      PressBrakeChannels.READY => image.ready,
      PressBrakeChannels.BACKGAUGE_IN_POSITION => image.backgaugeInPosition,
      PressBrakeChannels.AT_TOP => image.atTop,
      PressBrakeChannels.CLAMPING => image.clamping,
      PressBrakeChannels.AT_BOTTOM => image.atBottom,
      PressBrakeChannels.DECOMPRESSED => image.decompressed,
      PressBrakeChannels.ALARM => image.alarm != None
    ]) {
      machine.writeOutput(channel, Digital(on));
    }
    if (authored.extraction != null) {
      machine.writeOutput(PressBrakeChannels.EXTRACTION_READY,
        Digital(image.extractionReady));
    }
    writeAlarmCode(image.alarm);
    machine.writeOutput(PressBrakeChannels.RAM_POSITION_MM, Analog(image.ramPositionMm));
    machine.writeOutput(PressBrakeChannels.CONFIGURED_STEP, Analog(configured));
  }

  function writeAlarmCode(alarm:PressBrakeAlarm):Void {
    final code = PressBrakeChannels.alarmCode(alarm);
    final bits = PressBrakeChannels.alarmCodeBits();
    for (index in 0...bits.length)
      machine.writeOutput(bits[index], Digital(PressBrakeChannels.alarmCodeBit(code, index)));
  }

  function fail(alarm:PressBrakeAlarm, message:String):Void {
    failure = message;
    logic.trip(alarm);
    machine.stop();
    machine.sample();
    // Retain the last measured feedback; a hosting failure cannot supply a new sample.
    final measured = outputs;
    final ready = machine.runtimeFault() == null;
    if (measured != null) {
      final faultOutputs = PressBrakeOutputs({
        phase: Fault,
        alarm: logic.alarm,
        command: Hold,
        ready: false,
        backgaugeInPosition: measured.backgaugeInPosition,
        atTop: measured.atTop,
        clamping: false,
        atBottom: measured.atBottom,
        decompressed: measured.decompressed,
        retractBackgauge: false,
        ramPositionMm: measured.ramPositionMm,
        fingerLeft: measured.fingerLeft,
        fingerRight: measured.fingerRight
      });
      outputs = faultOutputs;
      if (ready) publish(faultOutputs);
    }
    if (measured == null || !ready) {
      machine.writeOutput(PressBrakeChannels.READY, Digital(false));
      if (authored.extraction != null) machine.writeOutput(PressBrakeChannels.EXTRACTION_READY, Digital(false));
      machine.writeOutput(PressBrakeChannels.ALARM, Digital(true));
      writeAlarmCode(ready ? logic.alarm : RuntimeFailure);
    }
    machine.setValves(false, false);
  }

  public function beforeReset():Void machine.stop();

  public function reset():Void {
    final clearance = authored.gaugeClearanceRmm;
    if (clearance != null) bound(GaugeR, clearance);
    logic = PressBrakeInterface(authored.requestTimeoutSeconds);
    request = PressBrakeRobotRequest();
    selected = 0;
    configured = -1;
    positioning = false;
    withdrawing = false;
    wasClosing = false;
    releaseFromMm = null;
    inputs = null;
    outputs = null;
    failure = null;
    final activeStandstill = standstill;
    activeStandstill?.reset();
    readyAt = machine.simulationTime() + machine.timestep();
  }
}
