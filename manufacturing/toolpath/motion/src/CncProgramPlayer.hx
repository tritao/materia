package materia.toolpath.motion;

import RobotKitRuntime;
import materia.cnc.CncController;
import materia.cnc.controller.RobotInterfaceAlarm;
import materia.cnc.controller.RobotInterfaceChannels;
import materia.motion.event.EventValue;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.MotionSystem;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.PlanCheck;
import materia.motion.robot.PlanCheck.PlanCheckOptions;
import materia.motion.robot.PublishedPathClockSettings;
import materia.motion.robot.SessionState;
import materia.motion.robot.StepperSlip;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuildContext;
import materia.process.session.SimulationAssemblyParts;
import materia.process.session.SimulationAssemblyParts.SimulationAssemblyPart;
import materia.robot.device.DeviceBinding;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.runtime.EncoderMonitor;
import materia.robot.simulation.Simulation;
import materia.toolpath.motion.CncStockController.CncCompletedStock;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;
import nativekit.scene.GeometryData;
import nativekit.sim.SimSession;

typedef CncProgramPlayerOptions = {
  ?cellInput:(String) -> Null<EventValue>,
  ?check:PlanCheckOptions,
  ?interfaceManaged:Bool
}

/**
 * Runs a project's CNC job on its simulated assembly robot: the G-code is compiled against the
 * machine's axes and streamed to the robot runtime as trajectory segments by MotionKit, before each
 * simulation tick. A looping job starts again once the program completes.
 */
class CncProgramPlayer extends ToolpathPlayer {
  /** Assumed encoder deadband: the cell treats the spindle as stopped below 5 rpm. */
  static inline final SPINDLE_STANDSTILL_RPM = 5.0;

  /** Spindle and coolant channels a CNC program's events need on the machine's runtime. */
  public static function channelsFor(job:CncJob):ToolpathChannels {
    return ToolpathChannels(job.channelScope);
  }

  public static function processChannels(job:CncJob, interfaceManaged:Bool = false):Array<ProcessChannelDeclaration> {
    final channels = channelsFor(job);
    final result = [
      ProcessChannelDeclaration(channels.spindleSpeed, ProcessEventValue.Analog(0.0)),
      ProcessChannelDeclaration(channels.spindleDirection, ProcessEventValue.Analog(0.0)),
      ProcessChannelDeclaration(channels.coolantMist, ProcessEventValue.Digital(false)),
      ProcessChannelDeclaration(channels.coolantFlood, ProcessEventValue.Digital(false))
    ];
    if (interfaceManaged) {
      result.push(ProcessChannelDeclaration(RobotInterfaceChannels.alarmCodeChannel(job.channelScope),
        ProcessEventValue.Analog(0.0)));
    }
    return result;
  }

  final setupCoordinates:Map<String, {index:Int, initial:Float}> = [];
  final spindlePart:SimulationAssemblyPart;
  final machineRobotIndex:Int;
  final stocks = CncStockController();
  final channels:ToolpathChannels;
  final toolsByNumber = Map<Int, Tool>();
  final initialTool:Int;
  final toolShape:Null<(Tool) -> GeometryData>;
  final toolObject:Null<String>;
  final interfaceBridge:Null<CncRobotInterfaceBridge>;
  final loadPosition:Array<Float>;
  final recipe:MachiningRecipe;
  final spindleVelocityJoint:Int;
  final cellInput:Null<(String) -> Null<EventValue>>;
  final interfaceManaged:Bool;

  var kindBySource = Map<Provenance, MoveKind>();
  var shownTool = -1;
  var spindleIntervalSeconds:Float = 0.0;
  var spindleTurningSeconds:Float = 0.0;
  var parkingProgram:Null<MotionProgram> = null;
  var parkingStarted = false;
  var parkingComplete = false;
  var restartRequest:Null<{op:Int, distance:Float}> = null;
  var pendingContinuation:Null<MachiningContinuation> = null;
  var continuation:Null<MachiningContinuation> = null;
  var shownToolNumber = -2147483648;
  var shownSpindlePercent = -1;
  var shownSpindleActive = false;
  var shownStatusDetail = "";

  public private(set) var rapidDisplacement:Array<Float> = [];
  public final completedStocks:Array<CncCompletedStock>;
  public private(set) var loadedTool:Int;
  public var stock:Null<MachiningStock> {
    inline get return stocks.shown;
  }
  /** Whether the cut stock is contoured for the scene as it changes; a measurement that only reads the stock turns it off. */
  public var showStock:Bool {
    inline get return stocks.showStock;
    inline set(value) return stocks.showStock = value;
  }
  public var cuttingSeconds:Float {
    inline get return stocks.cuttingSeconds;
  }
  public var meshingSeconds:Float {
    inline get return stocks.meshingSeconds;
  }
  /** Fraction of active CNC-cycle time with the spindle turning. */
  public private(set) var spindleUtilization:Float = 0.0;
  /** The interlock alarm currently published by the machine's robot interface. */
  public var interfaceAlarm:RobotInterfaceAlarm {
    inline get return interfaceBridge == null ? RobotInterfaceAlarm.None : interfaceBridge.alarm;
  }
  /** The machine's zone scanner reading at the last interface update: a robot body is in its zone. */
  public var robotInZone:Bool {
    inline get return interfaceBridge != null && interfaceBridge.robotInZone;
  }
  /** Sensor selected from the assembled machine; null on routers without at-speed feedback. */
  public final atSpeedSensorId:Null<String>;

  /**
   * `robot` is `project`'s assembly, simulated in `simulation`. The simulated
   * joints read from the assembly's starting pose, so each axis maps machine coordinates onto them
   * with that pose as its offset.
   */
  public function new(final job:CncJob,
      robot:AssemblyRobot,
      final simulation:Simulation,
      final project:SessionBuildContext,
      session:SimSession,
      assemblyParts:SimulationAssemblyParts,
      ?options:CncProgramPlayerOptions) {
    final cellInput = options?.cellInput;
    final check = options?.check;
    final interfaceManaged = options?.interfaceManaged ?? false;
    this.interfaceManaged = interfaceManaged;
    if (job.axes.length != 3) throw "A CNC job needs its X, Y and Z axes";
    final definition = project.assemblyDefinition();
    final physical = project.physical();
    if (definition == null || physical == null) throw "A CNC job needs the project's machine";
    final resolvedCheck = check == null ? PlanCheckOptions() : check.copy();
    final metresPerUnit = physical.metresPerUnit;
    channels = channelsFor(job);
    this.cellInput = cellInput;
    this.completedStocks = stocks.completed;
    final load = job.loadPosition;
    if (interfaceManaged && (load == null || load.length != 3))
      throw "A robot-tended CNC job needs its three-axis load position";
    loadPosition = load == null ? [] : load.copy();
    interfaceBridge = interfaceManaged ? CncRobotInterfaceBridge.bind(robot, job, cellInput) : null;
    final placement = project.placement();
    if (placement == null) throw "A CNC job needs the machine's saved placement";
    // Robot coordinates start at the placed pose; setup conditions use absolute assembly SI coordinates.
    final jobSetupJoints = job.setupJoints;
    if (jobSetupJoints != null) {
      for (condition in jobSetupJoints) {
        final matches = [for (joint in definition.joints) if (joint.id == condition.joint) joint];
        var index = -1;
        for (i in 0...robot.model.joints.length) {
          if ('${robot.model.joints[i].id}' == condition.joint) index = i;
        }
        if (matches.length != 1 || index < 0) throw 'Missing CNC setup joint "${condition.joint}"';
        final factor = '${matches[0].type}' == "prismatic" ? metresPerUnit : 1.0;
        setupCoordinates.set(condition.joint, {index: index, initial: placement.joint(condition.joint) * factor});
      }
    }

    final steady = resolvedCheck.steady;
    final machineModel = job.controller == null ? robot.model : DeviceBinding.planningModel(robot.model,
      job.controller.stepTickHz);
    final axisSetup = CncProgramCompilerSupport.buildAxes(job, definition, machineModel, placement, metresPerUnit,
      steady);
    final axes = axisSetup.axes;
    final start = axisSetup.start;
    final rapid = axisSetup.rapid;
    final top = [for (joint in definition.joints) if (joint.id == job.axes[2]) joint][0].limits.upper;
    if (top == null) throw "The machine's Z axis needs an upper limit";
    recipe = MachiningRecipe(0.01, 0.0, top * metresPerUnit - 0.001);
    final rotary:Null<String> = job.rotaryAxis;
    final planned = job.axes.copy();
    if (rotary != null) planned.push(rotary);
    if (job.kinematicPreview != true) CncProgramCompilerSupport.requireDriven(machineModel, planned);
    final planning = CncProgramCompilerSupport.planningModel(machineModel, planned, steady);
    final machine = MachineBinding("machine", job.axes[0], job.axes[1], job.axes[2], rapid, channels);
    if (rotary != null) {
      machine.auxiliaryJoints = [rotary];
      machine.gearJointIds = planned;
    }
    rapidDisplacement = interfaceManaged || job.kinematicPreview == true ? [0.0,
      0.0, 0.0] : materia.robot.model.DriveLoads.rapidDisplacement(machineModel, job.axes, steady);
    final clearanceStocks = CncProgramCompilerSupport.clearanceStocksFor(job, placement, start, metresPerUnit,
      interfaceManaged, rotary);
    final binding = ToolpathMotionBinding(machine,
      MotionSystemBlueprint(planning.model, robot.blueprint, axes, session.fixedTimestep()));
    binding.compiler.planCheck = job.kinematicPreview == true ? null : PlanCheck(machineModel, planned,
      resolvedCheck);
    final controller = CncController();
    if (rotary != null) controller.setRotaryAxis(rotary);
    for (tool in job.tools) {
      controller.toolLibrary.set(tool);
      toolsByNumber.set(tool.number, tool);
    }
    controller.setWorkOffset(54, job.workOffset[0], job.workOffset[1], job.workOffset[2]);
    if (job.workOffsets != null) {
      for (entry in job.workOffsets) {
        controller.setWorkOffset(entry.number,
          entry.offset[0], entry.offset[1], entry.offset[2]);
      }
    }
    final startLoads = [for (id in job.axes) materia.robot.model.DriveLoads.basicForAxis(machineModel, id)];
    final loadPositionCopy = loadPosition;
    function compileFromPosition(position:materia.spatial.Vec3) {
      return CncProgramCompilerSupport.compileProgram(job, controller, machine, position, {
        startLoads: startLoads,
        clearanceStocks: clearanceStocks,
        rapidDisplacement: rapidDisplacement,
        interfaceManaged: interfaceManaged,
        loadPosition: loadPositionCopy
      });
    }

    final spindleLink = robot.part("project:" + job.spindle);
    this.spindlePart = assemblyParts.get("project:" + job.spindle);
    machineRobotIndex = spindleLink.robotIndex;
    var sensorId:Null<String> = null;
    var sensorJoint = -1;
    for (sensor in robot.blueprint.sensors) {
      if (sensor.kind == "at_speed"
        && sensor.joint >= 0 && robot.blueprint.joints[sensor.joint].childLink == spindleLink.linkIndex) {
        if (sensorId != null) throw 'Spindle "${job.spindle}" has multiple readiness sensors';
        sensorId = sensor.id;
        sensorJoint = sensor.joint;
      }
    }
    final processOwned = robot.blueprint.processJoints();
    for (joint in robot.blueprint.joints) {
      if (joint.childLink == spindleLink.linkIndex && processOwned[joint.joint]
        && sensorId == null) {
        throw 'Process spindle "${job.spindle}" needs its own readiness sensor';
      }
    }
    atSpeedSensorId = sensorId;
    spindleVelocityJoint = sensorJoint;
    final initialCompiled = compileFromPosition(materia.spatial.Vec3(start[0], start[1], start[2]));
    kindBySource = initialCompiled.kinds;
    parkingComplete = !interfaceManaged;
    if (interfaceManaged) {
      parkingProgram = CncProgramCompilerSupport.compileParkingProgram(controller, machine, start,
        loadPosition);
    }
    initialTool = job.loadedTool ?? -1;
    loadedTool = initialTool;
    stocks.registerSources(job, assemblyParts, interfaceManaged);
    toolObject = job.toolPart == null ? null : "project:" + job.toolPart;
    toolShape = job.toolPart == null ? null : CncProgramCompilerSupport.toolShapeIn(job.toolPart, job.spindle,
      placement, project, metresPerUnit);
    final robotIndex = spindleLink.robotIndex;
    final axisJoint = Map<String, Int>();
    for (index in 0...job.axes.length) axisJoint.set(job.axes[index], planning.indices[index]);
    final localEncoders = EncoderMonitor(robot.model, [for (_ in robot.model.joints) 0.0]);
    final localSlip = StepperSlip(robot.robot.description().couplings, axisJoint,
      (joint, offset) -> simulation.setJointSlip(robotIndex, joint, offset));
    final readCellInput = cellInput;
    final bridge = interfaceBridge;
    final completionTolerance = [for (index in planning.indices) {
      final axisLoad = materia.robot.model.DriveLoads.basicForAxis(machineModel, machineModel.joints[index].id);
      axisLoad == null ? 1e-5 : Math.max(1e-5, axisLoad.stepResolution() * (1.0 + 1e-9));
    }];
    super(robot, session, job.source, job.loop, check, {solver: binding.solver,
      axisJoints: planning.indices,
      program: initialCompiled.program,
      sourceMap: initialCompiled.sourceMap,
      compileFrom: position -> {
        final compiled = compileFromPosition(position);
        kindBySource = compiled.kinds;
        program = compiled.program;
        sourceMap = compiled.sourceMap;
        return compiled.compiled;
      },
        newHoming: () -> {
      var hasHomes = false;
      for (contact in robot.blueprint.switches) {
        if (contact.role == "home") hasHomes = true;
      }
      if (!hasHomes) return null;
      final view = MotionSystem(robot.robot,
        MotionSystemBlueprint(machineModel, robot.blueprint, axes, session.fixedTimestep()));
      view.configureRuntimeHoming(robot.runtime, () -> {
        localSlip.rebaseAfterHoming();
        localEncoders.reset(robot.runtime.snapshot().q.toArray());
      }, simulation.homingSides(robotIndex));
      return view;
    },
      newMotion: () -> {
      final state = robot.runtime.snapshot();
      final currentBinding = ToolpathMotionBinding(machine, binding.blueprint, state.modelRevision,
        state.calibrationRevision);
      currentBinding.compiler.planCheck = binding.compiler.planCheck;
      final made = ManipulatorMotion(robot.robot, currentBinding.compiler, channel -> {
        if (channel == channels.spindleAtSpeed) return spindleAtSpeed();
        if (!channel.startsWith(channels.toolChangePrefix)) {
          final reader = readCellInput;
          return reader == null ? null : reader(channel);
        }
        final number = (switch Int.parse(channel.substr(channels.toolChangePrefix.length).trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (number == null
          || !toolsByNumber.exists(number)) {
          throw 'The machining program loads unknown tool $channel';
        }
        if (number != loadedTool) {
          final currentBridge = bridge;
          if (currentBridge != null) {
            currentBridge.pendingToolChange = true;
            return EventValue.Digital(false);
          }
          loadedTool = number;
          stocks.shown?.load(toolsByNumber.get(number));
        }
        return EventValue.Digital(true);
      }, () -> robot.runtime.pollEvents(), planning.indices, {
        completionPositionTolerance: completionTolerance,
        pathClock: PublishedPathClockSettings(binding.blueprint.ownerPeriodSeconds(), 60, 0.001)
      });
      made.slip = localSlip;
      return made;
    },
      slip: localSlip,
      encoders: localEncoders});
  }

  override public function feed():Void {
    if (failure != null) return;
    final setupJoints = job.setupJoints;
    if (setupJoints != null) {
      final positions = robot.robot.snapshot().positions;
      for (condition in setupJoints) {
        final coordinate = setupCoordinates.get(condition.joint);
        final actual = coordinate == null ? Math.NaN : coordinate.initial + positions.get(coordinate.index);
        if (!Math.isFinite(actual) || Math.abs(actual - condition.position) > condition.tolerance) {
          motion.abort();
          fail('Workholding setup changed: joint "${condition.joint}" must be ${condition.position} within ${condition.tolerance}; observed $actual');
          return;
        }
      }
    }
    super.feed();
  }

  function spindleAtSpeed():EventValue {
    final sensorId = atSpeedSensorId;
    if (sensorId == null) return EventValue.Digital(true);
    final frames = robot.robot.snapshot().sensors;
    for (index in 0...frames.length) {
      final frame = frames.get(index);
      if (frame.sensorId == sensorId) return EventValue.Digital(frame.values.length > 0 && frame.values.get(0) >= 0.5);
    }
    return EventValue.Digital(false);
  }

  /** A tended machine first moves to its load position, where the robot can reach the vise. */
  override function prepare():Bool {
    if (!interfaceManaged || parkingComplete) return true;
    final park = parkingProgram;
    if (park == null) throw "Robot-tended CNC machine has no load-position program";
    if (!parkingStarted) {
      motion.run(park);
      parkingStarted = true;
    }
    motion.update(session.fixedTimestep());
    if (motion.failure != null) {
      fail('Machine load-position move: ${motion.failure}');
      return false;
    }
    if (motion.completed) {
      parkingComplete = true;
      compileFrom(machinePositionAtMotionEnd());
      motion = newMotion();
      if (speedOverride != 1.0) motion.setSpeedOverride(speedOverride);
    }
    return false;
  }

  override function beforeStep():Void takeRestart();

  override function exchangeSignals(passFinished:Bool):Void {
    final bridge = interfaceBridge;
    if (bridge != null) {
      bridge.update(robot, cellInput, session.fixedTimestep(), session.simulationTime(), {
        spindleStopped: spindleStopped(),
        axesAtLoad: axesAtLoad(),
        passFinished: passFinished,
        motionRunning: motion.running,
        holdMotion: () -> motion.hold()
      });
    }
  }

  override function startsPass():Bool {
    final bridge = interfaceBridge;
    if (bridge != null) {
      return bridge.startRequested && (!started || (motion.completed && !motion.running
        && passCounted));
    }
    return super.startsPass() && (!started || pendingContinuation == null);
  }

  override function beginPass():Void {
    if (job.stocks.length > 0) {
      final bridge = interfaceBridge;
      if (bridge != null) {
        stocks.activate(job,
          stocks.stockAtPresenceInput(job, robot, simulation, machineRobotIndex, bridge.sensorIds.presence), loadedTool,
          toolsByNumber, spindlePart);
      }
      else if (stocks.active == null) stocks.activate(job, job.stocks[0], loadedTool, toolsByNumber, spindlePart);
    }
    continuation = null;
    final bridge = interfaceBridge;
    if (bridge != null) {
      bridge.startRequested = false;
      bridge.pendingToolChange = false;
    }
  }

  override function stoppedOnPurpose():Bool return pendingContinuation != null || restartRequest != null;

  override function originalAt(op:Int, distance:Float):{op:Int, distance:Float} return continuation == null ? {
    op: op, distance: distance
  } : continuation.originalAt(op, distance);

  override function afterStep(at:{op:Int, distance:Float}, provenance:Null<Provenance>, passFinished:Bool):Void {
    if (encoders.readings.length > 0) {
      final bridge = interfaceBridge;
      final spindleWindow = if (bridge != null) bridge.lastOutputs != null
        && bridge.lastOutputs.inCycle else started && motion.running;
      if (spindleWindow) {
        final velocities = robot.robot.snapshot().velocities;
        final elapsed = session.fixedTimestep();
        spindleIntervalSeconds += elapsed;
        if (spindleVelocityJoint >= 0
          && spindleVelocityJoint < velocities.length && Math.abs(velocities.get(spindleVelocityJoint))
          > SPINDLE_STANDSTILL_RPM * (2.0 * Math.PI / 60.0)) {
          spindleTurningSeconds += elapsed;
        }
        spindleUtilization = spindleTurningSeconds / spindleIntervalSeconds;
      }
    }
    stocks.follow(at, provenance, continuation != null, kindBySource);
    if (interfaceManaged && passFinished) stocks.finish(project);
  }

  function spindleStopped():Bool {
    final stoppedCommand = switch robot.runtime.channelValue(channels.spindleSpeed) {
      case Analog(value):
        Math.abs(value) <= SPINDLE_STANDSTILL_RPM;
      case _:
        false;
    };
    if (!stoppedCommand || spindleVelocityJoint < 0) return false;
    final velocities = robot.robot.snapshot().velocities;
    if (spindleVelocityJoint >= velocities.length) return false;
    return Math.abs(velocities.get(spindleVelocityJoint)) <= SPINDLE_STANDSTILL_RPM * (2.0 * Math.PI / 60.0);
  }

  function axesAtLoad():Bool {
    if (loadPosition.length != 3) return false;
    final positions = robot.robot.snapshot().positions;
    final machine = solver.forward([for (index in axisJoints) positions.get(index)]);
    return Math.abs(machine.x - loadPosition[0]) <= 0.001
      && Math.abs(machine.y - loadPosition[1]) <= 0.001 && Math.abs(machine.z - loadPosition[2]) <= 0.001;
  }

  function restartInterlocksReady():Bool {
    final bridge = interfaceBridge;
    return bridge == null || bridge.restartInterlocksReady(robot);
  }

  override public function canRestart():Bool return restartInterlocksReady();

  override public function title():String return "CNC PROGRAM";

  override public function statusDetail():String {
    final active = spindleUtilization > 0.0;
    final percent = Math.round(spindleUtilization * 1000);
    if (shownToolNumber != loadedTool || shownSpindlePercent != percent || shownSpindleActive != active) {
      shownToolNumber = loadedTool;
      shownSpindlePercent = percent;
      shownSpindleActive = active;
      shownStatusDetail = ' · tool $loadedTool' + (active ? ' · spindle ${percent / 10}%' : "");
    }
    return shownStatusDetail;
  }

  /**
   * Restarts the program at G-code line `line`, or the first line after it that moves.
   * Returns false when no later line moves.
   */
  override public function restartFromLine(line:Int):Bool {
    if (!restartInterlocksReady()) return false;
    var best:Null<ToolpathSourceMapEntry> = null;
    for (entry in sourceMap.entries) {
      final at = entry.provenance.line;
      if (at < line || entry.endDistance <= entry.startDistance) continue;
      if (best == null
        || at < best.provenance.line || (at == best.provenance.line && entry.opIndex < best.opIndex)) {
        best = entry;
      }
    }
    if (best == null) return false;
    final safety = robot.robot.snapshot().safety;
    if ((safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT) && motion.running) {
      motion.abort();
    }
    restartRequest = {op: best.opIndex, distance: best.startDistance};
    clearFailure();
    return true;
  }

  function takeRestart():Void {
    if ((restartRequest != null || pendingContinuation != null) && !restartInterlocksReady()) {
      restartRequest = null;
      pendingContinuation = null;
      return;
    }
    final request = restartRequest;
    if (request != null) {
      final run = MachiningRun(recipe, program, motion, channels);
      if (motion.running && !(switch (motion.sessionState()) {
        case SessionState.Held: true;
        default: false;
      })) {
        motion.hold();
      }
      else if (motion.running) {
        pendingContinuation = run.prepareRestart(request.op, request.distance);
        restartRequest = null;
      } else {
        pendingContinuation = run.continuationFrom(request.op, request.distance);
        restartRequest = null;
      }
    }
    final next = pendingContinuation;
    if (next == null || motion.running || !(switch (motion.sessionState()) {
      case SessionState.Idle: true;
      default: false;
    })) {
      return;
    }
    final snapshot = robot.robot.snapshot();
    if (snapshot.trajectoryActive || snapshot.trajectoryQueueDepth > 0 || snapshot.safety != 0) return;
    MachiningRun(recipe, program, motion, channels).resumePrepared(next);
    continuation = next;
    pendingContinuation = null;
    started = true;
    passCounted = false;
  }

  override function resetJob():Void {
    restartRequest = null;
    pendingContinuation = null;
    continuation = null;
    loadedTool = initialTool;
    final bridge = interfaceBridge;
    bridge?.reset(robot.runtime);
    parkingStarted = false;
    parkingComplete = !interfaceManaged;
    spindleUtilization = 0.0;
    spindleIntervalSeconds = 0.0;
    spindleTurningSeconds = 0.0;
    stocks.reset(project, job.stocks);
  }

  override public function present():Void {
    final shape = toolShape;
    final toolId = toolObject;
    if (shape != null && toolId != null && shownTool != loadedTool) {
      final tool = toolsByNumber.get(loadedTool);
      if (tool != null) project.runtimeGeometry().setRuntimeGeometry(toolId, shape(tool));
      shownTool = loadedTool;
    }
    stocks.present(project, session.simulationTime());
  }

  override public function dispose(?releases:Array<() -> Void>):Void {
    stocks.dispose(project, job.stocks, releases);
    if (toolObject != null) project.runtimeGeometry().clearRuntimeGeometry(toolObject);
    shownTool = -1;
  }
}
