package toolpathkit.motion;

import cnckit.CncController;
import cnckit.controller.RobotInterfaceAlarm;
import cnckit.controller.RobotInterfaceChannels;
import motionkit.event.EventValue;
import motionkit.program.MotionProgram;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.MotionSystem;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.PlanCheck.PlanCheckOptions;
import motionkit.robot.PlanCheck;
import motionkit.robot.PublishedPathClockSettings;
import motionkit.robot.SessionState;
import motionkit.robot.StepperSlip;
import nativekit.scene.GeometryData;
import nativekit.sim.SimSession;
import processkit.session.AssemblyRobot;
import processkit.session.SessionBuildContext;
import processkit.session.SimulationAssemblyParts.SimulationAssemblyPart;
import processkit.session.SimulationAssemblyParts;
import robotkit.device.DeviceBinding;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.runtime.EncoderMonitor;
import RobotKitRuntime;
import robotkit.simulation.Simulation;
import toolpathkit.motion.CncStockController.CncCompletedStock;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.tool.Tool;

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
    return new ToolpathChannels(job.channelScope);
  }

  public static function processChannels(job:CncJob, interfaceManaged:Bool = false):Array<ProcessChannelDeclaration> {
    var channels = channelsFor(job);
    var result = [
      new ProcessChannelDeclaration(channels.spindleSpeed, ProcessEventValue.Analog(0.0)),
      new ProcessChannelDeclaration(channels.spindleDirection, ProcessEventValue.Analog(0.0)),
      new ProcessChannelDeclaration(channels.coolantMist, ProcessEventValue.Digital(false)),
      new ProcessChannelDeclaration(channels.coolantFlood, ProcessEventValue.Digital(false))
    ];
    if (interfaceManaged)
      result.push(new ProcessChannelDeclaration(RobotInterfaceChannels.alarmCodeChannel(job.channelScope),
        ProcessEventValue.Analog(0.0)));
    return result;
  }

  final project:SessionBuildContext;
  final job:CncJob;
  final setupCoordinates:Map<String, {index:Int, initial:Float}> = [];
  final simulation:Simulation;
  final spindlePart:SimulationAssemblyPart;
  final machineRobotIndex:Int;
  final stocks = new CncStockController();
  final channels:ToolpathChannels;
  final toolsByNumber = new Map<Int, Tool>();
  final initialTool:Int;
  final toolShape:Null<Tool->GeometryData>;
  final toolObject:Null<String>;
  final interfaceManaged:Bool;
  final interfaceBridge:Null<CncRobotInterfaceBridge>;
  final loadPosition:Array<Float>;
  final recipe:MachiningRecipe;
  final spindleVelocityJoint:Int;
  final cellInput:Null<String->Null<EventValue>>;

  var kindBySource = new Map<Provenance, MoveKind>();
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

  public var rapidDisplacement(default, null):Array<Float> = [];
  public final completedStocks:Array<CncCompletedStock>;
  public var loadedTool(default, null):Int;
  public var stock(get, never):Null<MachiningStock>;
  /** Whether the cut stock is contoured for the scene as it changes; a measurement that only reads the stock turns it off. */
  public var showStock(get, set):Bool;
  public var cuttingSeconds(get, never):Float;
  public var meshingSeconds(get, never):Float;
  /** Fraction of active CNC-cycle time with the spindle turning. */
  public var spindleUtilization(default, null):Float = 0.0;
  /** The interlock alarm currently published by the machine's robot interface. */
  public var interfaceAlarm(get, never):RobotInterfaceAlarm;
  /** The machine's zone scanner reading at the last interface update: a robot body is in its zone. */
  public var robotInZone(get, never):Bool;
  /** Sensor selected from the assembled machine; null on routers without at-speed feedback. */
  public final atSpeedSensorId:Null<String>;

  inline function get_stock():Null<MachiningStock> return stocks.shown;
  inline function get_showStock():Bool return stocks.showStock;
  inline function set_showStock(value:Bool):Bool return stocks.showStock = value;
  inline function get_cuttingSeconds():Float return stocks.cuttingSeconds;
  inline function get_meshingSeconds():Float return stocks.meshingSeconds;
  inline function get_interfaceAlarm():RobotInterfaceAlarm
    return interfaceBridge == null ? RobotInterfaceAlarm.None : interfaceBridge.alarm;
  inline function get_robotInZone():Bool return interfaceBridge != null && interfaceBridge.robotInZone;

  /**
   * `robot` is `project`'s assembly, simulated in `simulation`. The simulated
   * joints read from the assembly's starting pose, so each axis maps machine coordinates onto them
   * with that pose as its offset.
   */
  public function new(job:CncJob,
      robot:AssemblyRobot,
      simulation:Simulation,
      project:SessionBuildContext,
      session:SimSession,
      assemblyParts:SimulationAssemblyParts,
      ?cellInput:String->Null<EventValue>,
      ?check:PlanCheckOptions,
      interfaceManaged:Bool = false) {
    if (job.axes.length != 3) throw "A CNC job needs its X, Y and Z axes";
    var definition = project.assemblyDefinition(), physical = project.physical();
    if (definition == null || physical == null) throw "A CNC job needs the project's machine";
    var resolvedCheck = check == null ? new PlanCheckOptions() : check.copy();
    var metresPerUnit = physical.metresPerUnit;
    channels = channelsFor(job);
    this.job = job;
    this.simulation = simulation;
    this.cellInput = cellInput;
    this.project = project;
    this.interfaceManaged = interfaceManaged;
    this.completedStocks = stocks.completed;
    var load = job.loadPosition;
    if (interfaceManaged && (load == null || load.length != 3))
      throw "A robot-tended CNC job needs its three-axis load position";
    loadPosition = load == null ? [] : load.copy();
    interfaceBridge = interfaceManaged ? CncRobotInterfaceBridge.bind(robot, job, cellInput) : null;
    var placement = project.placement();
    if (placement == null) throw "A CNC job needs the machine's saved placement";
    // Robot coordinates start at the placed pose; setup conditions use absolute assembly SI coordinates.
    var jobSetupJoints = job.setupJoints;
    if (jobSetupJoints != null) for (condition in jobSetupJoints) {
      var matches = [for (joint in definition.joints) if (joint.id == condition.joint) joint];
      var index = -1;
      for (i in 0...robot.model.joints.length) if ('${robot.model.joints[i].id}' == condition.joint) index = i;
      if (matches.length != 1 || index < 0) throw 'Missing CNC setup joint "${condition.joint}"';
      var factor = '${matches[0].type}' == "prismatic" ? metresPerUnit : 1.0;
      setupCoordinates.set(condition.joint, {index: index, initial: placement.joint(condition.joint) * factor});
    }

    var steady = resolvedCheck.steady;
    var machineModel = job.controller == null ? robot.model : DeviceBinding.planningModel(robot.model,
      job.controller.stepTickHz);
    var axisSetup = CncProgramCompilerSupport.buildAxes(job, definition, machineModel, placement, metresPerUnit,
      steady);
    var axes = axisSetup.axes, start = axisSetup.start, rapid = axisSetup.rapid;
    var top = [for (joint in definition.joints) if (joint.id == job.axes[2]) joint][0].limits.upper;
    if (top == null) throw "The machine's Z axis needs an upper limit";
    recipe = new MachiningRecipe(0.01, 0.0, top * metresPerUnit - 0.001);
    var rotary:Null<String> = job.rotaryAxis, planned = job.axes.copy();
    if (rotary != null) planned.push(rotary);
    if (job.kinematicPreview != true) CncProgramCompilerSupport.requireDriven(machineModel, planned);
    var planning = CncProgramCompilerSupport.planningModel(machineModel, planned, steady);
    var machine = new MachineBinding("machine", job.axes[0], job.axes[1], job.axes[2], rapid, channels);
    if (rotary != null) {
      machine.auxiliaryJoints = [rotary];
      machine.gearJointIds = planned;
    }
    rapidDisplacement = interfaceManaged || job.kinematicPreview == true ? [0.0,
      0.0, 0.0] : robotkit.model.DriveLoads.rapidDisplacement(machineModel, job.axes, steady);
    var clearanceStocks = CncProgramCompilerSupport.clearanceStocksFor(job, placement, start, metresPerUnit,
      interfaceManaged, rotary);
    var binding = new ToolpathMotionBinding(machine,
      new MotionSystemBlueprint(planning.model, robot.blueprint, axes, session.fixedTimestep()));
    binding.compiler.planCheck = job.kinematicPreview == true ? null : new PlanCheck(machineModel, planned,
      resolvedCheck);
    var controller = new CncController();
    if (rotary != null) controller.setRotaryAxis(rotary);
    for (tool in job.tools) {
      controller.toolLibrary.set(tool);
      toolsByNumber.set(tool.number, tool);
    }
    controller.setWorkOffset(54, job.workOffset[0], job.workOffset[1], job.workOffset[2]);
    if (job.workOffsets != null) for (entry in job.workOffsets) controller.setWorkOffset(entry.number,
      entry.offset[0], entry.offset[1], entry.offset[2]);
    var startLoads = [for (id in job.axes) robotkit.model.DriveLoads.basicForAxis(machineModel, id)];
    var loadPositionCopy = loadPosition;
    function compileFromPosition(position:spatialkit.Vec3) {
      return CncProgramCompilerSupport.compileProgram(job, controller, machine, startLoads, clearanceStocks,
        rapidDisplacement, interfaceManaged, loadPositionCopy, position);
    }

    var spindleLink = robot.part("project:" + job.spindle);
    this.spindlePart = assemblyParts.get("project:" + job.spindle);
    machineRobotIndex = spindleLink.robotIndex;
    var sensorId:Null<String> = null, sensorJoint = -1;
    for (sensor in robot.blueprint.sensors) if (sensor.kind == "at_speed"
      && sensor.joint >= 0 && robot.blueprint.joints[sensor.joint].childLink == spindleLink.linkIndex) {
      if (sensorId != null) throw 'Spindle "${job.spindle}" has multiple readiness sensors';
      sensorId = sensor.id;
      sensorJoint = sensor.joint;
    }
    var processOwned = robot.blueprint.processJoints();
    for (joint in robot.blueprint.joints) if (joint.childLink == spindleLink.linkIndex && processOwned[joint.joint]
      && sensorId == null) throw 'Process spindle "${job.spindle}" needs its own readiness sensor';
    atSpeedSensorId = sensorId;
    spindleVelocityJoint = sensorJoint;
    var initialCompiled = compileFromPosition(new spatialkit.Vec3(start[0], start[1], start[2]));
    kindBySource = initialCompiled.kinds;
    parkingComplete = !interfaceManaged;
    if (interfaceManaged) parkingProgram = CncProgramCompilerSupport.compileParkingProgram(controller, machine, start,
      loadPosition);
    initialTool = job.loadedTool == null ? -1 : job.loadedTool;
    loadedTool = initialTool;
    stocks.registerSources(job, assemblyParts, interfaceManaged);
    toolObject = job.toolPart == null ? null : "project:" + job.toolPart;
    toolShape = job.toolPart == null ? null : CncProgramCompilerSupport.toolShapeIn(job.toolPart, job.spindle,
      placement, project, metresPerUnit);
    var robotIndex = spindleLink.robotIndex;
    var axisJoint = new Map<String, Int>();
    for (index in 0...job.axes.length) axisJoint.set(job.axes[index], planning.indices[index]);
    var localEncoders = new EncoderMonitor(robot.model, [for (_ in robot.model.joints) 0.0]);
    var localSlip = new StepperSlip(robot.robot.description().couplings, axisJoint,
      (joint, offset) -> simulation.setJointSlip(robotIndex, joint, offset));
    var readCellInput = cellInput;
    var bridge = interfaceBridge;
    var completionTolerance = [for (index in planning.indices) {
      var axisLoad = robotkit.model.DriveLoads.basicForAxis(machineModel, machineModel.joints[index].id);
      axisLoad == null ? 1e-5 : Math.max(1e-5, axisLoad.stepResolution() * (1.0 + 1e-9));
    }];
    super(robot, session, job.source, job.loop, check, {solver: binding.solver,
      axisJoints: planning.indices,
      program: initialCompiled.program,
      sourceMap: initialCompiled.sourceMap,
      compileFrom: position -> {
        var compiled = compileFromPosition(position);
        kindBySource = compiled.kinds;
        program = compiled.program;
        sourceMap = compiled.sourceMap;
        return compiled.compiled;
      },
        newHoming: () -> {
      var hasHomes = false;
      for (contact in robot.blueprint.switches) if (contact.role == "home") hasHomes = true;
      if (!hasHomes) return null;
      var view = new MotionSystem(robot.robot,
        new MotionSystemBlueprint(machineModel, robot.blueprint, axes, session.fixedTimestep()));
      view.configureRuntimeHoming(robot.runtime, () -> {
        localSlip.rebaseAfterHoming();
        localEncoders.reset(robot.runtime.snapshot().q.toArray());
      }, simulation.homingSides(robotIndex));
      return view;
    },
      newMotion: () -> {
      var state = robot.runtime.snapshot();
      var currentBinding = new ToolpathMotionBinding(machine, binding.blueprint, state.modelRevision,
        state.calibrationRevision);
      currentBinding.compiler.planCheck = binding.compiler.planCheck;
      var made = new ManipulatorMotion(robot.robot, currentBinding.compiler, channel -> {
        if (channel == channels.spindleAtSpeed) return spindleAtSpeed();
        if (!channel.startsWith(channels.toolChangePrefix)) {
          var reader = readCellInput;
          return reader == null ? null : reader(channel);
        }
        var number = (switch Int.parse(channel.substr(channels.toolChangePrefix.length).trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (number == null
          || !toolsByNumber.exists(number)) throw 'The machining program loads unknown tool $channel';
        if (number != loadedTool) {
          var currentBridge = bridge;
          if (currentBridge != null) {
            currentBridge.pendingToolChange = true;
            return EventValue.Digital(false);
          }
          loadedTool = number;
          if (stocks.shown != null) stocks.shown.load(toolsByNumber.get(number));
        }
        return EventValue.Digital(true);
      }, () -> robot.runtime.pollEvents(), planning.indices, completionTolerance, null,
        new PublishedPathClockSettings(binding.blueprint.ownerPeriodSeconds(), 60, 0.001));
      made.slip = localSlip;
      return made;
    },
      slip: localSlip,
      encoders: localEncoders});
  }

  override public function feed():Void {
    if (failure != null) return;
    var setupJoints = job.setupJoints;
    if (setupJoints != null) {
      var positions = robot.robot.snapshot().positions;
      for (condition in setupJoints) {
        var coordinate = setupCoordinates.get(condition.joint);
        var actual = coordinate == null ? Math.NaN : coordinate.initial + positions.get(coordinate.index);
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
    var sensorId = atSpeedSensorId;
    if (sensorId == null) return EventValue.Digital(true);
    var frames = robot.robot.snapshot().sensors;
    for (index in 0...frames.length) {
      var frame = frames.get(index);
      if (frame.sensorId == sensorId) return EventValue.Digital(frame.values.length > 0 && frame.values.get(0) >= 0.5);
    }
    return EventValue.Digital(false);
  }

  /** A tended machine first moves to its load position, where the robot can reach the vise. */
  override function prepare():Bool {
    if (!interfaceManaged || parkingComplete) return true;
    var park = parkingProgram;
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
    var bridge = interfaceBridge;
    if (bridge != null) bridge.update(robot, cellInput, session.fixedTimestep(), session.simulationTime(),
      spindleStopped(), axesAtLoad(), passFinished, motion.running, () -> motion.hold());
  }

  override function startsPass():Bool {
    var bridge = interfaceBridge;
    if (bridge != null) return bridge.startRequested && (!started || (motion.completed && !motion.running
      && passCounted));
    return super.startsPass() && (!started || pendingContinuation == null);
  }

  override function beginPass():Void {
    if (job.stocks.length > 0) {
      var bridge = interfaceBridge;
      if (bridge != null) stocks.activate(job,
        stocks.stockAtPresenceInput(job, robot, simulation, machineRobotIndex, bridge.sensorIds.presence), loadedTool,
        toolsByNumber, spindlePart);
      else if (stocks.active == null) stocks.activate(job, job.stocks[0], loadedTool, toolsByNumber, spindlePart);
    }
    continuation = null;
    var bridge = interfaceBridge;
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
      var bridge = interfaceBridge;
      var spindleWindow = if (bridge != null) bridge.lastOutputs != null
        && bridge.lastOutputs.inCycle else started && motion.running;
      if (spindleWindow) {
        var velocities = robot.robot.snapshot().velocities;
        var elapsed = session.fixedTimestep();
        spindleIntervalSeconds += elapsed;
        if (spindleVelocityJoint >= 0
          && spindleVelocityJoint < velocities.length && Math.abs(velocities.get(spindleVelocityJoint))
          > SPINDLE_STANDSTILL_RPM * (2.0 * Math.PI / 60.0)) spindleTurningSeconds += elapsed;
        spindleUtilization = spindleTurningSeconds / spindleIntervalSeconds;
      }
    }
    stocks.follow(at, provenance, continuation != null, kindBySource);
    if (interfaceManaged && passFinished) stocks.finish(project);
  }

  function spindleStopped():Bool {
    var stoppedCommand = switch robot.runtime.channelValue(channels.spindleSpeed) {
      case Analog(value):
        Math.abs(value) <= SPINDLE_STANDSTILL_RPM;
      case _:
        false;
    };
    if (!stoppedCommand || spindleVelocityJoint < 0) return false;
    var velocities = robot.robot.snapshot().velocities;
    if (spindleVelocityJoint >= velocities.length) return false;
    return Math.abs(velocities.get(spindleVelocityJoint)) <= SPINDLE_STANDSTILL_RPM * (2.0 * Math.PI / 60.0);
  }

  function axesAtLoad():Bool {
    if (loadPosition.length != 3) return false;
    var positions = robot.robot.snapshot().positions;
    var machine = solver.forward([for (index in axisJoints) positions.get(index)]);
    return Math.abs(machine.x - loadPosition[0]) <= 0.001
      && Math.abs(machine.y - loadPosition[1]) <= 0.001 && Math.abs(machine.z - loadPosition[2]) <= 0.001;
  }

  function restartInterlocksReady():Bool {
    var bridge = interfaceBridge;
    return bridge == null || bridge.restartInterlocksReady(robot);
  }

  override public function canRestart():Bool return restartInterlocksReady();

  override public function title():String return "CNC PROGRAM";

  override public function statusDetail():String {
    var active = spindleUtilization > 0.0, percent = Math.round(spindleUtilization * 1000);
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
      var at = entry.provenance.line;
      if (at < line || entry.endDistance <= entry.startDistance) continue;
      if (best == null
        || at < best.provenance.line || (at == best.provenance.line && entry.opIndex < best.opIndex)) best = entry;
    }
    if (best == null) return false;
    var safety = robot.robot.snapshot().safety;
    if ((safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT) && motion.running) motion.abort();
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
    var request = restartRequest;
    if (request != null) {
      var run = new MachiningRun(recipe, program, motion, channels);
      if (motion.running && !(switch (motion.sessionState()) {
        case SessionState.Held: true;
        default: false;
      })) motion.hold();
      else if (motion.running) {
        pendingContinuation = run.prepareRestart(request.op, request.distance);
        restartRequest = null;
      } else {
        pendingContinuation = run.continuationFrom(request.op, request.distance);
        restartRequest = null;
      }
    }
    var next = pendingContinuation;
    if (next == null || motion.running || !(switch (motion.sessionState()) {
      case SessionState.Idle: true;
      default: false;
    })) return;
    var snapshot = robot.robot.snapshot();
    if (snapshot.trajectoryActive || snapshot.trajectoryQueueDepth > 0 || snapshot.safety != 0) return;
    new MachiningRun(recipe, program, motion, channels).resumePrepared(next);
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
    var bridge = interfaceBridge;
    if (bridge != null) bridge.reset(robot.runtime);
    parkingStarted = false;
    parkingComplete = !interfaceManaged;
    spindleUtilization = 0.0;
    spindleIntervalSeconds = 0.0;
    spindleTurningSeconds = 0.0;
    stocks.reset(project, job.stocks);
  }

  override public function present():Void {
    var shape = toolShape, toolId = toolObject;
    if (shape != null && toolId != null && shownTool != loadedTool) {
      var tool = toolsByNumber.get(loadedTool);
      if (tool != null) project.runtimeGeometry().setRuntimeGeometry(toolId, shape(tool));
      shownTool = loadedTool;
    }
    stocks.present(project, session.simulationTime());
  }

  override public function dispose(?releases:Array<Void->Void>):Void {
    stocks.dispose(project, job.stocks, releases);
    if (toolObject != null) project.runtimeGeometry().clearRuntimeGeometry(toolObject);
    shownTool = -1;
  }
}
