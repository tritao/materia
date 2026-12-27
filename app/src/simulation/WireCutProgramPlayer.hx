package app.simulation;

import app.project.ProjectDocumentSession;
import cadkit.modeling.AssemblyState;
import cnckit.CncCompiler;
import machinekit.process.foam.WireCuttingStock;
import machinekit.process.foam.WireCuttingStock.WireStockPose;
import machinekit.process.foam.WireGuideSample;
import machinekit.process.foam.WireOffcutPhysics;
import materia.project.SceneWireCutting;
import materia.project.SceneWireCutting.SceneWireCuttingCodec;
import motionkit.axis.MotionAxisBlueprint;
import motionkit.event.EventValue;
import motionkit.program.MotionProgram;
import motionkit.robot.HomingDatum;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.MotionSystem;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.PlanCheck;
import motionkit.robot.PlanCheck.PlanCheckOptions;
import motionkit.robot.StepperSlip;
import motionkit.robot.WireAxisKinematics;
import nativekit.sim.SimFrame;
import nativekit.sim.SimSession;
import processkit.foam.WireCutJob;
import processkit.foam.WireHeating;
import processkit.foam.WireSupplyPlant;
import processkit.session.AssemblyRobot;
import processkit.session.SimulatedTools.GripObject;
import robotkit.device.DeviceBinding;
import robotkit.runtime.EncoderMonitor;
import robotkit.simulation.Simulation;
import robotkit.simulation.SimulationPresentationSnapshot;
import spatialkit.Vec3;
import std.Int64;
import std.time.Clock;
import toolpathkit.motion.ToolpathLoweringResult;
import toolpathkit.motion.ToolpathMotion;
import toolpathkit.motion.ToolpathMotionBinding;
import toolpathkit.motion.ToolpathPlayer;
import toolpathkit.motion.ToolpathSourceMap;
import toolpathkit.motion.WireCompiledClearance;
import toolpathkit.motion.WireCutConfiguration;
import toolpathkit.motion.WireProcessChecks;
import toolpathkit.motion.WireTrajectoryChecks;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.Setup;

/**
 * Executes the same complete timed plans certified against installed springs,
 * stock, fixtures and heat phases. Startup uses certified paired tower motion;
 * heated stock removal follows the separately observed physical guide seats.
 */
class WireCutProgramPlayer extends ToolpathPlayer {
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
  final project:ProjectDocumentSession;
  var previewAt:Float = -1;
  var commandedKind:MoveKind = Rapid;
  var commandedOp:Int = -1;
  var commandedProvenance = new Provenance(0, 0, 0);
  final kindByLine = new Map<Int, MoveKind>();
  final guideObserver:WireGuideObserver;
  final job:SceneWireCutting;
  final environment:WireCutEnvironment;
  final simulation:Simulation;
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

  public function new(loaded:WireCutJob, robot:AssemblyRobot, simulation:Simulation,
      project:ProjectDocumentSession, session:SimSession, objects:Array<GripObject>, ?check:PlanCheckOptions) {
    // A rejected later document edit must not rewrite this live player's
    // tolerances, heat readiness or source configuration.
    var cloned = SceneWireCuttingCodec.decode(SceneWireCuttingCodec.encode(loaded.specification));
    var localConfig = new WireCutConfiguration(cloned);
    var localGuideObserver = new WireGuideObserver(cloned, localConfig.geometry, robot, simulation, project);
    var localEnvironment = new WireCutEnvironment(cloned, project);
    var heaters = robot.heaters, controller = cloned.program.controller;
    var definition = project.projectAssemblyDefinition, physical = project.projectPhysical;
    if (heaters == null || controller == null || definition == null || physical == null)
      throw "Wire playback needs its cutter and sensorless output";
    var localCheck = check?.copy() ?? new PlanCheckOptions();
    var model = DeviceBinding.planningModel(robot.model, controller.stepTickHz);
    var axes:Array<MotionAxisBlueprint> = [], jointMap = new Map<String, Int>(), rapid = 0.0;
    for (id in cloned.axes) {
      var limits = model.coupledLimits(id, localCheck.steady), origin = robot.jointPlacements.get(id);
      if (origin == null) throw 'Wire axis "$id" has no physical datum';
      var index = [for (i in 0...model.joints.length) if (model.joints[i].id == id) i];
      if (index.length != 1) throw 'Wire axis "$id" is not in this controller';
      var bounds = model.joints[index[0]].limits;
      if (!(bounds.lower < bounds.upper)) throw 'Wire axis "$id" needs finite travel';
      var lower = bounds.lower + origin, upper = bounds.upper + origin;
      jointMap.set(id, index[0]);
      axes.push(new MotionAxisBlueprint(id, [id], lower, upper,
        limits.requireVelocity(), limits.requireAcceleration(), HomingDatum.forAxis(model, id, lower, upper),
        [1.0], [-origin]));
      rapid = Math.max(rapid, limits.requireVelocity());
    }
    var localBlueprint = new MotionSystemBlueprint(model, robot.blueprint, axes, session.fixedTimestep());
    var initialMachine = localConfig.newMachine(rapid);
    var initialBinding = new ToolpathMotionBinding(initialMachine, localBlueprint);
    initialBinding.compiler.planCheck = new PlanCheck(model, [for (joint in model.joints) joint.id], localCheck);
    var localBindingRef = new BindingRef(initialBinding);
    var localAxisJoints = [for (i in 0...model.joints.length) i];
    var robotIndex = robot.parts[0].robotIndex;
    var localEncoders = new EncoderMonitor(model, [for (_ in model.joints) 0.0]);
    var localSlip = new StepperSlip(robot.robot.description().couplings, jointMap,
      (joint, offset) -> simulation.setJointSlip(robotIndex, joint, offset));
    var inputRef = new InputRef(_ -> null);
    var makeMotion = () -> {
      var revision = robot.runtime.snapshot();
      var next = new ToolpathMotionBinding(localConfig.newMachine(rapid), localBlueprint,
        revision.modelRevision, revision.calibrationRevision);
      next.compiler.planCheck = new PlanCheck(model, [for (joint in model.joints) joint.id], localCheck);
      localBindingRef.value = next;
      var map = next.solver.affineMap();
      if (map == null) throw "Wire playback needs its affine drive map";
      var tolerances = [for (i in localAxisJoints) {
        var scale = 0.0;
        for (column in map.columns) scale += Math.abs(column[i]);
        Math.max(1e-9, cloned.tolerance * scale);
      }];
      var made = new ManipulatorMotion(robot.robot, next.compiler, channel -> inputRef.fn(channel),
        () -> robot.runtime.pollEvents(), localAxisJoints, tolerances);
      made.slip = localSlip;
      return made;
    };
    var makeHoming = () -> {
      var homes = [for (contact in robot.blueprint.switches) if (contact.role == "home") contact];
      if (homes.length == 0) return null;
      var made = new MotionSystem(robot.robot, localBlueprint);
      var cold = localConfig.newWireBinding(), stock = localEnvironment.stock;
      var boxes = stock.fixtures.copy();
      boxes.push(new Fixture("stock", stock.minX, stock.maxX, stock.minY, stock.maxY, stock.bottom, stock.top));
      var radius = 0.0;
      for (wire in cloned.wires) radius = Math.max(radius, wire.diameter / 2);
      var checked = (trajectory:motionkit.trajectory.Trajectory) -> {
        var physicalSolver = localBindingRef.value.solver as? WireAxisKinematics
          ?? throw new Exception("Wire cut player requires WireAxisKinematics");
        var process = cold.process;
        if (process == null) throw "Cold homing lost its certificate budgets";
        var cells = 0;
        for (segment in trajectory.segments()) {
          var power = WireTrajectoryChecks.normalizedPower(segment.coefficients,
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
    var hasHomes = [for (contact in robot.blueprint.switches) if (contact.role == "home") contact].length > 0;
    var initialSeed:Array<Float>;
    if (!hasHomes) {
      var positions = robot.robot.snapshot().setpointPositions;
      initialSeed = [for (index in localAxisJoints) positions.get(index)];
    } else {
      var map = localBindingRef.value.solver.affineMap();
      if (map == null) throw "Wire home needs its affine drive map";
      var stations = localConfig.geometry.stationPoints([for (axis in axes) axis.homePosition]);
      initialSeed = map.mapCoordinates(stations, true);
    }
    var initialCompiled = compileSeed(cloned.program.source, localConfig, localEnvironment,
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
    this.simulation = simulation;
    this.project = project;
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
      var kind = value;
      if (kind != null) kindByLine.set(line, kind);
    }
    plant = configuration.newPlant();
    heating = new WireHeating(plant, heaters, configuration.heaterName);
    readyAt = session.simulationTime() + 0.15;
    var placement = new AssemblyState(definition, project.projectAssemblyState);
    var poses:Array<WireStockPose> = [for (source in loaded.stockSources) {
      var pose = placement.worldPose(source.occurrence);
      {
        position: [pose.x * physical.metresPerUnit, pose.y * physical.metresPerUnit, pose.z * physical.metresPerUnit],
        rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      };
    }];
    cutting = new WireCuttingStock({specification: job, stockSources: loaded.stockSources, target: loaded.target},
      configuration, poses);
    var materialBodies:WireOffcutPhysics;
    try materialBodies = new WireOffcutPhysics(cutting, session, objects)
    catch (error:Exception) {
      cutting.dispose();
      throw error;
    }
    offcuts = materialBodies;
    wireVisuals = new WireVisuals(project.scene, [for (wire in job.wires) wire.id],
      [for (wire in job.wires) wire.diameter], job.supply.ambient,
      Math.max(job.supply.nominalCelsius, job.heatTransfer.cuttingOnsetCelsius));
    stockVisuals = new WireStockVisuals(project.scene);
  }

  /**
   * Plan from the controller's held coordinate; physical following error
   * remains in the simulation and tracking report, outside the path seed.
   */
  override function compileFromRobot():Void {
    var positions = robot.robot.snapshot().setpointPositions;
    compileFromJoints([for (index in axisJoints) positions.get(index)]);
  }

  function jointsAtMotionEnd():Array<Float> {
    var joints = motion.commandedPositions();
    if (joints == null) {
      var held = robot.robot.snapshot().setpointPositions;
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
    var physical = binding.solver as? WireAxisKinematics
      ?? throw new Exception("Wire cut player requires WireAxisKinematics");
    var controller = configuration.newController();
    var imported = CncCompiler.compileHotWire(source, controller, physical.logical(joints));
    var errors = [for (diagnostic in imported.diagnostics) if (diagnostic.severity == Error) diagnostic.toString()];
    if (errors.length > 0) throw 'The wire program: ${errors.join("; ")}';
    var settings = controller.hotwire;
    if (settings == null) throw "Wire controller lost its guide frame";
    var ops = [for (op in imported.program.ops) switch op {
      case Heat(_, setpoint, wait, provenance): Heat(configuration.heaterName, setpoint, wait, provenance);
      case _: op;
    }];
    var compiled = new ToolpathProgram(ops, imported.program.tools,
      [new Setup("1", new Vec3(0, 0, 0), environment.stock, settings.frame, settings.wires)]);
    var kinds = new Map<Int, MoveKind>();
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
    var result = compileSeed(source, configuration, environment, binding, joints);
    authored = result.authored;
    program = result.program;
    sourceMap = result.sourceMap;
    kindByLine.clear();
    for (line => value in result.kindByLine) {
      var kind = value;
      if (kind != null) kindByLine.set(line, kind);
    }
  }

  function runPass():Bool {
    var compiled = authored;
    if (compiled == null) throw "Wire program has not been compiled";
    var checked = binding.compileDetailed(compiled, initial, motion.compilationPlanId());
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
    var homeView = homing;
    if (!homingComplete && homeView != null) {
      try {
        if (!homingStarted) {
          var seen = robot.robot.snapshot(), available = new Map<String, Bool>();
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
    var passFinished = started && motion.completed && !passCounted;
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
      var seen = robot.robot.snapshot();
      encoders.observe(seen.positions.toArray(), seen.setpointPositions.toArray(), session.simulationTime());
      for (axis in 0...axisJoints.length) {
        var joint = axisJoints[axis];
        axisTrackingPeak[axis] = Math.max(axisTrackingPeak[axis],
          Math.abs(seen.positions.get(joint) - seen.setpointPositions.get(joint)));
      }
    }
    var spent = Clock.unixTime() - clock;
    motionSeconds += spent;
    slowestUpdate = Math.max(slowestUpdate, spent);
    var motionFailure = motion.failure;
    if (motionFailure != null && !stoppedOnPurpose()) fail(failureReason(motionFailure));
    var progress = motion.progress();
    var at = originalAt(progress.op, progress.pathDistance);
    var provenance = at.op < 0 ? null : sourceMap.provenanceAt(at.op, at.distance);
    currentLine = provenance?.line ?? 0;
    afterStep(at, provenance, passFinished);
  }

  override function afterStep(at:{op:Int, distance:Float}, provenance:Null<Provenance>, passFinished:Bool):Void {
    if (passFinished) cutting.flush();
    if (provenance != null) {
      var kind = kindByLine.get(provenance.line);
      if (kind != null) commandedKind = kind;
      commandedOp = at.op;
      commandedProvenance = provenance;
    }
  }

  /** Flush preview material and publish its matching bodies before capture. */
  public function prepareMaterialPreview():Void {
    var now = session.simulationTime();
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
    var now = session.simulationTime();
    if (now < lastHeatTime) throw "Wire heat observation clock moved backwards";
    heating.step(lastHeatTime < 0 ? 0 : now - lastHeatTime);
    lastHeatTime = now;
    var outputs = robot.heaters;
    if (outputs == null) throw "Wire output disappeared during playback";
    var reportedDuty = outputs.reading(configuration.heaterName).duty;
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
    commandedProvenance = new Provenance(0, 0, 0);
    lastHeatTime = -1;
    var heaters = robot.heaters;
    if (heaters == null) throw "Wire output disappeared during reset";
    heaters.reset();
    plant = configuration.newPlant();
    heating = new WireHeating(plant, heaters, configuration.heaterName);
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
  public var value:ToolpathMotionBinding;

  public function new(value:ToolpathMotionBinding) {
    this.value = value;
  }
}

private class InputRef {
  public var fn:(String) -> Null<EventValue>;

  public function new(fn:(String) -> Null<EventValue>) {
    this.fn = fn;
  }
}
