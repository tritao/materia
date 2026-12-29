package materia.toolpath.motion;

import materia.motion.event.EventValue;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.PlanCheck;
import materia.motion.robot.PlanCheck.PlanCheckOptions;
import materia.motion.robot.StepperSlip;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuildContext;
import materia.robot.device.DeviceBinding;
import materia.robot.runtime.EncoderMonitor;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.VirtualHeaters;
import materia.robot.simulation.VirtualHeaters.HeaterSetup;
import materia.robot.tool.HeaterSensor;
import materia.robot.tool.HeaterSensor.HeaterReading;
import materia.sim.SimSession;
import materia.spatial.Vec3;
import materia.toolpath.path.Provenance;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/**
 * Prints a project's job on its simulated printer (see SceneArtifactPrinting): the G-code is compiled against the
 * machine's axes, the extruder is a joint planned with them, and the printer's heaters run on its virtual device, whose
 * reports the program's waits read. A heater that faults stops the print. The machine starts where its initial pose has
 * it, referenced.
 */
class PrintProgramPlayer extends ToolpathPlayer {
  override public function speedOverrideUnavailableReason():Null<String> return "Printer feed override needs J7 timing";

  /** TOPP-RA prints retain ordinary hold/resume; certified feed changes require jerk-limited path timing. */
  override public function setSpeedOverride(scale:Float):Void {
    if (scale != 1.0) throw "Printer feed override needs J7 timing";
    super.setSpeedOverride(scale);
  }

  /** Two time-sync replies establish the board's host clock before the device is used, simulated seconds. */
  static inline final SYNC_DELAY = 0.15;
  /** The printed material goes to the scene at most this often, in simulated seconds. */
  static inline final STOCK_REFRESH = 0.1;
  /**
   * The printer's link to its controller: the board's native USB (full speed, 12 Mbit/s), not a plain UART. A sliced
   * curve plans to thousands of segments a second (see AM5b) and each carries a polynomial per motor, which the
   * endpoint's link qualification refuses to refill in time at the welding device's 3 Mbaud or a UART's 921600.
   */
  public static inline final LINK_BAUD = 12000000;
  /** Ray spacing of the printed material, in metres: a fifth of a bead's height; coarser only for a bed full of it. */
  static inline final STOCK_SPACING = PrintProgramGeometry.STOCK_SPACING;
  /** How far an axis may stand from where a plan ends, metres, before the plan is not complete: about four microsteps. */
  static inline final POSITION_TOLERANCE = 5e-5;

  /**
    The device actuator that drives the extruder joint `joint`, and which way its steps count as it pushes filament: the
    motor may turn either way (the printer's turns backwards, through one gear mesh).
   **/
  public static function extruderOnDevice(binding:DeviceBinding,
      joint:String):materia.robot.simulation.VirtualHeaters.HeaterExtruder {
    for (channel in binding.channels) {
      if (binding.model.joints[channel.jointIndex].id
        == joint) {
        return materia.robot.simulation.VirtualHeaters.HeaterExtruder.onChannel(channel.channel,
          channel.ratio);
      }
    }
    throw 'The printer\'s extruder joint "$joint" has no motor on the device';
  }

  /** The virtual heaters a job asks for, with the extruder's motor on the device as `extruder` says. */
  public static function heaterSetups(job:SceneArtifactPrinting,
      extruder:materia.robot.simulation.VirtualHeaters.HeaterExtruder):Array<HeaterSetup> {
    final result:Array<HeaterSetup> = [];
    for (heater in job.heaters) {
      final setup = HeaterSetup(heater.name,
        heater.sensor,
        heater.slot,
        heater.target,
        {
          r0Ohm: heater.r0Ohm,
          t0Celsius: heater.t0Celsius,
          beta: heater.beta,
          pullupOhm: heater.pullupOhm,
          vRef: heater.vRef,
          kp: heater.kp,
          ki: heater.ki,
          kd: heater.kd,
          maxDuty: heater.maxDuty,
          maxTemperature: heater.maxTemperature,
          bandCelsius: heater.bandCelsius,
          pidRangeCelsius: heater.pidRangeCelsius,
          gainWindowSeconds: heater.gainWindowSeconds,
          gainMinCelsius: heater.gainMinCelsius,
          hysteresisCelsius: heater.hysteresisCelsius,
          hysteresisWindowSeconds: heater.hysteresisWindowSeconds,
          heatCapacity: heater.heatCapacity,
          power: heater.power,
          loss: heater.loss,
          fanLoss: heater.fanLoss,
          ambient: heater.ambient
        });
      setup.fanChannel = heater.fan;
      if (heater.feedsExtruder) {
        setup.extruder = extruder;
        setup.minExtrusionTemperature = job.minExtrusionTemperature;
      }
      result.push(setup);
    }
    return result;
  }

  final heaters:VirtualHeaters;
  /** The printer's controller channels: a printer is a machine of its own, in the scene's unscoped namespace. */
  final channels:ToolpathChannels;
  final readings = Map<String, HeaterReading>();
  /** Each layer's first G-code line, in order, and the layer count. */
  var layerLines:Array<Int> = [];
  var readyAt:Float;
  /** Whether the virtual device has reported its state (where its motors stand) and its clock is established. */
  final deviceReady:() -> Bool;
  var synchronised = false;
  /** Whether the printed material is contoured for the scene as it grows; a measurement that only reads the stock turns it off. */
  public var showPrint:Bool = true;
  /** The ray spacing of the printed material, in metres; read when the print lays its first bead. */
  public var stockSpacing:Float = STOCK_SPACING;
  /** The printed material, once the print has laid some, and the object that shows it. */
  public private(set) var stock:Null<PrintingStock> = null;
  final newStock:Null<() -> PrintingStock>;
  final stockObject:Null<String>;
  var stockShownAt = Math.NEGATIVE_INFINITY;
  final extruderIndex:Int;
  final gearRadius:Float;
  /** The machine's axes and the extruder where physics has them (the links), not where the device reconstructs them. */
  final physicalJoints:PhysicalJoints;
  /** The joints (indices into the robot's) `physicalJoints` reads, in its order. */
  final physicalSlots:Array<Int>;
  /** Each spring coupling (a stiffness): its follower's and leaders' indices among the joints, with the leaders' ratios and the offset. */
  final springFollowers:Array<Int> = [];
  final springLeaders:Array<Array<Int>> = [];
  final springRatios:Array<Array<Float>> = [];
  final springOffsets:Array<Float> = [];
  /**
   * The most any drive spring was ever stretched, as the distance the nozzle's axis is from where the spring's own pulley
   * puts it (the follower's physical value against its leaders' through the coupling, over the leaders' largest ratio), in
   * metres, and the time of it. Where the controller's view of the nozzle lags the physical one by the device's reporting
   * latency (a speed times the interval), the stretch is time-aligned: all of it is physics.
   */
  public private(set) var nozzleDeviation:Float = 0.0;
  public private(set) var nozzleDeviationAt:Float = 0.0;
  /** The G-code line under way when the largest stretch happened, and the stretch of each spring coupling then (metres). */
  public private(set) var nozzleDeviationLine:Int = 0;
  public private(set) var nozzleDeviationDetail:String = "";
  /** What the program says of each G-code line: the layer height in force and the feature printed. */
  final printGeometry:PrintProgramGeometry;
  var lastHeight = 0.0;
  /** Wall-clock seconds spent laying and meshing the printed material, for profiling. */
  public private(set) var depositSeconds:Float = 0.0;
  public private(set) var meshingSeconds:Float = 0.0;
  /** The layer the machine is printing (1 for the first, 0 before it), and the layers in the job. */
  public private(set) var layer:Int = 0;
  public private(set) var layerCount:Int = 0;

  public function new(final job:SceneArtifactPrinting,
      robot:AssemblyRobot,
      simulation:Simulation,
      final project:SessionBuildContext,
      session:SimSession,
      ?check:PlanCheckOptions) {
    final definition = project.assemblyDefinition();
    final physical = project.physical();
    final heaters = robot.heaters;
    if (definition == null || physical == null) throw "A print job needs the project's printer";
    if (heaters == null) throw "A print job needs the heaters of the printer's virtual device";
    final resolvedCheck = check?.copy() ?? PlanCheckOptions();
    this.heaters = heaters;
    channels = ToolpathChannels("");
    readyAt = session.simulationTime() + SYNC_DELAY;
    final metresPerUnit = physical.metresPerUnit;
    final placement = project.placement();
    if (placement == null) throw "A print job needs the printer's saved placement";
    final steady = resolvedCheck.steady;
    // The controller's step tick caps the stepper axes; the planner holds each joint to its own limits.
    final machineModel = DeviceBinding.planningModel(robot.model, job.controller.stepTickHz);
    final configured = materia.toolpath.motion.PrintingMotionBinding(job,
      {
        definition: definition,
        initialPositions: [for (id in job.axes) placement.joint(id)],
        metresPerUnit: metresPerUnit,
        model: machineModel,
        runtime: robot.blueprint,
        fixedTimestepSeconds: session.fixedTimestep(),
        channels: channels,
        steady: steady
      },
      null,
      true,
      materia.motion.planner.ToppraPathTiming());
    final machine = configured.machine;
    final printer = configured.printer;
    final binding = configured.binding;
    final start = configured.initialPositions;
    // Every plan is checked against the drives: the plan's joints are all of the machine's, the axes' and the extruder's motors are loaded.
    binding.compiler.planCheck = PlanCheck(machineModel,
      [for (joint in machineModel.joints) joint.id],
      resolvedCheck);
    final definitionMotion = PrintMotionDefinition(job, configured);
    final joints = machineModel.joints.length;
    final localAxisJoints = [for (index in 0...joints) index];
    // Compiling from the starting pose now reports a bad program before the simulation starts.
    final initialCompiled = definitionMotion.compile(Vec3(start[0], start[1], start[2]));
    final compiled = initialCompiled.toolpath;
    final lines:Array<Int> = [];
    for (op in compiled.ops) {
      if (op is Layer(_, _, provenance)) {
        lines.push(provenance.line);
      }
    }
    layerLines = lines;
    layerCount = lines.length;
    final extent = PrintProgramGeometry(compiled);
    printGeometry = extent;
    extruderIndex = printer.extruderIndex;
    gearRadius = job.gearRadius;
    final shown = job.deposit;
    if (shown == null) {
      newStock = null;
      stockObject = null;
    } else {
      final occurrence = [for (item in definition.occurrences) if (item.id == shown) item];
      final center = occurrence.length == 1 ? project.assemblyPreviewCenter(occurrence[0].definition) : null;
      if (center == null) throw 'The print is shown on "$shown", which is not a part of the printer';
      final centerMetres = [for (coordinate in center) coordinate * metresPerUnit];
      final filament = job.filamentDiameter;
      final lag = job.meltLag;
      newStock = () -> extent.createStock(centerMetres, filament, lag, stockSpacing);
      stockObject = "project:" + shown;
    }
    final robotIndex = robot.parts[0].robotIndex;
    final wanted = job.axes.concat([job.extruder]);
    function indexOf(id:String):Int return [for (index in 0
      ...robot.model.joints.length) if (robot.model.joints[index].id == id) index][0];
    final springs = Map<String, Int>();
    for (coupling in robot.model.couplings) {
      if (coupling.stiffness > 0.0) {
        var at = springs.get(coupling.follower);
        if (at == null) {
          at = springFollowers.length;
          springs.set(coupling.follower, at);
          springFollowers.push(indexOf(coupling.follower));
          springLeaders.push([]);
          springRatios.push([]);
          springOffsets.push(0.0);
          if (!wanted.contains(coupling.follower)) wanted.push(coupling.follower);
        }
        springLeaders[at].push(indexOf(coupling.leader));
        springRatios[at].push(coupling.ratio);
        springOffsets[at] += coupling.offset;
        if (!wanted.contains(coupling.leader)) wanted.push(coupling.leader);
      }
    }
    physicalSlots = [for (id in wanted) indexOf(id)];
    physicalJoints = PhysicalJoints(simulation, robotIndex, robot.model, physicalSlots);
    deviceReady = () -> simulation.virtualDeviceReady(robotIndex);
    final axisJoint = Map<String, Int>();
    for (index in 0...job.axes.length) {
      for (joint in 0...joints) {
        if (machineModel.joints[joint].id
          == job.axes[index]) {
          axisJoint.set(job.axes[index],
            joint);
        }
      }
    }
    final localEncoders = EncoderMonitor(robot.model, [for (_ in robot.model.joints) 0.0]);
    final localSlip = StepperSlip(robot.robot.description().couplings,
      axisJoint,
      (joint, offset) -> simulation.setJointSlip(robotIndex, joint, offset));
    final tolerances = completionTolerances(machineModel, job);
    final frequencies = springFrequencies(machineModel);
    // The printer starts referenced: there is no homing to run.
    super(robot, session, job.source, false, check, {solver: binding.solver,
      axisJoints: localAxisJoints,
      program: initialCompiled.program,
      sourceMap: initialCompiled.sourceMap,
      compileFrom: position -> {
        final next = definitionMotion.compile(position);
        program = next.program;
        sourceMap = next.sourceMap;
        return next.toolpath;
      },
        newHoming: () -> null,
        newMotion: () -> {
      final state = robot.runtime.snapshot();
      final currentBinding = ToolpathMotionBinding(machine,
        binding.blueprint,
        state.modelRevision,
        state.calibrationRevision,
        null,
        binding.compiler.timing);
      currentBinding.compiler.planCheck = binding.compiler.planCheck;
      final made = ManipulatorMotion(robot.robot,
        currentBinding.compiler,
        channel -> input(channel),
        () -> robot.runtime.pollEvents(),
        localAxisJoints,
        {completionPositionTolerance: tolerances, springFrequencies: frequencies});
      made.slip = localSlip;
      return made;
    },
      slip: localSlip,
      encoders: localEncoders});
  }

  /**
   * How far each joint may stand from where a plan ends before the plan is not done: a few microsteps of an axis,
   * and what that comes to on the joints that turn with the axes (a joint's tolerance is the sum over its
   * couplings of the coupling's ratio times its leader's) and on the extruder (the same length of filament).
   */
  static function completionTolerances(model:materia.robot.model.RobotModel, job:SceneArtifactPrinting):Array<Float> {
    final ids = [for (joint in model.joints) joint.id];
    final known = [for (_ in ids) -1.0];
    for (id in job.axes) known[ids.indexOf(id)] = POSITION_TOLERANCE;
    known[ids.indexOf(job.extruder)] = POSITION_TOLERANCE / job.gearRadius;
    for (_ in ids) {
      for (joint in 0...ids.length) {
        if (known[joint] < 0) {
          var sum = 0.0;
          var ready = true;
          var any = false;
          for (coupling in model.couplings) {
            if (coupling.follower == ids[joint]) {
              any = true;
              final leader = known[ids.indexOf(coupling.leader)];
              if (leader < 0) ready = false;
              else sum += Math.abs(coupling.ratio) * leader;
            }
          }
          if (any && ready) known[joint] = sum;
        }
      }
    }
    // A joint nothing moves holds where it is, and ends a plan where it began.
    return [for (value in known) value < 0 ? POSITION_TOLERANCE : value];
  }

  function indexOfJoint(id:String):Int {
    for (index in 0...robot.model.joints.length) {
      if (robot.model.joints[index].id == id) return index;
    }
    throw 'The printer has no joint "$id"';
  }

  /** The frequency (rad/s) each joint hangs on its drive's spring at, sqrt(K / m) of the axis it is, or 0 for a joint with none. */
  static function springFrequencies(model:materia.robot.model.RobotModel):Array<Float> {
    final frequencies = [for (_ in model.joints) 0.0];
    for (load in materia.robot.model.DriveLoads.of(model, materia.robot.model.SteadyLoads())) {
      if (load.stiffness > 0.0
        && load.mass > 0.0) {
        for (index in 0...model.joints.length) {
          if (model.joints[index].id
            == load.axis) {
            frequencies[index] = Math.sqrt(load.stiffness / load.mass);
          }
        }
      }
    }
    return frequencies;
  }

  /** A digital input of the program: whether a heater is at its target, from its sensor's last frame. */
  function input(channel:String):Null<EventValue> {
    for (heater in job.heaters) {
      if (channel == channels.heaterAtTemperature(heater.name)) {
        final frames = robot.robot.snapshot().sensors;
        for (index in 0...frames.length) {
          final frame = frames.get(index);
          if (frame.sensorId == heater.sensor) {
            return EventValue.Digital(frame.values.length > HeaterSensor.AT_TARGET
              && frame.values.get(HeaterSensor.AT_TARGET) >= 0.5);
          }
        }
        return EventValue.Digital(false);
      }
    }
    return null;
  }

  override function waiting():Bool {
    if (session.simulationTime() < readyAt || !deviceReady()) return true;
    if (!synchronised) {
      // The virtual device powers on where the machine stands (the assembly's initial pose, in its motors' steps; its
      // zero is the machine's origin), so it takes the joints over where they are and the program runs from there.
      synchronised = true;
      try compileFromRobot() catch (error:Exception) {
        fail('The print program: $error');
        return true;
      }
    }
    return false;
  }

  override function beforeStep():Void {
    // The device's reports reach the runtime's sensors before the program reads them.
    final seen = heaters.observe();
    for (index in 0...job.heaters.length) {
      readings.set(job.heaters[index].name, seen[index]);
      final message = HeaterSensor.faultMessage(seen[index].fault);
      if (message != null) fail('$message (${job.heaters[index].name})');
    }
  }

  override function afterStep(at:{op:Int, distance:Float}, provenance:Null<Provenance>, passFinished:Bool):Void {
    layer = PrintProgramGeometry.countThrough(layerLines, currentLine);
    final makeStock = newStock;
    if (makeStock == null || extruderIndex < 0) return;
    var activeStock = stock;
    if (activeStock == null) {
      activeStock = makeStock();
      stock = activeStock;
    }
    final clock = std.time.Clock.unixTime();
    // What the machine did, not what was asked, and not what the controller believes: the axes and the extruder where
    // physics has them (the links), so a belt's stretch or a carriage's swing reaches the deposit.
    final snapshot = robot.robot.snapshot();
    final reported = [for (index in axisJoints) snapshot.positions.get(index)];
    final actual = reported.copy();
    final values = physicalJoints.read([for (slot in physicalSlots) reported[slot]]);
    for (slot in 0...physicalSlots.length) actual[physicalSlots[slot]] = values[slot];
    final pose = solver.forward(actual);
    final fed = actual[extruderIndex] * gearRadius;
    for (spring in 0...springFollowers.length) {
      var put = springOffsets[spring], scale = 0.0;
      for (leader in 0...springLeaders[spring].length) {
        put += springRatios[spring][leader] * actual[springLeaders[spring][leader]];
        scale = Math.max(scale, Math.abs(springRatios[spring][leader]));
      }
      final stretch = Math.abs(actual[springFollowers[spring]] - put) / scale;
      if (stretch > nozzleDeviation) {
        nozzleDeviation = stretch;
        nozzleDeviationAt = session.simulationTime();
        nozzleDeviationLine = currentLine;
        nozzleDeviationDetail = [for (other in 0...springFollowers.length) {
          var sum = springOffsets[other], largest = 0.0;
          for (leader in 0...springLeaders[other].length) {
            sum += springRatios[other][leader] * actual[springLeaders[other][leader]];
            largest = Math.max(largest, Math.abs(springRatios[other][leader]));
          }
          robot.model.joints[springFollowers[other]].id
            + " " + Math.round((actual[springFollowers[other]] - sum) / largest * 1e6) + " um";
        }].join(", ") + ", reported speeds "
          + [for (axis in job.axes) Math.round(snapshot.velocities.get(indexOfJoint(axis)) * 1e3) + " mm/s"].join(" ");
      }
    }
    activeStock.follow(Vec3(pose.x, pose.y, pose.z),
      fed,
      lastHeight = printGeometry.heightAt(currentLine, lastHeight),
      session.fixedTimestep(),
      at.op,
      provenance ?? Provenance(0, 0, 0));
    depositSeconds += std.time.Clock.unixTime() - clock;
  }

  /** Shows the printed material as it grows: a few times a second it is contoured on its own thread and the chunks that changed are shown. */
  override public function present():Void {
    final laid = stock;
    final id = stockObject;
    if (laid == null || id == null || !showPrint) return;
    final clock = std.time.Clock.unixTime();
    final chunks = laid.takePreview();
    if (chunks != null) project.runtimeGeometry().setRuntimeGeometryParts(id, laid.previewChunks(), chunks);
    final now = session.simulationTime();
    if (laid.hasChanged()
      && (now - stockShownAt >= STOCK_REFRESH || now < stockShownAt) && laid.refreshPreview()) {
      stockShownAt = now;
    }
    meshingSeconds += std.time.Clock.unixTime() - clock;
  }

  /** Stops printing and gives the printed part's object its own geometry back. */
  override public function dispose(?releases:Array<() -> Void>):Void {
    final retiredStock = stock;
    if (retiredStock != null) {
      if (releases == null) retiredStock.dispose();
      else releases.push(() -> retiredStock.dispose());
    }
    stock = null;
    if (stockObject != null) project.runtimeGeometry().clearRuntimeGeometry(stockObject);
  }

  /** A robot that faults while the print runs is told with the heaters' last reports: the controller's fault shows there first. */
  override function failureReason(reason:String):String {
    final seen = [for (name in heaterNames()) {
      final reading = readings.get(name);
      reading == null ? '$name (no report)'
        : '$name ${Math.round(reading.celsius)}/${Math.round(reading.targetCelsius)} C duty ${Math.round(reading.duty * 100)} % fault ${reading.fault}';
    }];
    return '$reason (${seen.join(", ")}; line $currentLine, layer $layer)';
  }

  override function resetJob():Void {
    if (stock != null) {
      stock.dispose();
      stock = null;
      stockShownAt = Math.NEGATIVE_INFINITY;
    }
    if (stockObject != null) project.runtimeGeometry().clearRuntimeGeometry(stockObject);
    lastHeight = 0.0;
    nozzleDeviation = 0.0;
    heaters.reset();
    readings.clear();
    layer = 0;
    readyAt = session.simulationTime() + SYNC_DELAY;
    synchronised = false;
  }

  /** The latest report of heater `name` (`hotend`, `bed`), or null before the device has reported. */
  public function heaterReading(name:String):Null<HeaterReading> return readings.get(name);

  public function heaterNames():Array<String> return [for (heater in job.heaters) heater.name];

  var shownLayer = -1;
  final shownTemperatures:Array<Int> = [];
  final shownTargets:Array<Int> = [];
  var shownStatusDetail = "";

  /** The program's G-code is a print: the panel shows its layer and temperatures. */
  override public function statusDetail():String {
    var changed = shownLayer != layer;
    for (index in 0...job.heaters.length) {
      final reading = readings.get(job.heaters[index].name);
      final temperature = reading == null ? -2147483648 : Math.round(reading.celsius);
      final target = reading == null ? -2147483648 : Math.round(reading.targetCelsius);
      if (index >= shownTemperatures.length) {
        shownTemperatures.push(temperature);
        shownTargets.push(target);
        changed = true;
      } else if (shownTemperatures[index] != temperature || shownTargets[index] != target) {
        shownTemperatures[index] = temperature;
        shownTargets[index] = target;
        changed = true;
      }
    }
    if (changed) {
      shownLayer = layer;
      var text = ' · layer $layer/$layerCount';
      for (index in 0...job.heaters.length) {
        if (shownTemperatures[index] != -2147483648) {
          final name = job.heaters[index].name;
          text += ' · $name ${shownTemperatures[index]}/${shownTargets[index]} °C';
        }
      }
      shownStatusDetail = text;
    }
    return shownStatusDetail;
  }

  override public function title():String return "PRINT PROGRAM";
}
