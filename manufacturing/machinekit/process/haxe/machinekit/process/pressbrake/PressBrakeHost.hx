package machinekit.process.pressbrake;

import machinekit.process.pressbrake.PressBrakeMachine.PressAxis;
import machinekit.process.pressbrake.PressBrakeMachine.PressAxisTarget;
import materia.project.SceneArtifact.SceneArtifactPressBrake;
import materia.project.SceneArtifact.SceneArtifactPressBrakeStep;
import motionkit.event.EventValue;
import processkit.pressbrake.PressBrakeAlarm;
import processkit.pressbrake.PressBrakeChannels;
import processkit.pressbrake.PressBrakeInput;
import processkit.pressbrake.PressBrakeInterface;
import processkit.pressbrake.PressBrakeOutputs;
import processkit.pressbrake.PressBrakeRobotRequest;
import processkit.pressbrake.PressBrakeDevice;
import std.wire.JsonWire;
import std.wire.WireFailure;

/**
 * Hosts the press controller program on a machine's clock: step selection and axis positioning,
 * backgauge withdrawal, the declared unloading model, and the ram valve. Only this host writes the
 * ram coils. Robot requests arrive through the controller's wired inputs.
 */
class PressBrakeHost {
  final authored:SceneArtifactPressBrake;
  final machine:PressBrakeMachine;
  final requests:(String) -> Null<EventValue>;
  var logic:PressBrakeInterface;
  var request = new PressBrakeRobotRequest();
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
      machine:PressBrakeMachine,
      requests:(String) -> Null<EventValue>) {
    if (authored == null || machine == null || requests == null)
      throw "A hosted press controller needs its program, machine and wired request inputs";
    if (authored.fingerSwitches.length != 2) throw "A hosted press controller needs both finger switches";
    if ((authored.gaugeR != null) != machine.hasGaugeR()) throw "Press program and machine disagree on the R axis";
    this.authored = switch JsonWire.decode<SceneArtifactPressBrake>(JsonWire.encode(authored)) {
      case Ok(copied): copied;
      case Err(error): throw new WireFailure(error);
    };
    this.machine = machine;
    this.requests = requests;
    var limits = this.authored.extraction;
    if (limits != null) {
      if (limits.stationarySeconds < 2 * machine.timestep() || !Math.isFinite(machine.ramReturnSpeedMmPerSecond())
        || limits.stationarySpeedMmPerSecond >= machine.ramReturnSpeedMmPerSecond()) {
        throw "Extraction standstill needs at least two controller scans and a speed below return travel";
      }
      standstill = new PressRamStandstill(limits.stationarySpeedMmPerSecond,
        limits.stationarySeconds,
        this.authored.positionToleranceMm);
    }
    logic = new PressBrakeInterface(this.authored.requestTimeoutSeconds);
    readyAt = machine.simulationTime() + machine.timestep();
    var clearance = this.authored.gaugeClearanceRmm;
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
    var value = machine.switchClosed(id);
    if (value == null) fail(InvalidFeedback, 'Press switch "$id" has no valid sampled feedback');
    return value;
  }

  function move(step:SceneArtifactPressBrakeStep, withdraw:Bool):Void {
    axisMoves = [];
    var clearance = authored.gaugeClearanceRmm;
    var route = !withdraw && authored.gaugeR != null && clearance != null
      ? PressGaugeRoute.registration(machine.axisMm(GaugeX), machine.axisMm(GaugeR), step, clearance)
      : [{x: step.gaugeXmm + (withdraw ? step.withdrawalMm : 0), r: step.gaugeRmm}];
    for (point in route) {
      var targets:Array<PressAxisTarget> = [
        new PressAxisTarget(axis: Depth, mm: step.depthTravelMm),
        new PressAxisTarget(axis: GaugeX, mm: point.x)
      ];
      if (authored.gaugeR != null) targets.push(new PressAxisTarget(axis: GaugeR, mm: point.r));
      axisMoves.push(targets);
    }
    advanceMove();
    positioning = true;
  }

  function advanceMove():Void {
    var next = axisMoves.shift();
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
    var fault = machine.runtimeFault();
    if (fault != null) {
      fail(RuntimeFailure, 'Press runtime: $fault');
      return;
    }
    if (request.programStep < 0 || request.programStep >= authored.steps.length) {
      fail(InvalidProgramStep, 'Unknown press program step ${request.programStep}');
      return;
    }
    var axes = [Depth, GaugeX].concat(authored.gaugeR == null ? [] : [GaugeR]);
    if (!Math.isFinite(machine.ramTravelMm()) || !Math.isFinite(machine.ramVelocityMmPerSecond())
      || [for (axis in axes) if (!Math.isFinite(machine.axisMm(axis))) axis].length > 0) {
      fail(InvalidFeedback, "Press axis feedback is not finite");
      return;
    }
    if (!Math.isFinite(machine.closingForceN())) {
      fail(InvalidFeedback, "Press cylinder effort feedback is not finite");
      return;
    }
    var prior = outputs;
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
    var step = authored.steps[selected];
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
      var moveFailure = machine.feedAxes();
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
    var x = machine.axisMm(GaugeX);
    var depthInPosition = closeTo(machine.axisMm(Depth), step.depthTravelMm);
    var rInPosition = authored.gaugeR == null || closeTo(machine.axisMm(GaugeR), step.gaugeRmm);
    var registered = closeTo(x, step.gaugeXmm) && rInPosition;
    var withdrawn = closeTo(x, step.gaugeXmm + step.withdrawalMm) && rInPosition;
    var travelMm = machine.ramTravelMm();
    var atTop = sensor(authored.topSwitch);
    if (atTop == null) return;
    var fingerLeft = sensor(authored.fingerSwitches[0]);
    if (fingerLeft == null) return;
    var fingerRight = sensor(authored.fingerSwitches[1]);
    if (fingerRight == null) return;
    // Loaded depth determines the manufactured angle. Axis positioning tolerance must
    // not acknowledge the stroke before the ram has reached that programmed depth.
    var atBottom = travelMm >= step.depthTravelMm;
    // A clamp-only handoff must reach actual sheet contact before stopping closing flow.
    // A position-tolerance acknowledgement can stop short and leave the robot as the only carrier.
    var atClamp = !atBottom && travelMm >= step.clampTravelMm;
    // Quasi-static unloading: measured lift plus low net closing actuator load. This is the
    // simulation's declared unloading model, not inferred chamber pressure.
    var releaseOrigin = releaseFromMm;
    var unloaded = !wasClosing || (releaseOrigin != null && travelMm <= releaseOrigin - authored.releaseTravelMm
      && Math.max(0, machine.closingForceN()) <= authored.releaseClosingForceN && prior != null
      && (prior.phase == Decompressing || prior.phase == AwaitingExtraction || prior.phase == Opening
      || prior.phase == Idle || prior.phase == Positioning));
    var activeStandstill = standstill;
    var stationary = activeStandstill != null && activeStandstill.update(machine.sampleSequence(),
      machine.simulationTime(),
      travelMm,
      machine.ramVelocityMmPerSecond(),
      prior != null && prior.phase == AwaitingExtraction && prior.command == Hold);
    var image = new PressBrakeInput(request.requestStroke,
      request.requestClampOnly,
      request.requestOpen,
      request.programStep,
      request.clear,
      request.holding,
      request.faultReset,
      request.safetyReady,
      fingerLeft,
      fingerRight,
      configured < 0 ? selected : configured,
      registered,
      depthInPosition,
      withdrawn,
      atTop,
      atClamp,
      atBottom,
      unloaded,
      travelMm,
      step.holdAfterDecompression == true,
      stationary);
    inputs = image;
    var result = logic.update(image, machine.timestep());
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
    var code = PressBrakeChannels.alarmCode(alarm), bits = PressBrakeChannels.alarmCodeBits();
    for (index in 0...bits.length)
      machine.writeOutput(bits[index], Digital(PressBrakeChannels.alarmCodeBit(code, index)));
  }

  function fail(alarm:PressBrakeAlarm, message:String):Void {
    failure = message;
    logic.trip(alarm);
    machine.stop();
    machine.sample();
    // Retain the last measured feedback; a hosting failure cannot supply a new sample.
    var measured = outputs, ready = machine.runtimeFault() == null;
    if (measured != null) {
      var faultOutputs = new PressBrakeOutputs(Fault,
        logic.alarm,
        Hold,
        false,
        measured.backgaugeInPosition,
        measured.atTop,
        false,
        measured.atBottom,
        measured.decompressed,
        false,
        measured.ramPositionMm,
        measured.fingerLeft,
        measured.fingerRight);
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
    var clearance = authored.gaugeClearanceRmm;
    if (clearance != null) bound(GaugeR, clearance);
    logic = new PressBrakeInterface(authored.requestTimeoutSeconds);
    request = new PressBrakeRobotRequest();
    selected = 0;
    configured = -1;
    positioning = false;
    withdrawing = false;
    wasClosing = false;
    releaseFromMm = null;
    inputs = null;
    outputs = null;
    failure = null;
    var activeStandstill = standstill;
    activeStandstill?.reset();
    readyAt = machine.simulationTime() + machine.timestep();
  }
}
