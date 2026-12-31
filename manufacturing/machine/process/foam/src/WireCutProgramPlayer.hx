package materia.machine.process.foam;

import materia.cad.modeling.AssemblyState;
import materia.cnc.CncCompiler;
import materia.machine.process.foam.WireCuttingStock.WireStockPose;
import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.event.EventValue;
import materia.motion.program.MotionProgram;
import materia.motion.robot.HomingDatum;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.MotionSystem;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.PlanCheck;
import materia.motion.robot.PlanCheck.PlanCheckOptions;
import materia.motion.robot.StepperSlip;
import materia.motion.robot.WireAxisKinematics;
import materia.process.foam.WireCutJob;
import materia.process.foam.WireHeating;
import materia.process.foam.WireSupplyPlant;
import materia.process.session.AssemblyRobot;
import materia.process.session.SimulatedTools.GripObject;
import materia.robot.device.DeviceBinding;
import materia.robot.runtime.EncoderMonitor;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationPresentationSnapshot;
import materia.sim.SimFrame;
import materia.sim.SimSession;
import materia.spatial.Vec3;
import materia.toolpath.foam.SceneWireCutting;
import materia.toolpath.foam.SceneWireCutting.SceneWireCuttingCodec;
import materia.toolpath.motion.ToolpathLoweringResult;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.motion.ToolpathMotionBinding;
import materia.toolpath.motion.ToolpathPlayer;
import materia.toolpath.motion.ToolpathSourceMap;
import materia.toolpath.motion.WireCompiledClearance;
import materia.toolpath.motion.WireCutConfiguration;
import materia.toolpath.motion.WireProcessChecks;
import materia.toolpath.motion.WireTrajectoryChecks;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import std.Int64;
import std.time.Clock;

/**
 * Executes the same complete timed plans certified against installed springs,
 * stock, fixtures and heat phases. Startup uses certified paired tower motion;
 * heated stock removal follows the separately observed physical guide seats.
 */
class WireCutProgramPlayer extends ToolpathPlayer implements materia.sim
  .runtime.SimulationDomainContributor.MaterialPresentation {
  public final configuration:WireCutConfiguration;
  public private(set) var plant:WireSupplyPlant;
  public private(set) var certifiedPlanCount:Int = 0;
  public private(set) var plannedMotionSeconds:Float = 0;
  /** Fixed planned time: motion and explicit dwells. Input waits are external. */
  public private(set) var plannedDwellSeconds:Float = 0;
  public private(set) var plannedInputWaits:Int = 0;
  public private(set) var wireGuides:Array<WireGuideSample> = [];
  public final cutting:WireCuttingStock;
  public final wireVisuals:WireVisuals;
  public final stockVisuals:WireStockVisuals;
  public final offcuts:WireOffcutPhysics;
  var previewAt:Float = -1;
  var commandedKind:MoveKind = Rapid;
  var commandedOp:Int = -1;
  var commandedProvenance = Provenance(0, 0, 0);
  final kindByLine = Map<Int, MoveKind>();
  final guideObserver:WireGuideObserver;
  final job:SceneWireCutting;
  final environment:WireCutEnvironment;
  final blueprint:MotionSystemBlueprint;
  final bindingRef:BindingRef;
  var binding:ToolpathMotionBinding;
  var authored:Null<ToolpathProgram> = null;
  var initial:Array<Float> = [];
  var heating:WireHeating;
  var readyAt:Float;
  var synchronised = false;
  var outputDuty = 0.0;
  var outputChangedAt = 0.0;
  var lastHeatTime:Float = -1;

  public function new(loaded:WireCutJob, robot:AssemblyRobot, final simulation:Simulation,
      final project:WireCutProjectSource, session:SimSession, objects:Array<GripObject>, ?check:PlanCheckOptions) {
    // A rejected later document edit must not rewrite this live player's
    // tolerances, heat readiness or source configuration.
    final cloned = SceneWireCuttingCodec.decode(SceneWireCuttingCodec.encode(loaded.specification));
    final localConfig = WireCutConfiguration(cloned);
    final localGuideObserver = WireGuideObserver(cloned, localConfig.geometry, robot, simulation, project);
    final localEnvironment = WireCutEnvironment(cloned, project);
    final heaters = robot.heaters;
    final controller = cloned.program.controller;
    final definition = project.projectAssemblyDefinition;
    final physical = project.projectPhysical;
    if (heaters == null || controller == null || definition == null || physical == null)
      throw "Wire playback needs its cutter and sensorless output";
    final localCheck = check?.copy() ?? PlanCheckOptions();
    final model = DeviceBinding.planningModel(robot.model, controller.stepTickHz);
    final axes:Array<MotionAxisBlueprint> = [];
    final jointMap = Map<String, Int>();
    var rapid = 0.0;
    for (id in cloned.axes) {
      final limits = model.coupledLimits(id, localCheck.steady);
      final origin = robot.jointPlacements.get(id);
      if (origin == null) throw 'Wire axis "$id" has no physical datum';
      final index = [for (i in 0...model.joints.length) if (model.joints[i].id == id) i];
      if (index.length != 1) throw 'Wire axis "$id" is not in this controller';
      final bounds = model.joints[index[0]].limits;
      if (!(bounds.lower < bounds.upper)) throw 'Wire axis "$id" needs finite travel';
      final lower = bounds.lower + origin;
      final upper = bounds.upper + origin;
      jointMap.set(id, index[0]);
      axes.push(MotionAxisBlueprint(id, [id], lower, upper,
        limits.requireVelocity(), limits.requireAcceleration(),
        {homePosition: HomingDatum.forAxis(model, id, lower, upper), jointScales: [1.0], jointOffsets: [-origin]}));
      rapid = Math.max(rapid, limits.requireVelocity());
    }
    final localBlueprint = MotionSystemBlueprint(model, robot.blueprint, axes, session.fixedTimestep());
    final initialMachine = localConfig.newMachine(rapid);
    final initialBinding = ToolpathMotionBinding(initialMachine, localBlueprint);
    initialBinding.compiler.planCheck = PlanCheck(model, [for (joint in model.joints) joint.id], localCheck);
    final localBindingRef = BindingRef(initialBinding);
    final localAxisJoints = [for (i in 0...model.joints.length) i];
    final robotIndex = robot.parts[0].robotIndex;
    final localEncoders = EncoderMonitor(model, [for (_ in model.joints) 0.0]);
    final localSlip = StepperSlip(robot.robot.description().couplings, jointMap,
      (joint, offset) -> simulation.setJointSlip(robotIndex, joint, offset));
    final inputRef = InputRef(_ -> null);
    final makeMotion = () -> {
      final revision = robot.runtime.snapshot();
      final next = ToolpathMotionBinding(localConfig.newMachine(rapid), localBlueprint,
        revision.modelRevision, revision.calibrationRevision);
      next.compiler.planCheck = PlanCheck(model, [for (joint in model.joints) joint.id], localCheck);
      localBindingRef.value = next;
      final map = next.solver.affineMap();
      if (map == null) throw "Wire playback needs its affine drive map";
      final tolerances = [for (i in localAxisJoints) {
        var scale = 0.0;
        for (column in map.columns) scale += Math.abs(column[i]);
        Math.max(1e-9, cloned.tolerance * scale);
      }];
      final made = ManipulatorMotion(robot.robot, next.compiler, channel -> inputRef.fn(channel),
        () -> robot.runtime.pollEvents(), localAxisJoints, {completionPositionTolerance: tolerances});
      made.slip = localSlip;
      return made;
    };
    final makeHoming = () -> {
      final homes = [for (contact in robot.blueprint.switches) if (contact.role == "home") contact];
      if (homes.length == 0) return null;
      final made = MotionSystem(robot.robot, localBlueprint);
      final cold = localConfig.newWireBinding();
      final stock = localEnvironment.stock;
      final boxes = stock.fixtures.copy();
      boxes.push(Fixture("stock", stock.minX, stock.maxX, stock.minY, stock.maxY, stock.bottom, stock.top));
      var radius = 0.0;
      for (wire in cloned.wires) radius = Math.max(radius, wire.diameter / 2);
      final checked = (trajectory:materia.motion.trajectory.Trajectory) -> {
        final physicalSolver = localBindingRef.value.solver as? WireAxisKinematics
          ?? throw Exception("Wire cut player requires WireAxisKinematics");
        final process = cold.process;
        if (process == null) throw "Cold homing lost its certificate budgets";
        var cells = 0;
        for (segment in trajectory.segments()) {
          final power = WireTrajectoryChecks.normalizedPower(segment.coefficients,
            Int64.toFloat(segment.durationNs) * 1e-9, physicalSolver);
          if (cells >= process.maxCells)
            throw "WIRE_CLEARANCE_BUDGET: homing trajectory exhausted its certificate budget";
          cells += WireCompiledClearance.coldSegment(power, cold, boxes, radius,
            process.maxDepth, process.maxCells - cells);
        }
      };
      made.configureRuntimeHoming(robot.runtime, () -> {
        localSlip.rebaseAfterHoming();
        localEncoders.reset(robot.runtime.snapshot().q.toArray());
      }, null, [[cloned.axes[1], cloned.axes[3]], [cloned.axes[0], cloned.axes[2]]], checked);
      return made;
    };
    final hasHomes = [for (contact in robot.blueprint.switches) if (contact.role == "home") contact].length > 0;
    var initialSeed:Array<Float>;
    if (!hasHomes) {
      final positions = robot.robot.snapshot().setpointPositions;
      initialSeed = [for (index in localAxisJoints) positions.get(index)];
    } else {
      final map = localBindingRef.value.solver.affineMap();
      if (map == null) throw "Wire home needs its affine drive map";
      final stations = localConfig.geometry.stationPoints([for (axis in axes) axis.homePosition]);
      initialSeed = map.mapCoordinates(stations, true);
    }
    final initialCompiled = compileSeed(cloned.program.source, localConfig, localEnvironment,
      localBindingRef.value, initialSeed);
    super(robot, session, cloned.program.source, cloned.program.loop == true, localCheck, {
      solver: initialBinding.solver,
      axisJoints: localAxisJoints,
      program: initialCompiled.program,
      sourceMap: initialCompiled.sourceMap,
      compileFrom: _ -> throw "Wire playback compiles from four-axis tower joints",
      newMotion: makeMotion,
      newHoming: makeHoming,
      slip: localSlip,
      encoders: localEncoders
    });
    job = cloned;
    configuration = localConfig;
    guideObserver = localGuideObserver;
    environment = localEnvironment;
    blueprint = localBlueprint;
    bindingRef = localBindingRef;
    binding = localBindingRef.value;
    solver = binding.solver;
    inputRef.fn = channel -> input(channel);
    initial = initialSeed.copy();
    authored = initialCompiled.authored;
    for (line => value in initialCompiled.kindByLine) {
      final kind = value;
      if (kind != null) kindByLine.set(line, kind);
    }
    plant = configuration.newPlant();
    heating = WireHeating(plant, heaters, configuration.heaterName);
    readyAt = session.simulationTime() + 0.15;
    final placement = AssemblyState(definition, project.projectAssemblyState);
    final poses:Array<WireStockPose> = [for (source in loaded.stockSources) {
      final pose = placement.worldPose(source.occurrence);
      {
        position: [pose.x * physical.metresPerUnit, pose.y * physical.metresPerUnit, pose.z * physical.metresPerUnit],
        rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      };
    }];
    cutting = WireCuttingStock({specification: job, stockSources: loaded.stockSources, target: loaded.target},
      configuration, poses);
    var materialBodies:WireOffcutPhysics;
    try materialBodies = WireOffcutPhysics(cutting, session, objects)
    catch (error:Exception) {
      cutting.dispose();
      throw error;
    }
    offcuts = materialBodies;
    wireVisuals = WireVisuals(project.runtimeGeometry(), [for (wire in job.wires) wire.id],
      [for (wire in job.wires) wire.diameter], job.supply.ambient,
      Math.max(job.supply.nominalCelsius, job.heatTransfer.cuttingOnsetCelsius));
    stockVisuals = WireStockVisuals(project.runtimeGeometry());
  }

  /**
   * Plan from the controller's held coordinate; physical following error
   * remains in the simulation and tracking report, outside the path seed.
   */
  override function compileFromRobot():Void {
    final positions = robot.robot.snapshot().setpointPositions;
    compileFromJoints([for (index in axisJoints) positions.get(index)]);
  }

  function jointsAtMotionEnd():Array<Float> {
    var joints = motion.commandedPositions();
    if (joints == null) {
      final held = robot.robot.snapshot().setpointPositions;
      joints = [for (index in axisJoints) held.get(index)];
    }
    return joints.copy();
  }

  static function compileSeed(source:String, configuration:WireCutConfiguration,
      environment:WireCutEnvironment, binding:ToolpathMotionBinding, joints:Array<Float>):{
        authored:ToolpathProgram,
        program:MotionProgram,
        sourceMap:ToolpathSourceMap,
        kindByLine:Map<Int, MoveKind>
      } {
    final physical = binding.solver as? WireAxisKinematics
      ?? throw Exception("Wire cut player requires WireAxisKinematics");
    final controller = configuration.newController();
    final imported = CncCompiler.compileHotWire(source, controller, physical.logical(joints));
    final errors = [for (diagnostic in imported.diagnostics) if (diagnostic.severity == Error) diagnostic.toString()];
    if (errors.length > 0) throw 'The wire program: ${errors.join("; ")}';
    final settings = controller.hotwire;
    if (settings == null) throw "Wire controller lost its guide frame";
    final ops = [for (op in imported.program.ops) switch op {
      case Heat(_, setpoint, wait, provenance): Heat(configuration.heaterName, setpoint, wait, provenance);
      case _: op;
    }];
    final compiled = ToolpathProgram(ops, imported.program.tools,
      [Setup("1", Vec3(0, 0, 0), environment.stock, settings.frame, settings.wires)]);
    final kinds = Map<Int, MoveKind>();
    for (op in compiled.ops) {
      switch op {
        case Move(kind, _, _, _, provenance), MachineMove(kind, _, _, _, provenance):
          kinds.set(provenance.line, kind);
        case _:
      }
    }
    var lowered:ToolpathLoweringResult;
    try lowered = ToolpathMotion.lower(compiled, binding.machine, WireProcessChecks.inspect(compiled, binding.machine))
    catch (error:Exception) throw '$error' + " (tower seed " + physical.logical(joints).join(",") + ")";
    if (lowered.program == null) throw "The wire program has no executable motion";
    return {authored: compiled, program: lowered.program, sourceMap: lowered.sourceMap, kindByLine: kinds};
  }

  function compileFromJoints(joints:Array<Float>):Void {
    initial = joints.copy();
    final result = compileSeed(source, configuration, environment, binding, joints);
    authored = result.authored;
    program = result.program;
    sourceMap = result.sourceMap;
    kindByLine.clear();
    for (line => value in result.kindByLine) {
      final kind = value;
      if (kind != null) kindByLine.set(line, kind);
    }
  }

  function runPass():Bool {
    final compiled = authored;
    if (compiled == null) throw "Wire program has not been compiled";
    final checked = binding.compileDetailed(compiled, initial, motion.compilationPlanId());
    sourceMap = checked.sourceMap;
    program = checked.program;
    certifiedPlanCount = 0;
    plannedMotionSeconds = 0;
    plannedDwellSeconds = 0;
    plannedInputWaits = 0;
    for (block in checked.compiled.blocks) {
      for (plan in block.plans) {
        certifiedPlanCount++;
        plannedMotionSeconds += plan.durationSeconds;
      }
      if (block.barrier != null) {
        switch block.barrier {
          case Dwell(seconds): plannedDwellSeconds += seconds;
          case WaitInput(_, _, _): plannedInputWaits++;
        }
      }
    }
    try motion.runCompiled(checked.compiled)
    catch (error:Exception) {
      checked.compiled.dispose();
      throw error;
    }
    return true;
  }

  override public function feed():Void {
    try {
      offcuts.syncPoses();
      wireGuides = guideObserver.sample(session.simulationTime());
      observeHeat();
      cutting.follow(wireGuides, plant, commandedKind, commandedOp, commandedProvenance);
      feedProgram();
      offcuts.update();
    } catch (error:Exception) {
      motion.abort();
      fail('$error');
    }
  }

  function feedProgram():Void {
    if (failure != null || waiting()) return;
    final homeView = homing;
    if (!homingComplete && homeView != null) {
      try {
        if (!homingStarted) {
          final seen = robot.robot.snapshot();
          final available = Map<String, Bool>();
          for (frame in seen.sensors.toArray()) available.set(frame.sensorId, true);
          for (contact in robot.blueprint.switches) {
            if (contact.role == "home" && !available.exists(contact.id)) return;
          }
          homeView.home();
          homingStarted = true;
          return;
        }
        homingSeconds += session.fixedTimestep();
        homeView.update(session.fixedTimestep());
        if (homeView.homingStatus() != "Complete") return;
        homingComplete = true;
        // Latching changed the calibration revision used by every plan.
        motion = newMotion();
        binding = bindingRef.value;
        solver = binding.solver;
        if (speedOverride != 1.0) motion.setSpeedOverride(speedOverride);
        compileFromRobot();
      } catch (error:Exception) {
        fail('Machine homing: $error');
        return;
      }
    }
    if (!prepare()) return;
    var clock = Clock.unixTime();
    beforeStep();
    final passFinished = started && motion.completed && !passCounted;
    exchangeSignals(passFinished);
    if (passFinished) {
      passes++;
      passCounted = true;
    }
    if (startsPass()) {
      beginPass();
      if (started) compileFromJoints(jointsAtMotionEnd());
      if (!runPass()) return;
      started = true;
      passCounted = false;
      runSeconds += Clock.unixTime() - clock;
      clock = Clock.unixTime();
    }
    motion.update(session.fixedTimestep());
    if (encoders.readings.length > 0) {
      final seen = robot.robot.snapshot();
      encoders.observe(seen.positions.toArray(), seen.setpointPositions.toArray(), session.simulationTime());
      for (axis in 0...axisJoints.length) {
        final joint = axisJoints[axis];
        axisTrackingPeak[axis] = Math.max(axisTrackingPeak[axis],
          Math.abs(seen.positions.get(joint) - seen.setpointPositions.get(joint)));
      }
    }
    final spent = Clock.unixTime() - clock;
    motionSeconds += spent;
    slowestUpdate = Math.max(slowestUpdate, spent);
    final motionFailure = motion.failure;
    if (motionFailure != null && !stoppedOnPurpose()) fail(failureReason(motionFailure));
    final progress = motion.progress();
    final at = originalAt(progress.op, progress.pathDistance);
    final provenance = at.op < 0 ? null : sourceMap.provenanceAt(at.op, at.distance);
    currentLine = provenance?.line ?? 0;
    afterStep(at, provenance, passFinished);
  }

  override function afterStep(at:{op:Int, distance:Float}, provenance:Null<Provenance>, passFinished:Bool):Void {
    if (passFinished) cutting.flush();
    if (provenance != null) {
      final kind = kindByLine.get(provenance.line);
      if (kind != null) commandedKind = kind;
      commandedOp = at.op;
      commandedProvenance = provenance;
    }
  }

  /** Flush preview material and publish its matching bodies before capture. */
  public function prepareMaterialPreview():Void {
    final now = session.simulationTime();
    if (previewAt < 0 || now - previewAt >= 0.25) {
      try {
        for (stock in cutting.stocks) stock.requestPreview();
        offcuts.update();
        previewAt = now;
      } catch (error:Exception) {
        motion.abort();
        fail('$error');
        throw error;
      }
    }
  }

  /** Both guide and piece displays use the same captured physics frame. */
  public function preparePresentation(frame:SimulationPresentationSnapshot, materialFrame:SimFrame):Void {
    wireVisuals.present(guideObserver.presentation(frame), plant);
    stockVisuals.prepare(cutting.stocks, offcuts.presentationPoses(materialFrame));
  }

  override public function present():Void {
    stockVisuals.present();
  }

  function input(channel:String):Null<EventValue> {
    return channel == configuration.channels.heaterSettled(configuration.heaterName)
      ? EventValue.Digital(outputDuty > 0 && session.simulationTime() - outputChangedAt >= job.supply.settlingSeconds)
      : null;
  }

  override function waiting():Bool {
    if (session.simulationTime() < readyAt) return true;
    if (!synchronised) {
      synchronised = true;
      if (homing == null) compileFromRobot();
    }
    return false;
  }

  function observeHeat():Void {
    final now = session.simulationTime();
    if (now < lastHeatTime) throw "Wire heat observation clock moved backwards";
    heating.step(lastHeatTime < 0 ? 0 : now - lastHeatTime);
    lastHeatTime = now;
    final outputs = robot.heaters;
    if (outputs == null) throw "Wire output disappeared during playback";
    final reportedDuty = outputs.reading(configuration.heaterName).duty;
    if (reportedDuty != outputDuty) {
      outputDuty = reportedDuty;
      outputChangedAt = session.simulationTime();
    }
  }

  override public function reset():Void {
    super.reset();
    binding = bindingRef.value;
    solver = binding.solver;
  }

  override function resetJob():Void {
    guideObserver.reset();
    wireGuides = [];
    stockVisuals.reset();
    cutting.reset();
    wireVisuals.reset();
    previewAt = -1;
    commandedKind = Rapid;
    commandedOp = -1;
    offcuts.reset();
    commandedProvenance = Provenance(0, 0, 0);
    lastHeatTime = -1;
    final heaters = robot.heaters;
    if (heaters == null) throw "Wire output disappeared during reset";
    heaters.reset();
    plant = configuration.newPlant();
    heating = WireHeating(plant, heaters, configuration.heaterName);
    readyAt = session.simulationTime() + 0.15;
    synchronised = false;
    outputDuty = 0;
    outputChangedAt = session.simulationTime();
  }

  override public function speedOverrideUnavailableReason():Null<String>
    return "Wire speed changes require a new timed thermal preflight";

  override public function setSpeedOverride(scale:Float):Void {
    if (scale != 1.0) throw "Wire speed changes require a new timed thermal preflight";
    super.setSpeedOverride(scale);
  }

  override public function resume():Void throw "Wire feed hold requires a qualified reheat/recovery pass";
  override public function title():String return "WIRE PROGRAM";

  override public function beforeReset():Void {
    super.beforeReset();
    offcuts.restoreOriginals();
  }

  override public function statusDetail():String
    return 'Wires ${plant.brokenWires().length}/${plant.wires.length} broken';

  override public function dispose(?releases:Array<() -> Void>):Void {
    beforeReset();
    motion.abort();
    wireVisuals.dispose();
    stockVisuals.dispose();
    cutting.dispose();
  }
}

private class BindingRef {
  public function new(public var value:ToolpathMotionBinding) {}
}

private class InputRef {
  public function new(public var fn:(String) -> Null<EventValue>) {}
}
