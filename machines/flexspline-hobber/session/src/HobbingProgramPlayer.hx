package hobber.session;

import materia.cam.HobbingJob;
import materia.cam.HobbingSettings;
import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.machine.process.guard.EnclosureGuardPlayer;
import materia.machine.process.guard.GuardedProcess;
import materia.machine.process.guard.GuardedProcess.GuardedProcessState;
import materia.project.SceneArtifact.SceneArtifactHobbing;
import materia.motion.event.EventValue;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.ProgramCompiler;
import nativekit.sim.SimSession;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionCapabilities.SessionPhysicsPresentation;
import materia.process.session.SessionCapabilities.SessionWallClock;
import materia.process.session.SessionMember;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationStepObserver;
import materia.spatial.LengthUnit;
import std.Int64;
import std.Observable;
import materia.stock.hobbing.HobbingAxes;
import materia.toolpath.motion.GearBinding;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.SpindleDriveBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.ToolpathLowering;
import materia.toolpath.motion.ToolpathMotionBinding;
import materia.toolpath.motion.CutterGeometry;

/** HB8 program executed through the ordinary plan runtime; cuts only measured after-step state. */
class HobbingProgramPlayer implements SessionMember implements SessionWallClock implements SessionPhysicsPresentation implements SimulationStepObserver implements Observable implements GuardedProcess {
  public private(set) var scenario:Null<String>;
  public private(set) var scenarioStage = "waiting";
  var scenarioAccess = false;
  var parkStarted = false;
  public final job:HobbingJob;
  public final handling:Null<HobbingHandling>;
  public private(set) var cutCompleted = false;
  public private(set) var cutStarted = false;
  public private(set) var headRetracted = false;
  var handlingStart = -1.0;
  var handlingClock = 0.0;
  var unloadStart = -1.0;
  var sleeveDisplay = -1.0;
  var sleeveInstalled = false;
  public private(set) var sleeveMeshUploads = 0;
  final sleeveCenter:Array<Float>;
  final withdrawal:Null<materia.motion.program.MotionProgram>;
  public private(set) var stock:HobbingStock;
  public private(set) var failure:Null<String> = null;
  public private(set) var completed:Bool = false;
  public private(set) var elapsed:Float = 0;
  public private(set) var syncError:Float = 0;
  final config:SceneArtifactHobbing;
  final robot:AssemblyRobot;
  final simulation:Simulation;
  final session:SimSession;
  final project:SessionBuildContext;
  final centerMetres:Array<Float>;
  final frontDirection:Array<Float>;
  var physicalPresentation = false;
  final indices:Array<Int>;
  final offsets:Array<Float>;
  final observerId:Int;
  final compiler:ProgramCompiler;
  final program:materia.motion.program.MotionProgram;
  var motion:ManipulatorMotion;
  var started = false;
  var guardPermission = true;
  public private(set) var guardInterrupted = false;
  var guardStopRequested = false;
  public function canStartGuardedCut():Bool return scenario != "idle"
    && !started && !completed && failure == null && !guardInterrupted;
  public function guardMotionActive():Bool return motion.running;
  public function setGuardPermission(allowed:Bool):Void {
    guardPermission = allowed;
    if (!allowed && (started || parkStarted) && motion.running && !guardStopRequested) {
      guardStopRequested = true;
      guardInterrupted = true;
      try motion.stop() catch (error:Exception) {
        failure = "Guard stop: " + '$error';
        robot.robot.stop(materia.robot.core.StopMode.Emergency);
      }
    }
  }

  final spindleAtSpeedChannel:String;
  var startTime = 0.0;
  var disposed = false;
  final trace:Bool = (#if wasm (null:Null<String>) #else std.process.Environment.variable("HOBBER_TRACE") #end) == "1";
  var traceTime = -1.0;
  public function new(config:SceneArtifactHobbing,
      robot:AssemblyRobot,
      simulation:Simulation,
      session:SimSession,
      project:SessionBuildContext) {
    final configHandling = config.handling;
    handling = configHandling == null
      ? null : HobbingHandling(configHandling.frontApproachMm ?? 0,
      configHandling.liftMm ?? 120);
    this.config = config;
    this.robot = robot;
    this.simulation = simulation;
    this.session = session;
    this.project = project;
    indices = [for (id in config.axes) [for (j in 0...robot.model.joints.length) if (robot.model.joints[j].id
      == id) j][0]];
    final definition = project.assemblyDefinition();
    if (definition == null) throw "Hobbing needs assembly placement";
    final placement = project.placement();
    if (placement == null) throw "Hobbing needs assembly placement";
    offsets = [for (i in 0...6) placement.joint(config.axes[i]) * (i < 3 ? project.assemblyUnitMetres() : 1.0)];
    final frame = placement.worldPose(config.stock);
    frontDirection = AssemblyRobot.rotate([frame.qx, frame.qy, frame.qz, frame.qw],
      [-Math.cos(offsets[5]), Math.sin(offsets[5]), 0]);
    final component = definition.occurrences.filter(o -> o.id == config.stock)[0].definition;
    final c = project.assemblyPreviewCenter(component);
    centerMetres = c == null ? [0.0, 0, 0] : [for (value in c) value * project.assemblyUnitMetres()];
    final spec = GearSpec(config.module, config.teeth, config.width, Involute(config.pressureAngle));
    final hob = HobDesign(ConjugateRack.of(spec.profile()), config.starts, config.outside, config.gashes);
    final settings = HobbingSettings {feedPerRevolution = config.feed, cuttingSpeed = config.cuttingSpeed};
    if (config.tolerance >= 0.001) settings.infeed = 5; // coarse smoke: faster below-face air approach, mm/s
    settings.xAxis = config.axes[0];
    settings.yAxis = config.axes[1];
    settings.zAxis = config.axes[2];
    settings.tiltJoint = config.axes[3];
    settings.hobJoint = config.axes[4];
    settings.tableJoint = config.axes[5];
    job = HobbingJob(spec, hob, config.length, settings);
    final spindleDrive = SpindleDriveBinding.resolve(robot.blueprint, indices[4]);
    final binding = MachineBinding("hobber-axes",
      config.axes[0],
      config.axes[1],
      config.axes[2],
      0.02,
      ToolpathChannels("", spindleDrive.name));
    binding.spindleDrive = spindleDrive;
    spindleAtSpeedChannel = binding.channels.spindleAtSpeed;
    binding.spindleJointId = config.axes[4];
    binding.auxiliaryJoints = [config.axes[3], config.axes[5]];
    final delays:Map<String, Int> = [config.axes[4] => 0,
      config.axes[5] => 0]; // physics samples carry their real timestamp; no extra transport delay
    GearBinding.install(binding, robot.model, config.controllerHz, delays, [config.axes[5]]);
    final axes = [for (i in 0...3) {
      final j = robot.model.joints[indices[i]];
      final l = robot.model.coupledLimits(j.id, materia.robot.model.SteadyLoads());
      materia.motion.axis.MotionAxisBlueprint(config.axes[i],
        [j.id],
        j.limits.lower + offsets[i],
        j.limits.upper + offsets[i],
        l.requireVelocity(),
        l.requireAcceleration(),
        {homePosition: offsets[i], jointScales: [1.0], jointOffsets: [-offsets[i]]});
    }];
    final bp = MotionSystemBlueprint(robot.model, robot.blueprint, axes, session.fixedTimestep());
    final held = [config.axes[4]];
    final motionConfig = project.machineMotion();
    final guardConfig = motionConfig?.enclosureGuard;
    if (guardConfig != null) {
      // A process actuator may carry mechanically coupled door leaves or shafts.
      final owned = robot.blueprint.processJoints();
      for (index in 0...owned.length) {
        if (owned[index]
          && !held.contains(robot.model.joints[index].id)) {
          held.push(robot.model.joints[index].id);
        }
      }
    }
    final planning = ToolpathMotionBinding(binding, bp, null, null, held);
    compiler = planning.compiler;
    final lowered = ToolpathLowering(binding).lower([for (op in job.program.ops) switch op {
      case PositionJoint(id, position, span):
        final at = config.axes.indexOf(id);
        materia.toolpath.path.ToolpathOp.PositionJoint(id, position - (at < 0 ? 0 : offsets[at]), span);
      case _:
        op;
    }]);
    if (lowered.program == null) throw "Empty hobbing program";
    program = lowered.program;
    final hc = config.handling;
    final handlingSpan = materia.toolpath.path.Provenance.cam(0, "loading clearance");
    withdrawal = hc == null ? null : ToolpathLowering(binding).lower([
      materia.toolpath.path.ToolpathOp.SetSetup("hobber-axes", handlingSpan),
      materia.toolpath.path.ToolpathOp.PositionJoint(config.axes[0],
        LengthUnit.mmToMetres(hc.retractX) - offsets[0],
        handlingSpan),
      materia.toolpath.path.ToolpathOp.PositionJoint(config.axes[2], -offsets[2], handlingSpan),
      materia.toolpath.path.ToolpathOp.PositionJoint(config.axes[1], -offsets[1], handlingSpan),
      materia.toolpath.path.ToolpathOp.End(handlingSpan)
    ]).program;
    if (hc != null) {
      final sleeveId = hc.sleeve;
      final sleeve = definition.occurrences.filter(o -> o.id == sleeveId)[0];
      if (sleeve == null) throw "Handling sleeve is absent";
      final sc = project.assemblyPreviewCenter(sleeve.definition);
      if (sc == null) throw "Handling sleeve preview center is absent";
      sleeveCenter = [for (v in sc) v * project.assemblyUnitMetres()];
    } else {
      sleeveCenter = [0.0, 0, 0];
    }
    motion = buildMotion(robot, compiler, indices, spindleAtSpeedChannel, job);
    stock = HobbingStock(config, centerMetres);
    observerId = simulation.addStepObserver(this);
    selectScenario(project.hobbingScenario() == null ? config.scenario : project.hobbingScenario());
  }
  public function selectScenario(id:Null<String>):Void {
    if (id != null && (switch id {
      case "idle" | "cutting" | "loading": false;
      default: true;
    })) {
      throw "Unknown hobbing scenario";
    }
    setScenario(id);
    scenarioStage = id == "idle" ? "idle" : "waiting";
    scenarioAccess = false;
    parkStarted = false;
    handlingClock = 0;
    if (handling != null) {
      handling.inspect("sequence");
      if (id == "cutting" || id == "idle") handling.cutting();
      else handling.load(0);
    }
  }
  /** Runs on the guard's playback owner after a measured feedback image is published. */
  public function guardedState():GuardedProcessState return GuardedProcessState(idle: scenario == "idle",
    failed: failure != null,
    interrupted: guardInterrupted,
    completed:,
    started: cutStarted);

  public function advanceScenario(guard:EnclosureGuardPlayer):Void {
    if (scenario == null || scenario == "idle" || completed) return;
    final s = guard.status();
    scenarioAccess = s.initialized && s.open && !s.locked && s.axesStandstill && s.spindleStandstill && !s.fault;
    if (s.fault || guardInterrupted || failure != null) {
      scenarioStage = "stopped";
      scenarioAccess = false;
      return;
    }
    if (!s.initialized) return;
    if (scenarioStage == "waiting") {
      if (s.phase == "Open") {
        guard.requestClose();
        scenarioStage = "securing";
      } else if (s.canStart) {
        guard.requestCut();
        scenarioStage = scenario == "loading" ? "parking" : "cutting";
      }
    } else if (scenarioStage == "securing" && s.canStart) {
      guard.requestCut();
      scenarioStage = scenario == "loading" ? "parking" : "cutting";
    } else if (scenarioStage == "opening-load" || scenarioStage == "opening-unload") {
      if (s.phase == "Secured") {
        guard.requestOpen();
        scenarioStage = scenarioStage == "opening-load" ? "wait-load-door" : "wait-unload-door";
      }
    } else if (scenarioAccess && (scenarioStage == "wait-load-door" || scenarioStage == "wait-unload-door")) {
      scenarioStage = scenarioStage == "wait-load-door" ? "loading" : "unloading";
      handlingClock = 0;
      if (handling != null) {
        if (scenarioStage == "loading") handling.load(0);
        else handling.unload(0);
      }
    } else if (scenarioStage == "closing-cut" && s.phase == "Open") {
      guard.requestClose();
      scenarioStage = "wait-cut-door";
    } else if (scenarioStage == "wait-cut-door" && s.canStart) {
      guard.requestCut();
      scenarioStage = "cutting";
      headRetracted = false;
    }
  }
  public function scenarioLabel():String return switch (scenarioStage) {
    case "idle":
      "Idle - door controls available";
    case "waiting", "securing", "wait-cut-door":
      "Waiting for closed and locked feedback";
    case "parking":
      "Parking head for loading";
    case "opening-load", "wait-load-door":
      "Opening doors for loading";
    case "loading":
      "Loading and clamping cup";
    case "closing-cut":
      "Closing doors before cutting";
    case "cutting":
      cutCompleted ? "Retracting head" : "Cutting";
    case "opening-unload", "wait-unload-door":
      "Opening doors for unloading";
    case "unloading":
      "Releasing and unloading cup";
    case "completed":
      "Completed";
    case "stopped":
      "Stopped - reset before retrying";
    default:
      "Ready";
  };
  static function buildMotion(robot:AssemblyRobot,
      compiler:ProgramCompiler,
      indices:Array<Int>,
      spindleAtSpeedChannel:String,
      job:HobbingJob):ManipulatorMotion {
    function readInput(channel:String):Null<EventValue> {
      final s = robot.robot.snapshot();
      final b = s.velocities.get(indices[4]);
      // The cartridge encoder supplies absolute phase to the electronic gear. A velocity drive has no position-zero
      // contract, and a compliant transmission may settle away from its assembled angle while stopped.
      if (channel == "hob.job_ready") return Digital(Math.abs(b) < 0.01);
      if (channel == "hob.stopped") return Digital(Math.abs(b) < 0.01);
      if (channel == spindleAtSpeedChannel) return Digital(isSpindleAtSpeed(job, b));
      return null;
    }
    return ManipulatorMotion(robot.robot, compiler, readInput, () -> robot.runtime.pollEvents());
  }
  static function isSpindleAtSpeed(job:HobbingJob, velocity:Float):Bool {
    final target = job.rpm * 2 * Math.PI / 60;
    return Math.abs(velocity - target) < Math.max(0.01, target * 0.001);
  }
  function newMotion():ManipulatorMotion return buildMotion(robot, compiler, indices, spindleAtSpeedChannel, job);
  function spindleAtSpeed(velocity:Float):Bool return isSpindleAtSpeed(job, velocity);
  /** Display-only transfer time; paused playback never advances it. */
  public function advance(seconds:Float):Void advanceHandling(seconds);

  public function presentPhysics(physics:Bool):Void presentStockFrame(physics);

  public function advanceHandling(seconds:Float):Void {
    if (scenario != null) {
      if (scenario == "loading"
        && scenarioAccess && (scenarioStage == "loading" || scenarioStage == "unloading")) {
        handlingClock += seconds;
      }
    } else if (handling != null
      && !completed && handling.inspection == "sequence" && (!cutStarted || headRetracted)) {
      handlingClock += seconds;
    }
  }
  public function feed():Void {
    if (disposed) return;
    if (scenario == "loading" && !guardInterrupted
      && failure == null && handling != null && (scenarioStage == "loading" || scenarioStage == "unloading")) {
      if (!scenarioAccess) return;
      if (scenarioStage == "loading") {
        if (handling.load(handlingClock)) scenarioStage = "closing-cut";
      } else if (handling.unload(handlingClock)) {
        setCompleted(true);
        scenarioStage = "completed";
      }
      return;
    }
    if (!guardPermission || guardInterrupted) {
      if (guardStopRequested && motion.running) motion.update(session.fixedTimestep());
      if (motion.failure != null) failure = motion.failure;
      return;
    }
    if (completed || failure != null || scenario == "idle") return;
    if (scenario != null && scenarioStage != "cutting" && scenarioStage != "parking") return;
    try {
      if (scenarioStage == "parking") {
        if (!parkStarted) {
          final park = withdrawal;
          if (park == null) throw "Loading needs a park program";
          motion.run(park);
          parkStarted = true;
        }
        motion.update(session.fixedTimestep());
        failure = motion.failure;
        if (motion.completed) {
          headRetracted = true;
          scenarioStage = "opening-load";
        }
        return;
      }
      final now = session.simulationTime();
      if (handling != null && handling.inspection != "sequence") return;
      if (scenario == null && handling != null && !cutStarted) {
        if (handlingStart < 0) handlingStart = handlingClock;
        if (!handling.load(handlingClock - handlingStart)) return;
      }
      if (!started) {
        startTime = now;
        motion.run(program);
        started = true;
        setCutStarted(true);
      }
      if (!cutCompleted) {
        handling?.cutting();
        motion.update(session.fixedTimestep());
        failure = motion.failure;
        if (motion.completed) {
          setCutCompleted(true);
          elapsed = now - startTime;
          stock.finish(elapsed, syncError);
          if (handling == null || scenario == "cutting") {
            setCompleted(true);
            scenarioStage = "completed";
            return;
          }
          final retract = withdrawal;
          if (retract == null) throw "Missing head withdrawal program";
          motion.run(retract);
          handling.retracting();
        }
      } else if (handling != null && !headRetracted) {
        handling.retracting();
        motion.update(session.fixedTimestep());
        failure = motion.failure;
        if (motion.completed) {
          final x = LengthUnit.metresToMm(robot.robot.snapshot().positions.get(indices[0]) + offsets[0]);
          final hc = config.handling;
          if (hc == null) throw "Handling configuration absent";
          final q = robot.robot.snapshot().positions;
          if (Math.abs(x - hc.retractX) > 0.01 || Math.abs(LengthUnit.metresToMm(q.get(indices[2]) + offsets[2])) > 0.01
            || Math.abs(LengthUnit.metresToMm(q.get(indices[1]) + offsets[1]))
            > 0.01) {
            throw "Head has not reached loading park X/Y/Z";
          }
          headRetracted = true;
          unloadStart = handlingClock;
          if (scenario == "loading") scenarioStage = "opening-unload";
        }
      } else if (handling != null) setCompleted(handling.unload(handlingClock - unloadStart));
    } catch (e:Exception) {
      failure = '$e';
      motion.abort();
    }
  }
  public function afterSimulationStep(timestamp:Int64):Void {
    if (!started
      || cutCompleted || completed || failure != null || disposed || (guardInterrupted && !motion.running)) {
      return;
    }
    try {
      final snapshot = robot.robot.snapshot();
      final q = snapshot.positions;
      final axes = HobbingAxes(LengthUnit.metresToMm(q.get(indices[0]) + offsets[0]),
        LengthUnit.metresToMm(q.get(indices[1]) + offsets[1]),
        LengthUnit.metresToMm(q.get(indices[2]) + offsets[2]),
        q.get(indices[3]) + offsets[3],
        q.get(indices[4]) + offsets[4],
        q.get(indices[5]) + offsets[5]);
      stock.follow(Int64.toFloat(timestamp) * 1e-9, axes, spindleAtSpeed(snapshot.velocities.get(indices[4])));
      if (trace && session.simulationTime() - traceTime >= 0.25) {
        traceTime = session.simulationTime();
        var contactCount = -1;
        final pairs:Array<{a:String, b:String, distanceM:Float}> = [];
        try {
          final contacts = simulation.robotContacts(robot.runtime);
          contactCount = contacts.length;
          for (contact in contacts) {
            if (contact.active) {
              pairs.push({
                a: robot.model.links[contact.linkIndex].id,
                b: contact.otherLink < 0 ? "environment" : robot.model.links[contact.otherLink].id,
                distanceM: contact.distance
              });
            }
          }
        } catch (_:Exception) {
          // Contact tracing is diagnostic only; keep emitting axis state without contact pairs.
        }
        println("HOBBER_TRACE " + materia.project.CanonicalJson.write({
          t: traceTime,
          x: axes.x,
          z: axes.z,
          b: axes.b,
          c: axes.c,
          cSet: robot.robot.snapshot().setpointPositions.get(indices[5]) + offsets[5],
          contacts: contactCount,
          contactPairs: pairs,
          expected: axes.b * config.starts / config.teeth + job.passes[0].tablePhase,
          removed: stock.forces.last?.removedVolume ?? 0
        }));
      }
      // Compare measured phase only while the material feed is underway (A and C datum already positioned).
      if (stock.forces.last != null && stock.forces.last.removedVolume > 0 && axes.b > 1) {
        final phase = job.passes[0].tablePhase;
        final error = Math.abs(axes.c - axes.b * config.starts / config.teeth - phase);
        if (trace && error > Math.max(1e-8, syncError * 1.2)) {
          final force = stock.forces.last;
          println("HOBBER_SYNC " + materia.project.CanonicalJson.write({
            t: session.simulationTime(), errorArcsec: error * 648000 / Math.PI,
            x: axes.x, z: axes.z, b: axes.b, c: axes.c,
            bVelocity: snapshot.velocities.get(indices[4]), cVelocity: snapshot.velocities.get(indices[5]),
            cSet: snapshot.setpointPositions.get(indices[5]) + offsets[5], cEffort: snapshot.efforts.get(indices[5]),
            passStart: force?.pass?.start ?? 0, passEnd: force?.pass?.end ?? 0
          }));
        }
        syncError = Math.max(syncError, error);
      }
      elapsed = session.simulationTime() - startTime;
      if (stock.maxBytes > 128 * 1024 * 1024
        || stock.stream.peakFrames > 4096) {
        throw "Hobbing allocation budget exceeded";
      }
    } catch (e:Exception) {
      failure = '$e';
      motion.abort();
    }
  }
  /** Inspection is paused and view-only; never resets or rewrites the cut stock. */
  public function inspectCup(mode:String):Void {
    if (handling == null) throw "This scene has no cup handling demonstration";
    if (mode != "sequence"
      && cutStarted && !completed) {
      throw "Finish or reset the handling sequence before inspecting another state";
    }
    if (mode == "finished" && !cutCompleted) throw "No finished cut is available";
    handling.inspect(mode);
    present();
  }
  /** Use the same authored/live frame selection as the viewport. */
  public function presentStockFrame(physical:Bool):Void {
    physicalPresentation = physical;
    present();
  }
  public function present():Void {
    if (disposed) return;
    final lift = handling?.displayedLift() ?? 0;
    final blank = handling != null && (handling.inspection == "blank" || handling.inspection == "clamped");
    final front = handling?.displayedFront() ?? 0;
    final q = project.sceneObjectRotation("project:" + config.stock);
    if (q == null) throw "Cup presentation frame is absent";
    final c = robot.robot.snapshot().positions.get(indices[5]) + offsets[5];
    // Sensors are safe to read on the UI owner while physics runs in the background.
    // The cup rotates only about C; paused inspection uses the authored scene frame.
    final local = physicalPresentation ? [-front * Math.cos(c), front * Math.sin(c), 0.0] : AssemblyRobot.rotate([
      -q[0],
      -q[1],
      -q[2],
      q[3]
    ],
      [for (v in frontDirection) v * front]);
    final stockId = "project:" + config.stock;
    final geometry = stock.geometry(blank);
    if (geometry != null) project.runtimeGeometry().setRuntimeGeometryParts(stockId, 1, [0 => geometry]);
    project.runtimeGeometry().setRuntimeGeometryPartTransform(stockId,
      0,
      nativekit.scene.Transform.identity().translated(LengthUnit.mmToMetres(local[0]),
      LengthUnit.mmToMetres(local[1]),
      LengthUnit.mmToMetres(lift)));
    if (handling != null) {
      final clamp = handling.displayedClamp();
      if (clamp != sleeveDisplay) {
        final h = config.handling;
        if (h == null) throw "Handling configuration absent";
        if (!sleeveInstalled) {
          final outer = h.outside / 2;
          final inner = outer - h.wall;
          final sleeve = CutterGeometry.sectionGeometry([
            {r: inner, z: 0.0},
            {r: outer, z: 0.0},
            {r: outer, z: h.length},
            {r: inner, z: h.length},
            {r: inner, z: 0.0}
          ],
            (x, y, z) -> [
              LengthUnit.mmToMetres(x) - sleeveCenter[0],
              LengthUnit.mmToMetres(y) - sleeveCenter[1],
              LengthUnit.mmToMetres(z) - sleeveCenter[2]
            ],
            (x, y, z) -> [x, y, z]);
          project.runtimeGeometry().setRuntimeGeometryParts("project:" + h.sleeve, 1, [0 => sleeve]);
          sleeveInstalled = true;
          sleeveMeshUploads++;
        }
        // Illustrative outer-radius fit take-up, affine radial scaling about the bore axis.
        // This is display-only; hydraulic strain/contact and wall thickness are not qualified.
        final scale = 1 + clamp * h.radialTravel / (h.outside / 2);
        project.runtimeGeometry().setRuntimeGeometryPartTransform("project:" + h.sleeve,
          0,
          nativekit.scene.Transform.identity().set(0, scale).set(5, scale).translated((scale - 1) * sleeveCenter[0],
          (scale - 1) * sleeveCenter[1],
          0));
        sleeveDisplay = clamp;
      }
    }
  }
  public function beforeReset():Void {
    if (motion.running) motion.abort();
  }
  public function reset():Void {
    stock.dispose();
    stock = HobbingStock(config, centerMetres);
    motion = newMotion();
    started = false;
    setCutStarted(false);
    setCutCompleted(false);
    headRetracted = false;
    setCompleted(false);
    failure = null;
    syncError = 0;
    elapsed = 0;
    guardInterrupted = false;
    guardStopRequested = false;
    handlingStart = -1;
    handlingClock = 0;
    unloadStart = -1;
    sleeveDisplay = -1;
    if (handling != null) {
      handling.inspect("sequence");
      handling.load(0);
    }
    selectScenario(scenario);
  }
  /** Stops the cut and releases the stock; with `releases`, the whole release waits there. */
  public function dispose(?releases:Array<() -> Void>):Void {
    if (releases != null) {
      releases.push(() -> dispose());
      return;
    }
    if (disposed) return;
    beforeReset();
    disposed = true;
    simulation.removeStepObserver(observerId);
    stock.dispose();
  }
  function setScenario(value:Null<String>):Void scenario = value;
  function setCutStarted(value:Bool):Void {
    cutStarted = value;
  }
  function setCutCompleted(value:Bool):Void {
    cutCompleted = value;
  }
  function setCompleted(value:Bool):Void {
    completed = value;
  }
}
