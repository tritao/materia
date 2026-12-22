package toolpathkit.motion;

import cnckit.CncCompiler;
import cnckit.CncController;
import cnckit.CncDiagnostic.CncSeverity;
import cnckit.controller.RobotInterface;
import cnckit.controller.RobotInterfaceAlarm;
import cnckit.controller.RobotInterfaceChannels;
import cnckit.controller.RobotInterfaceInput;
import cnckit.controller.RobotInterfaceOutputs;
import cnckit.controller.RobotInterfaceRole;
import materia.assembly.AssemblyFrames;
import motionkit.axis.MotionAxisBlueprint;
import motionkit.event.EventValue;
import motionkit.program.MotionProgram;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.MotionSystem;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.PlanCheck.PlanCheckOptions;
import motionkit.robot.PlanCheck;
import motionkit.robot.PlanningLimits;
import motionkit.robot.SessionState;
import motionkit.robot.StepperSlip;
import nativekit.scene.GeometryData;
import nativekit.sim.SimSession;
import processkit.session.AssemblyRobot;
import processkit.session.SessionAssemblyPlacement;
import processkit.session.SessionBuildContext;
import processkit.session.SimulationAssemblyParts.SimulationAssemblyPart;
import processkit.session.SimulationAssemblyParts;
import robotkit.device.DeviceBinding;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.model.Joint;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.SteadyLoads;
import robotkit.runtime.EncoderMonitor;
import RobotKitRuntime;
import robotkit.simulation.Simulation;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.motion.CncJob.CncJobStock;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.path.ToolpathFrame;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.tool.Tool;

/**
 * A project's machining job, as its generator describes it (see SceneArtifactMachining), with
 * lengths in metres. Joint ids name the machine's X, Y and Z axes, whose positions are machine
 * coordinates of the spindle's gauge line: the origin of the `spindle` part, whose +Z runs up the
 * spindle axis. Each tool hangs its length below it.
 */
/**
 * Runs a project's CNC job on its simulated assembly robot: the G-code is compiled against the
 * machine's axes and streamed to the robot runtime as trajectory segments by MotionKit, before each
 * simulation tick. A looping job starts again once the program completes.
 */
class CncProgramPlayer extends ToolpathPlayer {
  /** Stock geometry goes to the scene at most this often, in simulated seconds. */
  static inline final STOCK_REFRESH = 0.1;
  /** Ray spacing of the simulated stock, in metres. */
  static inline final STOCK_SPACING = 0.0005;
  /** Assumed encoder deadband: the cell treats the spindle as stopped below 5 rpm. */
  static inline final SPINDLE_STANDSTILL_RPM = 5.0;
  static final INTERFACE_ALARM_CODE_BITS = RobotInterfaceChannels.alarmCodeBits();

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

  final simulation:Simulation;
  final assemblyParts:SimulationAssemblyParts;
  var kindBySource = new Map<Provenance, MoveKind>();
  public var rapidDisplacement(default, null):Array<Float> = [];
  final stockSources:Map<String, {part:SimulationAssemblyPart, source:CncJobStock}> = new Map();
  var stockObject:Null<String>;
  var activeStockOccurrence:Null<String>;
  var activeRawVolume:Float = 0.0;
  final spindlePart:SimulationAssemblyPart;
  final machineRobotIndex:Int;
  var activeStock:Null<MachiningStock> = null;
  final allStocks:Array<MachiningStock> = [];
  public final completedStocks:Array<{
    occurrence:String,
    removedVolume:Float,
    rawVolume:Float,
    finishedMass:Float,
    targetMass:Float,
    massError:Float,
    leftover:Float,
    gouge:Float,
    rapidContacts:Int,
    collisions:Int
  }> = [];
  final channels:ToolpathChannels;
  final toolsByNumber = new Map<Int, Tool>();
  /** The tool in the spindle at the start, and now; -1 for none. */
  final initialTool:Int;
  public var loadedTool(default, null):Int;
  /** The tool the scene shows, and how to draw one in the spindle, when the job names its part. */
  var shownTool = -1;
  final toolShape:Null<Tool->GeometryData>;
  final toolObject:Null<String>;
  /** The stock the job is cutting, when it has one. */
  public var stock(default, null):Null<MachiningStock> = null;
  var stockShownAt = Math.NEGATIVE_INFINITY;
  /** Wall-clock seconds spent cutting and meshing the stock, for profiling. */
  public var cuttingSeconds(default, null):Float = 0.0;
  public var meshingSeconds(default, null):Float = 0.0;
  /** Fraction of active CNC-cycle time with the spindle turning. */
  public var spindleUtilization(default, null):Float = 0.0;
  var spindleIntervalSeconds:Float = 0.0;
  var spindleTurningSeconds:Float = 0.0;
  var commandedKind:MoveKind = MoveKind.Rapid;
  var commandedOp = -1;
  var commandedProvenance = new Provenance(0, 0, 0);
  final interfaceManaged:Bool;
  var robotInterface:Null<RobotInterface>;
  final interfaceAlarmCodeChannel:Null<String>;
  /** The interface's door and vise valves, held through each stroke the PLC commands. */
  final doorValve:Null<robotkit.control.DoubleSolenoidDriver>;
  final viseValve:Null<robotkit.control.DoubleSolenoidDriver>;
  final interfaceSensorIds:Null<{
    doorOpen:String,
    doorClosed:String,
    viseOpen:String,
    viseClamped:String,
    presence:String,
    robotZone:String,
    airPressure:String
  }>;
  /** The declared load position of a robot-tended job; empty for a free-running machine. */
  final loadPosition:Array<Float>;
  var parkingProgram:Null<MotionProgram> = null;
  var parkingStarted = false;
  var parkingComplete = false;
  var startRequested = false;
  var pendingToolChange = false;
  var lastInterfaceOutputs:Null<RobotInterfaceOutputs> = null;
  var lastInterfaceSafety:Int = RobotKitRuntimeConstants.RK_SAFETY_READY;
  /** The interlock alarm currently published by the machine's robot interface. */
  public var interfaceAlarm(default, null):RobotInterfaceAlarm = RobotInterfaceAlarm.None;
  /** The machine's zone scanner reading at the last interface update: a robot body is in its zone. */
  public var robotInZone(default, null):Bool = false;
  final recipe:MachiningRecipe;
  /** Sensor selected from the assembled machine; null on routers without at-speed feedback. */
  public final atSpeedSensorId:Null<String>;
  final spindleVelocityJoint:Int;
  final cellInput:Null<String->Null<EventValue>>;
  /** The restart the operator asked for, until the machine can take it. */
  var restartRequest:Null<{op:Int, distance:Float}> = null;
  var pendingContinuation:Null<MachiningContinuation> = null;
  /** The restarted program running now, which maps back to the program's lines. */
  var continuation:Null<MachiningContinuation> = null;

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
    this.assemblyParts = assemblyParts;
    this.cellInput = cellInput;
    this.project = project;
    this.interfaceManaged = interfaceManaged;
    var load = job.loadPosition;
    if (interfaceManaged && (load == null || load.length != 3))
      throw "A robot-tended CNC job needs its three-axis load position";
    loadPosition = load == null ? [] : load.copy();
    robotInterface = interfaceManaged ? new RobotInterface() : null;
    interfaceAlarmCodeChannel = interfaceManaged ? RobotInterfaceChannels.alarmCodeChannel(job.channelScope) : null;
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
    // Apply the controller pulse ceiling to stepper planning.
    var machineModel = robot.model;
    var wiring = job.controller;
    if (wiring != null) machineModel = DeviceBinding.planningModel(robot.model, wiring.stepTickHz);
    var axes:Array<MotionAxisBlueprint> = [];
    var start:Array<Float> = [];
    // Rapids ask for the fastest axis speed; the planner still holds each joint to its own limit.
    var rapid = 0.0;
    for (id in job.axes) {
      var joint = [for (joint in definition.joints) if (joint.id == id) joint];
      if (joint.length != 1
        || '${joint[0].type}' != "prismatic") throw 'CNC axis "$id" must be a prismatic joint of the machine';
      var limits = joint[0].limits;
      var lower = limits.lower, upper = limits.upper;
      if (lower == null || upper == null) throw 'CNC axis "$id" needs travel limits';
      var initial = placement.joint(id) * metresPerUnit;
      start.push(initial);
      // The axis is as fast as the joints turning with it and their motors allow, such as its
      // lead screw and the motor turning it.
      // Gravity, rail friction and the drives' drag come off what the motors can accelerate with.
      var coupled = machineModel.coupledLimits(id, steady);
      // A constant rapid acceleration must fit the motor's falling torque
      // envelope at every speed up to this rapid, including gravity and drag.
      if (coupled.velocity != null && coupled.velocity > 0)
        coupled = machineModel.coupledLimits(id, steady, false, coupled.velocity);
      if (coupled.velocity == null
        || coupled.maxAcceleration == null || !(coupled.velocity > 0) || !(coupled.maxAcceleration
        > 0)) throw 'CNC axis "$id" needs velocity and acceleration limits, its own or its motors\'';
      rapid = Math.max(rapid, coupled.velocity);
      axes.push(new MotionAxisBlueprint(id,
        [id],
        lower * metresPerUnit,
        upper * metresPerUnit,
        coupled.velocity,
        coupled.maxAcceleration,
        initial,
        [1.0],
        [-initial]));
    }
    // Plan over the three axes alone: the machine's other joints are fixed mounts, and planning
    // them all made compiling a short program take many seconds.
    // A restart climbs to just below the top of Z travel before crossing to where it resumes.
    var top = [for (joint in definition.joints) if (joint.id == job.axes[2]) joint][0].limits.upper;
    if (top == null) throw "The machine's Z axis needs an upper limit";
    recipe = new MachiningRecipe(0.01, 0.0, top * metresPerUnit - 0.001);
    // A rotary axis the program indexes is planned with the three: an auxiliary joint the A word positions.
    var rotary:Null<String> = job.rotaryAxis, planned = job.axes.copy();
    if (rotary != null) planned.push(rotary);
    if (job.kinematicPreview != true) requireDriven(machineModel, planned);
    var planning = planningModel(machineModel, planned, steady);
    var machine = new MachineBinding("machine", job.axes[0], job.axes[1], job.axes[2], rapid, channels);
    if (rotary != null) {
      machine.auxiliaryJoints = [rotary];
      machine.gearJointIds = planned;
    }
    rapidDisplacement = interfaceManaged || job.kinematicPreview == true ? [0.0,
      0.0, 0.0] : robotkit.model.DriveLoads.rapidDisplacement(machineModel,
      job.axes,
      steady);
    var clearanceStocks:Array<toolpathkit.motion.ClearanceStock> = [];
    // Fixed stock has a known machine frame at compile time. Robot-tended blanks move before their CNC cycle;
    // those retain their existing cell planning until its active-stock pose is available to the compiler.
    // The stock's frame is known at compile time only while it stays put: an indexed stock turns under the spindle.
    if (!interfaceManaged && rotary == null) for (source in job.stockSources) {
      var relative = AssemblyFrames.compose(AssemblyFrames.inverse(placement.worldPose(job.spindle)),
        placement.worldPose(source.occurrence));
      var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
      var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
      for (x in [source.minimum[0], source.maximum[0]]) for (y in [source.minimum[1], source.maximum[1]]) for (z in [
        source.minimum[2],
        source.maximum[2]
      ]) {
        var point = AssemblyFrames.transformPoint(relative, x / metresPerUnit, y / metresPerUnit, z / metresPerUnit);
        var coordinates = [
          point.x * metresPerUnit + start[0],
          point.y * metresPerUnit + start[1],
          point.z * metresPerUnit + start[2]
        ];
        for (axis in 0...3) {
          low[axis] = Math.min(low[axis], coordinates[axis]);
          high[axis] = Math.max(high[axis], coordinates[axis]);
        }
      }
      clearanceStocks.push({minimum: low, maximum: high});
    }
    var binding = new ToolpathMotionBinding(machine,
      new MotionSystemBlueprint(planning.model, robot.blueprint, axes, session.fixedTimestep()));
    // Drive-qualified jobs check torque and drive stretch on every plan. Explicit kinematic
    // previews retain commanded travel/rate limits without claiming motor-load qualification.
    binding.compiler.planCheck = job.kinematicPreview == true ? null : new PlanCheck(machineModel,
      planned,
      resolvedCheck);
    var controller = new CncController();
    if (rotary != null) controller.setRotaryAxis(rotary);
    for (tool in job.tools) {
      controller.toolLibrary.set(tool);
      toolsByNumber.set(tool.number, tool);
    }
    controller.setWorkOffset(54, job.workOffset[0], job.workOffset[1], job.workOffset[2]);
    if (job.workOffsets != null) for (entry in job.workOffsets) controller.setWorkOffset(entry.number,
      entry.offset[0],
      entry.offset[1],
      entry.offset[2]);
    var loadPositionCopy = loadPosition;
    // A program runs from wherever the machine is, so each pass compiles it from there.
    var startLoads = [for (id in job.axes) robotkit.model.DriveLoads.basicForAxis(machineModel, id)];
    function compileProgram(position:Vec3):{
      compiled:ToolpathProgram,
      program:MotionProgram,
      sourceMap:ToolpathSourceMap,
      kinds:Map<Provenance, MoveKind>
    } {
      // Homing reports the physical position, which can straddle an authored
      // stop within the nearest-step cell. Canonicalize only the compiler's
      // initial point; retain measured feedback and strict target/travel checks.
      var coordinates = [position.x, position.y, position.z];
      var travel = machine.travel;
      if (travel != null) {
        var lows = [travel.lower.x, travel.lower.y, travel.lower.z];
        var highs = [travel.upper.x, travel.upper.y, travel.upper.z];
        for (index in 0...3) {
          var load = startLoads[index];
          if (load != null) coordinates[index] = load.planningStartAtStop(coordinates[index], lows[index],
            highs[index]);
        }
      }
      var initial = new Vec3(coordinates[0], coordinates[1], coordinates[2]);
      var compiled = CncCompiler.compileDetailed(job.source,
        controller,
        initial,
        machine.travel);
      var sourceLines = job.source.split("\n");
      var errors = [for (diagnostic in compiled.diagnostics) if (diagnostic.severity == CncSeverity.Error) {
        var message = diagnostic.toString();
        if (diagnostic.span.line > 0
          && diagnostic.span.line <= sourceLines.length) message += ' [${sourceLines[diagnostic.span.line - 1]}]';
        message;
      }];
      if (errors.length
        > 0)
        throw 'The machining program from [${position.x}, ${position.y}, ${position.z}] with G54 ${job.workOffset}: ${errors.join("; ")}';
      checkProgramEndFor(compiled.program, interfaceManaged, loadPositionCopy);
      var protectedProgram = toolpathkit.motion.RapidClearance.apply(compiled.program,
        clearanceStocks,
        rapidDisplacement,
        job.loadedTool == null ? -1 : job.loadedTool);
      var kinds = new Map<Provenance, MoveKind>();
      for (op in protectedProgram.ops) switch op {
        case Move(kind, _, _, _, provenance), MachineMove(kind, _, _, _, provenance):
          kinds.set(provenance, kind);
        case _:
      }
      var lowered = ToolpathMotion.lower(protectedProgram, machine);
      var loweredProgram = lowered.program;
      if (loweredProgram
        == null)
        throw 'The machining program: ${[for (diagnostic in lowered.diagnostics) diagnostic.message].join("; ")}';
      return {
        compiled: compiled.program,
        program: loweredProgram,
        sourceMap: lowered.sourceMap,
        kinds: kinds
      };
    }
    if (interfaceManaged) {
      if (job.controllerId == null
        || cellInput == null) throw "A robot-tended CNC job needs controller ownership and cell signals";
      // The machine names its interlock sensors by role; its door and vise drives are the cylinders on the
      // joints the door and clamp switches observe.
      function sensor(role:RobotInterfaceRole):robotkit.model.Sensor {
        var found = [for (candidate in robot.model.sensors) if (candidate.role == role) candidate];
        if (found.length != 1)
          throw 'Robot-tended CNC machine needs one "$role" interlock sensor, found ${found.length}';
        if (!hasSensor(found[0].id)) throw 'Robot-tended CNC machine has no live "$role" sensor';
        return found[0];
      }
      function observed(role:RobotInterfaceRole):String {
        var joint = sensor(role).joint;
        if (joint == null) throw 'The "$role" switch observes no joint';
        return joint;
      }
      var door = pneumaticDriveFor(robot, observed(DoorOpen));
      var vise = pneumaticDriveFor(robot, observed(ViseClamped));
      if (observed(DoorClosed) != observed(DoorOpen)
        || observed(ViseOpen) != observed(ViseClamped)) throw "Each drive's two switches must observe its one joint";
      var doorB = door.channelB, viseB = vise.channelB;
      if (doorB == null || viseB == null) throw "The door and vise need double-solenoid cylinder outputs";
      doorValve = new robotkit.control.DoubleSolenoidDriver(door.channelA, doorB);
      viseValve = new robotkit.control.DoubleSolenoidDriver(vise.channelA, viseB);
      interfaceSensorIds = {
        doorOpen: sensor(DoorOpen).id,
        doorClosed: sensor(DoorClosed).id,
        viseOpen: sensor(ViseOpen).id,
        viseClamped: sensor(ViseClamped).id,
        presence: sensor(PartPresent).id,
        robotZone: sensor(RobotZone).id,
        airPressure: sensor(AirPressureOk).id
      };
    } else {
      doorValve = null;
      viseValve = null;
      interfaceSensorIds = null;
    }
    var spindleLink = robot.part("project:" + job.spindle);
    this.spindlePart = assemblyParts.get("project:" + job.spindle);
    machineRobotIndex = spindleLink.robotIndex;
    var sensorId:Null<String> = null;
    var sensorJoint = -1;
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
    // Compiling from the starting pose now reports a bad program before the simulation starts.
    var initialCompiled = compileProgram(new Vec3(start[0], start[1], start[2]));
    kindBySource = initialCompiled.kinds;
    parkingComplete = !interfaceManaged;
    if (interfaceManaged) {
      var parkSource = 'G21 G90 G53 G0 X${machineMillimetres(loadPosition[0])} '
        + 'Y${machineMillimetres(loadPosition[1])} Z${machineMillimetres(loadPosition[2])}\nM2';
      var parked = CncCompiler.compileDetailed(parkSource,
        controller,
        new Vec3(start[0], start[1], start[2]),
        machine.travel);
      var parkErrors = [for (diagnostic in parked.diagnostics) if (diagnostic.severity
        == CncSeverity.Error) diagnostic.toString()];
      if (parkErrors.length > 0) throw 'Machine load-position move: ${parkErrors.join("; ")}';
      var loweredPark = ToolpathMotion.lower(parked.program, machine);
      var parkProgram = loweredPark.program;
      if (parkProgram == null) throw "Machine load-position move did not lower";
      parkingProgram = parkProgram;
    }
    initialTool = job.loadedTool == null ? -1 : job.loadedTool;
    loadedTool = initialTool;
    stockObject = null;
    activeStockOccurrence = null;
    if (job.stocks == null || job.stockSources == null || job.stockSources.length
      != job.stocks.length) throw "CNC job stock occurrences and generated stock geometry do not match";
    for (source in job.stockSources) {
      if (job.stocks.indexOf(source.occurrence) < 0 || stockSources.exists(source.occurrence))
        throw 'CNC stock geometry has an unexpected occurrence "${source.occurrence}"';
      var part = assemblyParts.get("project:" + source.occurrence);
      if (interfaceManaged
        && !part.freeObject) throw 'Robot-tended CNC stock "${source.occurrence}" must be a free dynamic part';
      stockSources.set(source.occurrence, {part: part, source: source});
    }
    toolObject = job.toolPart == null ? null : "project:" + job.toolPart;
    toolShape = job.toolPart == null ? null : toolShapeIn(job.toolPart, job.spindle, placement, project, metresPerUnit);
    // Spindle-speed handshakes read the assembled machine's at-speed sensor. A router with no
    // spindle feedback keeps the existing ready behavior; tool changes remain operator inputs.
    var robotIndex = spindleLink.robotIndex;
    var axisJoint = new Map<String, Int>();
    for (index in 0...job.axes.length) axisJoint.set(job.axes[index], planning.indices[index]);
    var localEncoders = new EncoderMonitor(robot.model, [for (_ in robot.model.joints) 0.0]);
    var localSlip = new StepperSlip(robot.robot.description().couplings,
      axisJoint,
      (joint, offset) -> simulation.setJointSlip(robotIndex, joint, offset));
    var readCellInput = cellInput;
    // A pulse counter can stop one emitted step short of the continuous plan endpoint.
    // Keep the machining completion band at least as wide as the drive's resolution.
    var completionTolerance = [for (index in planning.indices) {
      var load = robotkit.model.DriveLoads.basicForAxis(machineModel, machineModel.joints[index].id);
      load == null ? 1e-5 : Math.max(1e-5, load.stepResolution() * (1.0 + 1e-9));
    }];
    super(robot, session, job.source, job.loop, check, {solver: binding.solver,
      axisJoints: planning.indices,
      program: initialCompiled.program,
      sourceMap: initialCompiled.sourceMap,
      compileFrom: position -> {
        var compiled = compileProgram(position);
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
      var currentBinding = new ToolpathMotionBinding(machine,
        binding.blueprint,
        state.modelRevision,
        state.calibrationRevision);
      currentBinding.compiler.planCheck = binding.compiler.planCheck;
      var made = new ManipulatorMotion(robot.robot,
        currentBinding.compiler, channel -> {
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
            if (interfaceManaged) {
              pendingToolChange = true;
              return EventValue.Digital(false);
            }
            loadedTool = number;
            if (stock != null) stock.load(toolsByNumber.get(number));
          }
          return EventValue.Digital(true);
        }, () -> robot.runtime.pollEvents(),
          planning.indices, completionTolerance, null,
          new motionkit.robot.PublishedPathClockSettings(binding.blueprint.ownerPeriodSeconds(),
          60,
          0.001));
      made.slip = localSlip;
      return made;
    },
      slip: localSlip,
      encoders: localEncoders});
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

  /**
	 * Geometry of a tool in the spindle for part `toolPart`'s scene object: the tool's profile hung its
	 * length below the gauge line, in the part's frame shifted to its preview centre, in metres.
	 */
  static function toolShapeIn(toolPart:String,
      spindle:String,
      placement:SessionAssemblyPlacement,
      project:SessionBuildContext,
      metresPerUnit:Float):Tool->GeometryData {
        var definition = project.assemblyDefinition();
        var occurrence = definition == null ? [] : [for (item in definition.occurrences) if (item.id == toolPart) item];
        var center = occurrence.length == 1 ? project.assemblyPreviewCenter(occurrence[0].definition) : null;
        if (center == null) throw 'CNC tool part "$toolPart" is not a part of the machine';
        var fromSpindle = AssemblyFrames.compose(AssemblyFrames.inverse(placement.worldPose(toolPart)),
          placement.worldPose(spindle));
        return tool -> CutterGeometry.revolved(tool.profile(), (x, y, z) -> {
          var local = AssemblyFrames.transformPoint(fromSpindle,
            x / metresPerUnit,
            y / metresPerUnit,
            (z - tool.length) / metresPerUnit);
          return [
            (local.x - center[0]) * metresPerUnit,
            (local.y - center[1]) * metresPerUnit,
            (local.z - center[2]) * metresPerUnit
          ];
        }, (x, y, z) -> {
          var turned = AssemblyFrames.transformVector(fromSpindle, x, y, z);
          return [turned.x, turned.y, turned.z];
        });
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
    if (interfaceManaged) updateRobotInterface(passFinished);
  }

  /** A tended machine starts a pass when the cell asks for one; a looping one waits for an operator's restart to take. */
  override function startsPass():Bool {
    if (interfaceManaged) return startRequested && (!started || (motion.completed && !motion.running && passCounted));
    return super.startsPass() && (!started || pendingContinuation == null);
  }

  override function beginPass():Void {
    if (job.stocks.length > 0) {
      if (interfaceManaged) activateStock(stockAtPresenceInput());
      else if (activeStock == null) activateStock(job.stocks[0]);
    }
    continuation = null;
    startRequested = false;
    pendingToolChange = false;
  }

  /** A restart aborts the program on purpose; that is not a failure. */
  override function stoppedOnPurpose():Bool return pendingContinuation != null || restartRequest != null;

  override function originalAt(op:Int, distance:Float):{op:Int, distance:Float} return continuation == null ? {
    op: op, distance: distance
  }
    : continuation.originalAt(op, distance);

  override function afterStep(at:{op:Int, distance:Float}, provenance:Null<Provenance>, passFinished:Bool):Void {
    if (encoders.readings.length > 0) {
      var spindleWindow = if (interfaceManaged) lastInterfaceOutputs != null
        && lastInterfaceOutputs.inCycle else started && motion.running;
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
    var cutting = activeStock;
    if (cutting == null) return;
    var clock = std.time.Clock.unixTime();
    // Restart approaches are authored MoveL feeds, with no original G-code
    // provenance. Preserve that cutting mode while feeding back into the cut.
    var kind = continuation != null
      && at.op < 0 ? MoveKind.Cut : provenance == null ? null : kindBySource.get(provenance);
    var now = kind == null ? MoveKind.Rapid : kind;
    var nowProvenance = provenance == null ? new Provenance(0, 0, 0) : provenance;
    // The tool moved on the last tick under the move commanded before it, so the segment it
    // just cut belongs to that move; the move under way now labels the next segment. A tick
    // that runs from a rapid into a cutting move cut under the cutting move: the rapid's part
    // of it is at most one tick, and a rapid that does enter the stock cuts on the ticks after.
    if ((commandedKind == MoveKind.Rapid || commandedKind == MoveKind.Link || commandedKind == MoveKind.Retract)
      && now != MoveKind.Rapid && now != MoveKind.Link && now != MoveKind.Retract) cutting.follow(now,
      at.op,
      nowProvenance);
    else cutting.follow(commandedKind, commandedOp, commandedProvenance);
    commandedKind = now;
    commandedOp = at.op;
    commandedProvenance = nowProvenance;
    cuttingSeconds += std.time.Clock.unixTime() - clock;
    if (interfaceManaged && passFinished) finishActiveStock();
  }

  function updateRobotInterface(passFinished:Bool):Void {
    var logic = robotInterface;
    var ids = interfaceSensorIds;
    var door = doorValve;
    var vise = viseValve;
    if (logic == null || ids == null || door == null || vise == null) return;
    var state = robot.robot.snapshot();
    // A safety stop clears native outputs independently of this cabinet's
    // cached logic image. Republish the current image once reset is ready.
    if (state.safety == RobotKitRuntimeConstants.RK_SAFETY_READY
      && lastInterfaceSafety != state.safety) lastInterfaceOutputs = null;
    lastInterfaceSafety = state.safety;
    var sensors = state.sensors;
    function readSensor(id:String):Bool {
      for (index in 0...sensors.length) {
        var frame = sensors.get(index);
        if (frame.sensorId == id) return frame.values.length > 0 && frame.values.get(0) >= 0.5;
      }
      return false;
    }
    robotInZone = readSensor(ids.robotZone);
    var input = new RobotInterfaceInput(
      cellDigital(RobotInterfaceChannels.REQUEST_DOOR_OPEN),
      cellDigital(RobotInterfaceChannels.REQUEST_DOOR_CLOSE),
      cellDigital(RobotInterfaceChannels.REQUEST_CLAMP),
      cellDigital(RobotInterfaceChannels.REQUEST_UNCLAMP),
      cellDigital(RobotInterfaceChannels.CYCLE_START),
      // The robot is clear when the machine's own zone scanner sees no robot body in its zone.
      !robotInZone,
      cellDigital(RobotInterfaceChannels.FAULT_RESET),
      readSensor(ids.doorOpen),
      readSensor(ids.doorClosed),
      readSensor(ids.viseClamped),
      readSensor(ids.viseOpen),
      readSensor(ids.presence),
      spindleStopped(),
      axesAtLoad(),
      passFinished,
      pendingToolChange,
      readSensor(ids.airPressure)
    );
    var outputs = logic.update(input, session.fixedTimestep());
    interfaceAlarm = outputs.alarm;
    if (outputs.startCycle) startRequested = true;
    if (outputs.holdCycle && motion.running) motion.hold();
    // Native safety owns the safe output image until it is ready again.
    if (state.safety == RobotKitRuntimeConstants.RK_SAFETY_READY) {
      writeDigital(RobotInterfaceChannels.CNC_READY, outputs.ready);
      writeDigital(RobotInterfaceChannels.DOOR_OPEN, outputs.doorOpen);
      writeDigital(RobotInterfaceChannels.DOOR_CLOSED, outputs.doorClosed);
      writeDigital(RobotInterfaceChannels.CLAMPED, outputs.clamped);
      writeDigital(RobotInterfaceChannels.UNCLAMPED, outputs.unclamped);
      writeDigital(RobotInterfaceChannels.PART_PRESENT, outputs.partPresent);
      writeDigital(RobotInterfaceChannels.IN_CYCLE, outputs.inCycle);
      writeDigital(RobotInterfaceChannels.CYCLE_COMPLETE, outputs.cycleComplete);
      writeDigital(RobotInterfaceChannels.ALARM, outputs.alarm != RobotInterfaceAlarm.None);
      var alarmCode:Int = outputs.alarm;
      var previousAlarmCode:Int = lastInterfaceOutputs == null ? -1 : lastInterfaceOutputs.alarm;
      for (index in 0...INTERFACE_ALARM_CODE_BITS.length) {
        var mask = 1 << index;
        if (previousAlarmCode < 0 || (previousAlarmCode & mask) != (alarmCode & mask))
          robot.runtime.writeDigitalOutput(INTERFACE_ALARM_CODE_BITS[index],
            (alarmCode & mask) != 0);
      }
      var alarmChannel = interfaceAlarmCodeChannel;
      if (alarmChannel != null) robot.runtime.writeOutput(alarmChannel, ProcessEventValue.Analog(outputs.alarm));
    }
    var now = Int64.fromFloat(session.simulationTime() * 1e9);
    door.update(robot.runtime, outputs.doorCoilA ? true : outputs.doorCoilB ? false : null, now);
    vise.update(robot.runtime, outputs.viseCoilA ? true : outputs.viseCoilB ? false : null, now);
    lastInterfaceOutputs = outputs;
  }

  function writeDigital(channel:String, value:Bool):Void {
    var prior = lastInterfaceOutputs;
    var unchanged = if (prior == null) false else switch channel {
      case RobotInterfaceChannels.CNC_READY:
        prior.ready == value;
      case RobotInterfaceChannels.DOOR_OPEN:
        prior.doorOpen == value;
      case RobotInterfaceChannels.DOOR_CLOSED:
        prior.doorClosed == value;
      case RobotInterfaceChannels.CLAMPED:
        prior.clamped == value;
      case RobotInterfaceChannels.UNCLAMPED:
        prior.unclamped == value;
      case RobotInterfaceChannels.PART_PRESENT:
        prior.partPresent == value;
      case RobotInterfaceChannels.IN_CYCLE:
        prior.inCycle == value;
      case RobotInterfaceChannels.CYCLE_COMPLETE:
        prior.cycleComplete == value;
      case RobotInterfaceChannels.ALARM:
        (prior.alarm != RobotInterfaceAlarm.None) == value;
      default:
        false;
    };
    if (!unchanged) robot.runtime.writeDigitalOutput(channel, value);
  }

  function cellDigital(channel:String):Bool {
    var source = cellInput;
    if (source == null) return false;
    return switch source(channel) {
      case Digital(value):
        value;
      case _:
        false;
    };
  }

  /** Selects the unique free blank inside the same oriented volume sampled by the vise sensor. */
  function stockAtPresenceInput():String {
    var ids = interfaceSensorIds;
    if (ids == null) throw "Stock selection needs the machine's part-presence sensor";
    var sensor:Null<robotkit.runtime.RobotRuntimeSensorBlueprint> = null;
    for (candidate in robot.blueprint.sensors) if (candidate.id == ids.presence) sensor = candidate;
    if (sensor == null || sensor.kind != "presence_input"
      || sensor.link < 0) throw 'CNC part-presence input "${ids.presence}" has no live sensor mount';
    var range = sensor.maxRange;
    if (!Math.isFinite(range)
      || range <= 0.0) throw 'CNC part-presence input "${ids.presence}" has no positive sensing range';
    var mount = AssemblyRobot.compose(simulation.linkPose(machineRobotIndex, sensor.link),
      {
        x: sensor.position.get(0),
        y: sensor.position.get(1),
        z: sensor.position.get(2),
        qx: sensor.rotation.get(0),
        qy: sensor.rotation.get(1),
        qz: sensor.rotation.get(2),
        qw: sensor.rotation.get(3)
      });
    var direction = AssemblyRobot.rotate(mount.rotation, [0.0, 0.0, 1.0]);
    var center = [for (axis in 0...3) mount.position[axis] + direction[axis] * range * 0.5];
    var volume = new Transform3(center[0],
      center[1],
      center[2],
      mount.rotation[0],
      mount.rotation[1],
      mount.rotation[2],
      mount.rotation[3]);
    var halfExtents = [range, range, range * 0.5];
    var selected:Null<String> = null;
    for (occurrence in job.stocks) {
      var candidate = stockSources.get(occurrence);
      if (candidate == null) throw 'CNC stock "$occurrence" has no simulated body';
      if (candidate.part.overlapsVolume(volume, halfExtents)) {
        if (selected
          != null)
          throw 'More than one CNC blank overlaps the vise part-presence volume: "$selected" and "$occurrence"';
        selected = occurrence;
      }
    }
    if (selected == null) throw 'No CNC blank overlaps the vise part-presence volume "${ids.presence}"';
    return selected;
  }

  /** Keep target identities in the job; compare the union for this blank without extra full-sheet grids. */
  function targetForStock(occurrence:String):Null<{positions:Array<Float>, indices:Array<Int>}> {
    if (job.targets == null) return job.target;
    var positions:Array<Float> = [], indices:Array<Int> = [];
    for (target in job.targets) if (target.stock == occurrence) {
      var base = (positions.length / 3).toInt();
      for (value in target.positions) positions.push(value);
      for (index in target.indices) indices.push(base + index);
    }
    return indices.length == 0 ? null : {positions: positions, indices: indices};
  }

  function activateStock(occurrence:String):Void {
    if (activeStock != null) throw 'CNC stock "${activeStockOccurrence}" is still active at the next cycle start';
    var selected = stockSources.get(occurrence);
    if (selected == null) throw 'CNC job selected undeclared stock "$occurrence"';
    var source = selected.source;
    var cut = new MachiningStock(source.minimum,
      source.maximum,
      source.center,
      job.stockSpacing == null ? STOCK_SPACING : job.stockSpacing,
      selected.part,
      spindlePart,
      targetForStock(occurrence),
      source.mesh);
    if (loadedTool >= 0) cut.load(toolsByNumber.get(loadedTool));
    stock = cut;
    activeStock = cut;
    activeStockOccurrence = occurrence;
    stockObject = "project:" + occurrence;
    stockShownAt = Math.NEGATIVE_INFINITY;
    activeRawVolume = cut.stock.volume();
    allStocks.push(cut);
    commandedKind = MoveKind.Rapid;
    commandedOp = -1;
    commandedProvenance = new Provenance(0, 0, 0);
  }

  /** Persists the finished contour and the matching inertial mass on the blank occurrence. */
  function finishActiveStock():Void {
    var cut = activeStock, occurrence = activeStockOccurrence;
    if (cut == null || occurrence == null) return;
    var selected = stockSources.get(occurrence);
    if (selected == null) throw 'Finished CNC stock "$occurrence" lost its physical definition';
    var geometry = cut.geometry();
    project.runtimeGeometry().setRuntimeGeometry("project:" + occurrence, geometry);
    var finishedMass = cut.stock.volume() * selected.source.density;
    selected.part.setMass(finishedMass);
    var targetMass = cut.target == null ? 0.0 : cut.target.volume() * selected.source.density;
    var massError = targetMass <= 0.0 ? 0.0 : Math.abs(finishedMass - targetMass) / targetMass;
    var deviation = cut.target == null ? {
      leftover: 0.0, gouge: 0.0
    }
      : cut.deviation();
    completedStocks.push({
      occurrence: occurrence,
      removedVolume: cut.removed,
      rawVolume: activeRawVolume,
      finishedMass: finishedMass,
      targetMass: targetMass,
      massError: massError,
      leftover: deviation.leftover,
      gouge: deviation.gouge,
      rapidContacts: cut.rapidContacts,
      collisions: cut.collisions
    });
    activeStock = null;
    activeStockOccurrence = null;
    activeRawVolume = 0.0;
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

  function hasSensor(id:String):Bool {
    for (candidate in robot.blueprint.sensors) if (candidate.id == id) return true;
    return false;
  }

  static function pneumaticDriveFor(robot:AssemblyRobot,
      jointId:String):robotkit.runtime.RobotRuntimeCylinderDriveBlueprint {
    for (drive in robot.blueprint.cylinderDrives) if (drive.isPneumatic()
      && drive.joint >= 0
      && drive.joint < robot.model.joints.length && robot.model.joints[drive.joint].id == jointId) return drive;
    throw 'Robot-tended CNC machine is missing its pneumatic actuator on joint "$jointId"';
  }

  /** A robot-tended program must end with a G53 move to the job's declared load position. */
  static function checkProgramEndFor(program:ToolpathProgram,
      interfaceManaged:Bool,
      loadPosition:Array<Float>):Void {
    if (!interfaceManaged) return;
    var end = finalMachinePositionFor(program, interfaceManaged);
    for (axis in 0...3) if (Math.abs(end[axis] - loadPosition[axis]) > 1e-9)
      throw 'Robot-tended CNC program ends at $end, not at its load position $loadPosition';
  }

  static function finalMachinePositionFor(program:ToolpathProgram, interfaceManaged:Bool):Array<Float> {
    var frame = ToolpathFrame.of(program), result:Null<Array<Float>> = null;
    var lastWasMachineMove = false;
    for (op in program.ops) {
      frame.advance(op);
      switch op {
        case Move(_, geometry, _, _, _):
          var point = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
          var offset = frame.toMachine();
          result = [point.x + offset[0], point.y + offset[1], point.z + offset[2]];
          lastWasMachineMove = false;
        case MachineMove(_, geometry, _, _, _):
          var point = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
          result = [point.x, point.y, point.z];
          lastWasMachineMove = true;
        case _:
      }
    }
    if (result == null) throw "CNC program has no final machine position";
    if (interfaceManaged
      && !lastWasMachineMove) throw "Robot-tended CNC program must end with a G53 move to its load position";
    return result;
  }

  static function machineMillimetres(metres:Float):String return '${Math.round(metres * 1000.0 * 1e6) / 1e6}';

  /** A held cut may restart inside the enclosure, with the work still clamped. */
  function restartInterlocksReady():Bool {
    if (!interfaceManaged) return true;
    var ids = interfaceSensorIds;
    if (ids == null) return false;
    var sensors = robot.robot.snapshot().sensors;
    function matches(id:String, expected:Bool):Bool {
      for (index in 0...sensors.length) {
        var frame = sensors.get(index);
        if (frame.sensorId == id && frame.values.length > 0
          && Int64.compare(frame.sequence, Int64.ofInt(0)) > 0) return frame.values.get(0) == (expected ? 1.0 : 0.0);
      }
      return false;
    }
    return matches(ids.doorClosed, true) && matches(ids.viseClamped, true) && matches(ids.presence, true)
      && matches(ids.airPressure, true) && matches(ids.robotZone, false);
  }

  override public function canRestart():Bool return restartInterlocksReady();

  override public function title():String return "CNC PROGRAM";

  var shownToolNumber = -2147483648;
  var shownSpindlePercent = -1;
  var shownSpindleActive = false;
  var shownStatusDetail = "";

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
	 * Restarts the program at G-code line `line`, or the first line after it that moves: the machine
	 * stops, climbs clear of the work, loads that line's tool, starts the spindle as the program had it
	 * and carries on from there. Returns false when no later line moves.
	 */
  override public function restartFromLine(line:Int):Bool {
    if (!restartInterlocksReady()) return false;
    var best:Null<toolpathkit.motion.ToolpathSourceMapEntry> = null;
    for (entry in sourceMap.entries) {
      var at = entry.provenance.line;
      if (at < line || entry.endDistance <= entry.startDistance) continue;
      if (best == null
        || at < best.provenance.line || (at == best.provenance.line && entry.opIndex < best.opIndex)) best = entry;
    }
    if (best == null) return false;
    // An emergency stop discarded the runtime's path. Retire its host program
    // before takeRestart can request a feed hold against that missing path.
    var safety = robot.robot.snapshot().safety;
    if ((safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT) && motion.running) motion.abort();
    restartRequest = {op: best.opIndex, distance: best.startDistance};
    clearFailure();
    return true;
  }

  /** Moves an operator's restart along: hold, then plan from where the machine stopped, then run once it has. */
  function takeRestart():Void {
    if ((restartRequest != null || pendingContinuation != null) && !restartInterlocksReady()) {
      // A new operator request is needed after the machine becomes safe;
      // restoring an interlock must not revive an earlier restart intent.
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

  /** The session is back at its start, and the robot with it: run the program again on fresh stock. */
  override function resetJob():Void {
    restartRequest = null;
    pendingContinuation = null;
    continuation = null;
    loadedTool = initialTool;
    startRequested = false;
    pendingToolChange = false;
    lastInterfaceOutputs = null;
    var door = doorValve, vise = viseValve;
    if (door != null) door.reset(robot.runtime);
    if (vise != null) vise.reset(robot.runtime);
    parkingStarted = false;
    parkingComplete = !interfaceManaged;
    if (interfaceManaged) {
      robotInterface = new RobotInterface();
      interfaceAlarm = RobotInterfaceAlarm.None;
    }
    spindleUtilization = 0.0;
    spindleIntervalSeconds = 0.0;
    spindleTurningSeconds = 0.0;
    for (cut in allStocks) cut.dispose();
    allStocks.splice(0, allStocks.length);
    for (occurrence in job.stocks) project.runtimeGeometry().clearRuntimeGeometry("project:" + occurrence);
    stock = null;
    activeStock = null;
    activeStockOccurrence = null;
    activeRawVolume = 0.0;
    stockObject = null;
    stockShownAt = Math.NEGATIVE_INFINITY;
    completedStocks.splice(0, completedStocks.length);
  }

  /**
	 * Shows the tool in the spindle, and the stock as cut so far: a few times a second the stock is
	 * re-contoured on its own thread, where it changed, and the chunks it rebuilt are shown when ready.
	 */
  override public function present():Void {
    var shape = toolShape, toolId = toolObject;
    if (shape != null && toolId != null && shownTool != loadedTool) {
      var tool = toolsByNumber.get(loadedTool);
      if (tool != null) project.runtimeGeometry().setRuntimeGeometry(toolId, shape(tool));
      shownTool = loadedTool;
    }
    var cut = stock, id = stockObject;
    if (cut == null || id == null) return;
    var clock = std.time.Clock.unixTime();
    var chunks = cut.takePreview();
    if (chunks != null) project.runtimeGeometry().setRuntimeGeometryParts(id, cut.previewChunks(), chunks);
    var now = session.simulationTime();
    if (cut.hasChanged()
      && (now - stockShownAt >= STOCK_REFRESH || now < stockShownAt) && cut.refreshPreview()) stockShownAt = now;
    meshingSeconds += std.time.Clock.unixTime() - clock;
  }

  /** Stops cutting and gives the stock and tool parts their own geometry back. */
  override public function dispose(?releases:Array<Void->Void>):Void {
    for (cut in allStocks) {
      if (releases == null) cut.dispose();
      else releases.push(() -> cut.dispose());
    }
    allStocks.splice(0, allStocks.length);
    stock = null;
    activeStock = null;
    activeStockOccurrence = null;
    for (occurrence in job.stocks) project.runtimeGeometry().clearRuntimeGeometry("project:" + occurrence);
    if (toolObject != null) project.runtimeGeometry().clearRuntimeGeometry(toolObject);
    shownTool = -1;
  }

  /**
   * Every joint the program moves must have something to move it in the simulation: an actuator on it, or one coupled to
   * it (an axis through its screw). A joint with neither would never reach its target, and the program would wait at
   * that line for ever; a kinematic preview drives its axes itself and is exempt.
   */
  static function requireDriven(model:robotkit.model.RobotModel, joints:Array<String>):Void {
    var driven = new Map<String, Bool>();
    for (actuator in model.actuators) switch actuator.transmission {
      case SimpleTransmission(id, _, _):
        driven.set(id, true);
    }
    var changed = true;
    while (changed) {
      changed = false;
      for (coupling in model.couplings) {
        var leader:String = coupling.leader, follower:String = coupling.follower;
        if (driven.exists(leader) != driven.exists(follower)) {
          driven.set(leader, true);
          driven.set(follower, true);
          changed = true;
        }
      }
    }
    for (joint in joints) if (!driven.exists(joint))
      throw 'The program moves "$joint", which nothing drives in the simulation: give it a motor or cylinder, '
      + 'or run the job as a kinematic preview';
  }

  /**
	 * A serial chain of just the machine's axis joints, with their types, axes and limits, for the
	 * planner, and each joint's index in the full model, where plans are executed. Joints coupled
	 * to an axis, such as its lead screws, are left out: the runtime turns them with their axis,
	 * and their limits are folded into the axis's.
	 */
  static function planningModel(model:RobotModel, axes:Array<String>, steady:SteadyLoads):{
    model:RobotModel,
    indices:Array<Int>
  } {
    var planning = new RobotModel(model.name + ".axes");
    var parent = planning.addLink(new Link("machine.base"));
    var indices:Array<Int> = [];
    var limits = PlanningLimits.of(model, axes, steady);
    for (slot in 0...axes.length) {
      var id = axes[slot];
      var index = -1;
      for (candidate in 0...model.joints.length) if ('${model.joints[candidate].id}' == id) index = candidate;
      if (index < 0) throw 'CNC axis "$id" is not a joint of the machine';
      var source = model.joints[index];
      var child = planning.addLink(new Link(id + ".carriage"));
      var joint = planning.addJoint(new Joint(id, source.type, parent, child, source.id));
      joint.axis = source.axis.copy();
      joint.limits = model.coupledLimits(id, steady, false, limits.velocity[slot]);
      indices.push(index);
      parent = child;
    }
    return {model: planning, indices: indices};
  }
}
