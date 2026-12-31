package app;

import RobotKitRuntime;
import app.Present;
import app.ProjectSourceTestSupport.check;
import app.ProjectSourceTestSupport.checkJawOccurrencePoses;
import app.ProjectSourceTestSupport.requiredAssemblyDefinition;
import app.core.testing.UiQuery;
import app.project.ProjectDocumentSession;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.theme.Theme;
import materia.assembly.AssemblyDefinition;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.testing.CncRouterPreviewFixture;
import materia.machine.ui.ProcessJobCapabilities.CncJobCapability;
import materia.machine.ui.ProcessJobDecoder;
import materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind;
import materia.process.session.AssemblyRobot;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.ProjectSceneId;
import materia.robot.device.DeviceBinding;
import materia.robot.device.DeviceLayout;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Actuator;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationSpace;
import materia.robot.world.RobotWorld;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.toolpath.motion.CncProgramPlayer;
import materia.toolpath.motion.CncSessionProvider;
import materia.toolpath.motion.MachiningStock;
import std.Int64;

@:access(materia.process.session.MissionPlayer)
@:access(materia.process.session.MissionHandling)
@:access(materia.process.session.MissionWelding)
@:access(materia.motion.robot.ManipulatorMotion)
@:access(materia.motion.robot.PlanExecutor)
@:access(materia.process.WeldingPlanRunner)
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim.runtime.SimulationRuntime)
@:access(materia.robot.control.CellSignalBus)
@:access(app.EditorApp)
@:access(materia.process.session.CellSignals)
@:access(materia.robot.runtime.RuntimeRobotAdapter)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
class MachiningProjectTests {
  /** The screw router's cycle time and worst drive deviation, for the belt router to be compared with. */
  static var screwRouterSeconds = 0.0;

  static var screwRouterDeviation = 0.0;

  /** Exercise the generated mill's complete masses, screw relation and installed brake. */
  static function checkMillBrake(model:RobotModel):Void {
    check(model.brakes.length == 1,
      'mill has one installed Z brake, has ${model.brakes.length} (actuators ${[for (a in model.actuators) a.id].join(", ")})');
    final brake = model.brakes[0];
    var motorIndex = -1;
    var zIndex = -1;
    for (i in 0...model.joints.length) {
      if (model.joints[i].id == brake.joint) motorIndex = i;
      if (model.joints[i].id == "z") zIndex = i;
    }
    check(motorIndex >= 0 && zIndex >= 0, "installed mill brake binds the motor of the mechanical Z axis");
    final requestedZ = -0.03;
    var motorTarget = 0.0;
    var screwTerms = 0;
    for (coupling in model.couplings) {
      if (coupling.leader == model.joints[zIndex].id
        && coupling.follower == brake.joint) {
        motorTarget += coupling.ratio * requestedZ + coupling.offset;
        screwTerms++;
      }
    }
    check(screwTerms == 1, "mill brake check uses the installed Z screw relation");
    for (jammed in [false, true]) {
      final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
      if (jammed) {
        blueprint.brakePhysics[0] = materia.robot.runtime.RobotRuntimeBrakePhysicsBlueprint(motorIndex,
          brake.holdingEffort,
          1.0,
          brake.applicationDelay);
      }
      final physical = SimulationHarness(0.01, 1, SimulationSpace.MUJOCO);
      defer physical.dispose();
      final runtime = physical.simulation.addRobot(blueprint);
      runtime.submitTargets([
        materia.robot.core.JointTarget.position(zIndex, requestedZ),
        materia.robot.core.JointTarget.position(motorIndex, motorTarget)
      ],
        1);
      for (_ in 0...4) physical.step();
      final waiting = runtime.snapshot();
      final contacts = [for (sensor in waiting.sensors.toArray()) if (sensor.sensorId == brake.releasedSensor) sensor];
      check(contacts.length == 1 && contacts[0].values.get(0) == 0 && Math.abs(waiting.q.get(zIndex)) < 0.0001,
        "actual mill waits for physical released contact before moving its Z load");
      check((switch (runtime.channelValue(brake.releaseChannel)) {
        case ProcessEventValue.Digital(true): true;
        default: false;
      }),
        "actual mill energizes release while waiting for physical contact");
      for (_ in 0...100) physical.step();
      final moving = runtime.snapshot();
      if (jammed) {
        check(moving.faultCode == RobotKitRuntime.RobotKitRuntimeConstants.RK_FAULT_BRAKE_RELEASE_TIMEOUT,
          "actual mill faults when the brake cannot release within the controller timeout");
        check(Math.abs(moving.q.get(zIndex)) < 0.0001 && Math.abs(moving.effort.get(motorIndex)) < 1e-6,
          'release fault removes motor effort while the applied brake holds the actual Z load: q=${moving.q.get(zIndex)}, effort=${moving.effort.get(motorIndex)}, motor=${moving.q.get(motorIndex)}');
        check((switch (runtime.channelValue(brake.releaseChannel)) {
          case ProcessEventValue.Digital(false): true;
          default: false;
        }),
          "release fault de-energizes the device coil");
      } else {
        check(moving.q.get(zIndex) < -0.02,
          'actual Z load moves after release: q=${moving.q.get(zIndex)}, motor=${moving.q.get(motorIndex)}, '
          + 'setpoint=${moving.setpoint.get(zIndex)}, safety=${moving.safety}, fault=${moving.faultCode}, '
          + 'coil=${runtime.channelValue(brake.releaseChannel)}, jammed=$jammed, '
          + 'delay=${blueprint.brakePhysics[0].releaseDelay}, sourceNs=${moving.sourceTimestampNs}');
        runtime.submitStop(2, false);
        for (_ in 0...30) physical.step();
        final stopped = runtime.snapshot();
        check((switch (runtime.channelValue(brake.releaseChannel)) {
          case ProcessEventValue.Digital(true): true;
          default: false;
        })
          && Math.abs(stopped.q.get(zIndex) - moving.q.get(zIndex)) < 0.0001,
          "ordinary stop retains released brake and powered Z hold");
        runtime.submitStop(3, true);
        for (_ in 0...50) physical.step();
        final applied = runtime.snapshot();
        check((switch (runtime.channelValue(brake.releaseChannel)) {
          case ProcessEventValue.Digital(false): true;
          default: false;
        })
          && Math.abs(applied.effort.get(motorIndex)) < 1e-6 && Math.abs(applied.effort.get(zIndex)) < 1e-6,
          "emergency stop de-energizes the brake and disables motor and follower effort");
        final appliedContacts = [for (sensor in applied.sensors.toArray()) if (sensor.sensorId
          == brake.releasedSensor) sensor];
        check(appliedContacts.length == 1 && appliedContacts[0].values.get(0) == 0,
          "actual mill reports applied physical brake contact after emergency stop");
        for (_ in 0...50) physical.step();
        final held = runtime.snapshot();
        final drift = held.q.get(zIndex) - applied.q.get(zIndex);
        final sag = applied.q.get(zIndex) - stopped.q.get(zIndex);
        check(Math.abs(drift) < 0.00001 && Math.abs(sag) < 0.0002,
          'installed brake holds the actual mill Z load: sag=$sag m, settled drift=$drift m');
        runtime.resetSafety(4);
        for (_ in 0...50) physical.step();
        final reset = runtime.snapshot();
        check(reset.faultCode == 0 && Math.abs(reset.q.get(zIndex) - held.q.get(zIndex)) < 0.0001
          && (switch (runtime.channelValue(brake.releaseChannel)) {
            case ProcessEventValue.Digital(true): true;
            default: false;
          }),
            "mill reset releases afresh while holding the actual stopped Z pose");
        println('actual mill Z brake: ${brake.holdingEffort} N m; e-stop sag ${sag * 1000} mm, '
          + 'settled drift ${drift * 1000} mm over 0.5 s');
      }
    }
  }

  /** Exercise the saved scene, asynchronous preparation and desktop playback together. */
  public static function checkHobberInteractive(root:String, loading:Bool = false):Void {
    var scene = std.process.Environment.variable("HOBBER_GUI_SCENE");
    if (scene == null) scene = root + "/machines/flexspline-hobber/" + "hobber.scene.json";
    final fonts = FontCollection.create();
    fonts.add(tests.TestPaths.font());
    final editor = EditorApp(fonts, "/tmp/hobber-interactive-" + std.process.Environment.id() + ".json");
    ApplicationSimulation.of(editor).backgroundPacing = true;
    defer {
      editor.dispose();
      fonts.dispose();
    }
    editor.session.open(scene);
    editor.documentChanged();
    final openDeadline = std.time.Clock.unixTime() + 180;
    while (editor.openingProject() && std.time.Clock.unixTime() < openDeadline) {
      editor.tick();
      std.time.Clock.sleep(0.005);
    }
    check(!editor.openingProject(), "Loading scene finishes project generation");
    function cupBounds():materia.scene.Bounds {
      final nodes = editor.scene.runtimePartNodes("project:machine/blank");
      return nodes.length == 0 ? editor.scene.info("project:machine/blank").bounds()
        : Present.of(editor.scene.renderSnapshot().findNode(nodes[0])).bounds();
    }
    hobber.ui.HobbingScenarioControl.select(ApplicationSimulation.of(editor),
      EditorMachineDocument.of(editor.session), editor.session,
      loading ? "loading" : "cutting");
    final original = cupBounds();
    editor.commands.execute("sim.play");
    var deadline = std.time.Clock.unixTime() + 60;
    while (materia.sim.ui.SimulationHostState.of(editor).simulationBuild != null
      && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.005);
    }
    final player = hobber.session.HobbingSessionProvider.player(ApplicationSimulation.of(editor));
    if (player == null) {
      throw "Saved cutting scene did not install hobbing player: "
        + ApplicationSimulation.of(editor).error + "; " + editor.logLines.join(" | ");
    }
    deadline = std.time.Clock.unixTime() + (loading ? 180 : 120);
    while (!player.completed && player.failure == null && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.005);
    }
    player.stock.preview.wait();
    player.present();
    final visible = cupBounds();
    println("HOBBER_PLAYBACK_STATE " + materia.project.CanonicalJson.write({
      completed: player.completed,
      failure: player.failure,
      phase: player.handling == null ? "cut-only" : player.handling.phase,
      elapsed: player.elapsed,
      windows: player.stock.stream.passes
    }));
    check(player.failure == null, "Desktop hobbing failure: " + player.failure);
    check(original.valid && visible.valid, "Stock display has valid bounds");
    final lift = loading ? 0.035 : 0;
    check(Math.abs(original.minZ + lift - visible.minZ) < 1e-5
      && Math.abs(original.maxZ + lift - visible.maxZ) < 1e-5,
      'Runtime stock stays at fixture height: original ${original.minZ}..${original.maxZ}, visible ${visible.minZ}..${visible.maxZ}');
    check(ApplicationSimulation.of(editor).timestep == 1.0 / 4000,
      "Prepared playback retains the hobbing controller timestep");
    println("HOBBER_INTERACTIVE " + materia.project.CanonicalJson.write({
      completed: player.completed,
      failure: player.failure,
      elapsed: player.elapsed,
      windows: player.stock.stream.passes,
      report: player.stock.report,
      logs: editor.logLines
    }));
    check(player.failure == null, "Desktop hobbing failure: " + player.failure);
    check(player.completed, "Desktop playback completes the cutting job");
    check(player.sleeveMeshUploads == 1, "Sleeve animation uses one cached mesh");
    check(player.stock.forces.maxTangential > 0, "Desktop playback removes material");
    if (loading) {
      final handling = player.handling;
      if (handling == null) throw "Handling timeline missing";
      check(player.cutCompleted && player.headRetracted, "Cut finishes and head retracts before unload");
      // Scene bounds use the authored CAD transform; viewport applies the live snapshot separately.
      final item = editor.scene.object("project:machine/blank");
      if (item == null || item.rotation == null) throw "Cup display frame absent";
      final q = item.rotation;
      final local = AssemblyRobot.rotate([-q[0], -q[1], -q[2], q[3]],
        [
          (visible.minX + visible.maxX) / 2 - item.x,
          (visible.minY + visible.maxY) / 2 - item.y,
          (visible.minZ + visible.maxZ) / 2 - item.z
        ]);
      final live =
        [for (p in ApplicationSimulation.of(editor).capturePresentationSnapshot().environment) if (p.id
        == "project:machine/blank") p][0];
      check(live != null, "Live cup presentation exists");
      final displacement = AssemblyRobot.rotate(live.rotation, local);
      check(Math.abs(live.position[0] + displacement[0]) < 0.0001
        && Math.abs(live.position[1] + displacement[1] + 0.250) < 0.0001,
        "Front transfer stays on machine -Y after C rotates");
      ApplicationSimulation.of(editor).stop();
      editor.tick();
      player.present();
      final paused = cupBounds();
      check(Math.abs((paused.minY + paused.maxY - original.minY - original.maxY) / 2 + 0.250) < 0.0001,
        "Paused cup retains the fixed front approach");
      check(handling.clamp == 0 && handling.liftMm == 35 && handling.frontMm == 250,
        "Finished cup lifted after release");
      final intervals = player.stock.stock.intervalCount();
      final uploads = player.stock.displayMeshUpdates;
      for (t in 0...120) {
        handling.unload(1.5 + t / 48);
        player.present();
      }
      check(player.stock.displayMeshUpdates == uploads, "Unloading transforms do not rebuild/upload stock geometry");
      handling.unload(4);
      player.inspectCup("clamped");
      final clamped = cupBounds();
      check(Math.abs(clamped.minZ - original.minZ) < 1e-5 && Math.abs(clamped.maxZ - original.maxZ) < 1e-5,
        "Clamped inspection shows complete cup at fixture");
      player.inspectCup("blank");
      player.inspectCup("finished");
      check(player.stock.stock.intervalCount() == intervals, "Inspection preserves actual cut stock");
      check(ApplicationSimulation.of(editor).reset(), "Loading demo resets");
      check(!player.completed
        && !player.cutStarted && handling.clamp == 0 && handling.liftMm == 35 && handling.frontMm == 250,
        "Reset restores handling timeline");
    }
    ApplicationSimulation.of(editor).stop();
  }

  /** HB6 acceptance: generation, derived drives and a short zero-command MuJoCo hold. */
  public static function checkFlexsplineHobber(root:String):Void {
    final manifest =
      std.fs.Files.canonical(root + "/machines/flexspline-hobber/materia.project.hxon").unwrap().toString();
    final generated = MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
    final definition = generated.assemblyDefinition;
    if (definition == null) throw "hobber has no assembly definition";
    // The external electrical rack: the panel, its supply and every drive's driver.
    final drivers = [for (o in definition.occurrences) if (o.id.startsWith("machine/")
      && o.id.endsWith("-driver")) o.id.removePrefix("machine/")];
    for (axis in ["Xdrive-driver", "Ydrive-driver", "Zdrive-driver"]) {
      check(drivers.contains(axis),
        'hobber has the $axis driver (${drivers.join(", ")})');
    }
    for (id in ["electricalPanel", "powerSupply"].concat(drivers)) {
      // The external electrical rack keeps its geometry but every view of the machine hides it.
      final occurrence = "machine/" + id;
      final presentation = generated.presentation;
      check(definition.occurrences.count(o -> o.id == occurrence) == 1,
        "hobber keeps its electrical occurrence: " + id);
      if (presentation == null) throw "hobber has no presentation views";
      check(presentation.views.length > 0, "hobber has presentation views");
      for (view in presentation.views) {
        check(view.visibility.any(rule -> rule.select.occurrence == occurrence
          && rule.mode.match(materia.presentation.AssemblyPresentation.VisibilityMode.Hidden)),
          'hobber view ${view.id} hides its electrical occurrence $id');
      }
    }
    final model = AssemblySimulationBridge.toRobotModel(definition, generated.physical).model;
    // The guarded door moves as a guard-owned process joint; its actuator hardware is not modelled.
    check(model.actuators.length == 6,
      'hobber exports its six machine drives: ${[for (a in model.actuators) a.id].join(", ")}');
    // The linear axes; Y is the travel of its linear module.
    for (joint in ["machine/X", "machine/Ymodule/travel", "machine/Z"]) {
      final limits = model.coupledLimits(joint, SteadyLoads());
      final velocity = limits.velocity;
      final acceleration = limits.maxAcceleration;
      check(velocity != null && velocity > 0 && acceleration != null && acceleration > 0,
        'hobber $joint limits derive from screw/motor/load (velocity $velocity, acceleration $acceleration)');
    }
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    final process = blueprint.processJoints();
    for (i in 0...model.joints.length) {
      final id = '${model.joints[i].id}';
      if (id == "machine/spindle/B") check(process[i], "hob B is process velocity owned");
      if (id == "machine/table/C") check(!process[i], "table C remains servo controlled before EGB");
    }
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, manifest);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      session.dispose();
    }
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "hobber MuJoCo build: " + simulation.error);
    final player = hobber.session.HobbingSessionProvider.player(simulation);
    if (player == null) throw "hobber cutting job was not installed";
    var guard = 0;
    while (!player.completed && player.failure == null && guard++ < 240000) simulation.step();
    println("HOBBER_DIAGNOSTIC " + materia.project.CanonicalJson.write({
      completed: player.completed,
      failure: player.failure,
      cycleSeconds: player.elapsed,
      syncArcsec: player.syncError * 648000 / Math.PI,
      windows: player.stock.stream.passes,
      inspectionFailure: player.stock.measurementFailure
    }));
    check(player.failure == null, "hobber cut failed: " + player.failure);
    check(player.completed, "hobber cut did not complete in 60 simulated seconds");
    check(player.stock.stream.passes > 0, "measured gash windows cut the stock");
    check(player.stock.stock.intervalCount()
      > player.stock.stock.grid.radialCount * player.stock.stock.grid.axialCount,
      "actual teeth emerge from the annular stock");
    check(player.stock.collisions == 0, "hob cutter clears mandrel and table fixture envelopes");
    check(player.stock.maxBytes < 128 * 1024 * 1024 && player.stock.stream.peakFrames < 4096,
      "hobber stock/window allocation budget");
    check(player.stock.measurement != null, "HB4 inspection completed: " + player.stock.measurementFailure);
    check(player.elapsed > player.job.cuttingSeconds && Math.isFinite(player.syncError),
      "measured total cycle and synchronization are reported");
    // Clock-alignment regression: two table encoder quanta, with no owner-tick allowance.
    // The precision error budget has its own much tighter acceptance.
    final syncBudget = 2 * 2 * Math.PI / 8388608;
    check(player.syncError <= syncBudget, "cutting synchronization exceeds two table encoder quanta");
    println("HOBBER_ACCEPTANCE " + materia.project.CanonicalJson.write({
      cycleSeconds: player.elapsed,
      cuttingSeconds: player.job.cuttingSeconds,
      syncArcsec: player.syncError * 648000 / Math.PI,
      grade: player.stock.measurement?.overallGrade,
      isoClass: player.stock.measurement?.isoClass,
      collisions: player.stock.collisions,
      stockBytes: player.stock.maxBytes,
      bufferedSamples: player.stock.stream.peakFrames,
      gashWindows: player.stock.stream.passes
    }));
  }

  /** The moving-table mill machines its single-tool bearing block in the shared backend. */
  public static function checkBenchMill(_root:String, dt:Float = 0.01):Void {
    final generated = BenchMillSceneFixture.loadBench();
    final definition = generated.assemblyDefinition;
    if (definition == null) throw "Mill project has no assembly definition";
    final model = AssemblySimulationBridge.toRobotModel(definition, generated.physical).model;
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    var driverRate = 0.0;
    for (actuator in model.actuators) driverRate = Math.max(driverRate, actuator.positionLoopRate);
    check(driverRate == 4000, "mill driver loop rate survives project generation");
    check(blueprint.fastestPositionLoopRate() == 4000,
      "the mill explicitly models its axis servo loops at the authored driver sample rate");
    final servoInterval = Math.min(blueprint.servoStabilityInterval(false), blueprint.servoStabilityInterval(true));
    check(Math.isFinite(servoInterval) && servoInterval > 0.0,
      "the mill derives a finite integration interval from its modeled holds");
    for (actuator in model.actuators) {
      if (actuator.servoBandwidthHz > 0.0) {
        final hold = materia.robot.model.MotorHold.of(model, actuator);
        if (hold == null) throw "Declared mill servo gain model produced no hold";
        check(actuator.servoBandwidthHz == 30.0 && actuator.servoDampingRatio == 1.0,
          "the mill declares the 30 Hz critically damped gain policy");
        println('mill hold ${actuator.id}: bandwidth ${actuator.servoBandwidthHz} Hz, shaft inertia ${hold.inertia}, tuning inertia ${hold.tuningInertia}, '
          + 'stiffness ${hold.stiffness}, damping ${hold.damping}, interval ${hold.interval()} s');
      }
    }
    checkMillBrake(model);
    final job = ProcessJobDecoder.cncJob(generated);
    if (job == null) throw "Mill project has no CNC job";
    final axisNames = job.axes;
    final axes = [for (joint in model.joints) if (axisNames.contains('${joint.id}')) joint];
    check([for (joint in axes) '${joint.id}'].join(",") == "y,x,z", "mill has three mechanical axes");
    final processOwned = blueprint.processJoints();
    final processNames =
      [for (index in 0...model.joints.length) if (processOwned[index]) '${model.joints[index].id}'];
    std.Comparison.sort(processNames);
    check(processNames.join(",") == "spindle-motor-turn,spindle-turn",
      "the spindle motor and belt-coupled cartridge both reject controller position targets");
    final limits:Array<String> = [];
    for (joint in axes) {
      var rate = model.coupledLimits(joint.id, SteadyLoads());
      final rapid = rate.requireVelocity();
      rate = model.coupledLimits(joint.id, SteadyLoads(), false, rapid);
      final acceleration = rate.requireAcceleration();
      check(rapid >= 8.0 / 60, 'mill ${joint.id} rapid reaches 8 m/min, got $rapid');
      limits.push('${joint.id}: ${Math.fround(rapid * 6000) / 100} m/min, ${acceleration.roundTo(2)} m/s²');
    }
    println('bench mill derived limits: ${limits.join("; ")}');
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    session.openGeneratedScene(generated.objects, {
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions,
      mobile: generated.mobileBase,
      work: generated.missions,
      tools: generated.robotTools,
      sensors: generated.robotSensors,
      machine: generated.machineMotion,
      model: generated.assemblyModel,
      cellControllers: generated.controllers,
      cellSignals: generated.signals
    });
    _ = SessionContributors(session).attachCapability(CncJobCapability.KIND, CncJobCapability(job));
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    simulation.setTimestep(dt);
    try {
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        "mill builds: " + simulation.error);
      final player = CncSessionProvider.player(simulation);
      if (player == null) throw "Mill has no CNC player";
      simulation.step(); // Compile and initialise before counting steady runtime allocations, as on the router.
      final allocated = std.memory.Collector.allocatedBytes().toFloat();
      var ticks = 0;
      while (player.passes == 0 && Present.of(simulation.activeSession()).simulationTime() < 600 && ticks++ < 1000000) {
        simulation.step();
        final failure = CncSessionProvider.failure(simulation);
        if (failure != null) {
          final observed = simulation.snapshot().robots()[0];
          throw 'Mill CNC fault at ${Present.of(simulation.activeSession()).simulationTime()} s: $failure; joints '
            + [for (i in 0...model.joints.length) '${model.joints[i].id}=${observed.positions.get(i)}'].join(", ");
        }
      }
      final bytes = (std.memory.Collector.allocatedBytes().toFloat() - allocated) / ticks;
      final finishedState = simulation.snapshot().robots()[0];
      check(player.passes == 1,
        'mill completes one pass at ${Present.of(simulation.activeSession()).simulationTime()} s; velocities '
        + [for (i in 0
        ...model.joints.length) '${model.joints[i].id}=${finishedState.velocities.get(i)}'].join(", ") + "; sensors "
        + [for (sensor in finishedState.sensors.toArray()) '${sensor.sensorId}=${sensor.values.toArray()}'].join(", "));
      final stock = CncSessionProvider.stock(simulation);
      if (stock == null) throw "Mill has no stock";
      final removal = (Math.PI * (121 * 7 + 2 * 25 * 5) + (144 - (4 - Math.PI) * 12.25) * 3) / 1e9;
      final deviation = stock.deviation();
      check(player.atSpeedSensorId != null, "mill waits for physical spindle readiness feedback");
      check(player.axisTrackingPeak.length == 3, "mill reports all three tracking errors");
      for (error in player.axisTrackingPeak) {
        check(Math.isFinite(error) && error < 0.00015,
          "mill servo peak tracking stays below 0.15 mm through the complete job");
      }
      println('bench mill tracking at ${dt*1000} ms (axis order x,y,z), peak mm: '
        + [for (error in player.axisTrackingPeak) error * 1000].join(", "));
      println('bench mill measurement: ${Present.of(simulation.activeSession()).simulationTime()} s, ${stock.removed * 1e9}/${removal * 1e9} mm³, '
        + 'leftover ${deviation.leftover * 1e9}, gouge ${deviation.gouge * 1e9}, rapid ${stock.rapidContacts}, collisions ${stock.collisions}, '
        + '${player.planChecks().plans} plans, $ticks ticks, $bytes bytes/tick');
      check(Math.abs(stock.removed - removal) < removal * 0.02, "mill removal matches the bearing block closed form");
      check(deviation.leftover < removal * 0.02, 'mill leaves only slivers: ${deviation.leftover}');
      final physicalGouge = StockCutEvidence.physicalDepth(player, stock);
      println("bench mill physical gouge: " + materia.project.CanonicalJson.write(physicalGouge));
      final trace = std.process.Environment.variable("MATERIA_TEST_STOCK_TRACE");
      if (trace != null) {
        final captured = stock.stock.snapshot();
        StockCutEvidence.write(player,
          stock,
          job.stocks[0],
          captured.history,
          [materia.project.CanonicalJson.toJsonValue({
            phase: "finished",
            moves: captured.history.length,
            deviation: deviation,
            physicalGouge: physicalGouge
          })],
          trace + "/bench-mill.json");
        captured.dispose();
      }
      check(physicalGouge.maximumDepth <= GougeDepthEvidence.MAXIMUM_DEPTH,
        'mill maximum gouge depth ${physicalGouge.maximumDepth * 1000} mm <= 0.01 mm against CAD');
      // Raw missing-target volume counts even sub-tolerance offsets over large pocket surfaces.
      // Use the same area-times-stated-tolerance budget as the homed router; report raw gouge separately.
      // Bearing pocket R11 x 7, two R5 x 5 pockets, and a 12 mm rounded square (R3.5) x 3.
      final floorArea = (Math.PI * (121 + 2 * 25) + 144 - (4 - Math.PI) * 12.25) * 1e-6;
      final wallArea = (2 * Math.PI * (11 * 7 + 2 * 5 * 5) + (20 + 7 * Math.PI) * 3) * 1e-6;
      final gougeBudget = (floorArea + wallArea) * MachiningStock.TOLERANCE;
      check(deviation.gouge < gougeBudget + 1e-9,
        'mill missing-target volume ${deviation.gouge} exceeds its surface-tolerance budget $gougeBudget');
      check(stock.rapidContacts == 0 && stock.collisions == 0,
        'mill rapids and holder clear stock: ${stock.rapidContacts}, ${stock.collisions}');
      final checks = player.planChecks();
      final modeledLoopRate = blueprint.fastestPositionLoopRate();
      final stableInterval = Math.min(blueprint.servoStabilityInterval(false),
        blueprint.servoStabilityInterval(true));
      println('mill drive findings: ${checks.count(PlanDiagnosticKind.ServoPeakTorque)} peak torque, '
        + '${checks.count(PlanDiagnosticKind.ServoRatedTorque)} rated RMS torque; physics interval required by the drive: '
        + '${Math.min(modeledLoopRate == null ? Math.POSITIVE_INFINITY : 1.0 / modeledLoopRate, stableInterval)} s');
      check(checks.count(PlanDiagnosticKind.StepperStall) == 0, "mill drives never stall");
      check(checks.count(PlanDiagnosticKind.Accuracy) == 0, "mill drive compliance stays within tolerance");
      println('bench mill bearing block: ${Present.of(simulation.activeSession()).simulationTime().roundTo(1)} s, '
        + '${Math.fround(stock.removed * 1e10) / 10}/${Math.fround(removal * 1e10) / 10} mm³ removed, '
        + '${Math.fround(deviation.leftover * 1e10) / 10} mm³ leftover, ${Math.fround(deviation.gouge * 1e10) / 10} mm³ gouge; '
        + '${checks.plans} plans, ${checks.flagged} flagged; ${Math.fround(bytes / 100) / 10} KB/tick');
      simulation.dispose();
      session.dispose();
      check(bytes < 80000, 'mill allocates below 80 KB/tick, got $bytes');
    } catch (error:Exception) {
      simulation.dispose();
      session.dispose();
      throw error;
    }
  }

  /**
   * The drill-tap mill runs Op 1 of the reference housing on its bar, indexing the 4th axis with the program's A words
   * (DRILL_TAP_PLAN.md DT9): the cut matches the in-process part, nothing touches stock at rapid or with its holder, and
   * the simulated time is the operation's cycle on the machine's drives.
   */
  public static function checkDrillTap(_root:String, dt:Float = 0.01):Void {
    final generated = BenchMillSceneFixture.loadDrillTap();
    final job = ProcessJobDecoder.cncJob(generated);
    if (job == null) throw "Drill-tap project has no CNC job";
    check(job.rotaryAxis == "fourthAxis/A", "drill-tap job indexes the 4th axis");
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    session.openGeneratedScene(generated.objects, {
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions,
      mobile: generated.mobileBase,
      work: generated.missions,
      tools: generated.robotTools,
      sensors: generated.robotSensors,
      machine: generated.machineMotion,
      model: generated.assemblyModel,
      cellControllers: generated.controllers,
      cellSignals: generated.signals
    });
    _ = SessionContributors(session).attachCapability(CncJobCapability.KIND, CncJobCapability(job));
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    simulation.setTimestep(dt);
    defer {
      simulation.dispose();
      session.dispose();
    }
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "drill-tap mill builds: " + simulation.error);
    final player = CncSessionProvider.player(simulation);
    if (player == null) throw "Drill-tap mill has no CNC player";
    var ticks = 0;
    final started = std.time.Clock.unixTime();
    // A backstop against a hang only: a stalled axis faults after its in-position timeout.
    while (player.passes == 0 && Present.of(simulation.activeSession()).simulationTime() < 3600
      && ticks++ < 10000000) {
      simulation.step();
      final failure = CncSessionProvider.failure(simulation);
      if (failure != null)
        throw 'Drill-tap CNC fault at ${Present.of(simulation.activeSession()).simulationTime()} s: $failure';
    }
    check(player.passes == 1,
      'drill-tap Op 1 completes, at ${Present.of(simulation.activeSession()).simulationTime()} s: line ${player.currentLine}, '
      + 'started ${player.hasStarted()}, held ${player.held()}, session ${@:privateAccess player.motion.sessionState()}, '
      + 'failure ${player.failure}${player.statusDetail()}');
    final stock = CncSessionProvider.stock(simulation);
    if (stock == null) throw "Drill-tap mill has no stock";
    final deviation = stock.deviation();
    final checks = player.planChecks();
    println('drill-tap Op 1: ${Present.of(simulation.activeSession()).simulationTime().roundTo(1)} s on the drives, '
      + '${Math.fround(stock.removed * 1e7) / 10} cm³ removed, leftover ${Math.fround(deviation.leftover * 1e7) / 10} cm³, '
      + 'gouge ${Math.fround(deviation.gouge * 1e10) / 10} mm³, rapid ${stock.rapidContacts}, holders ${stock.collisions}; '
      + '${checks.plans} plans, ${checks.flagged} flagged; ${Math.round(std.time.Clock.unixTime() - started)} s wall');
    check(stock.rapidContacts == 0 && stock.collisions == 0,
      'drill-tap rapids and holders clear the stock: ${stock.rapidContacts}, ${stock.collisions}');
    // As for the other mills: the machined surface swept through the stated tolerance bounds the missing volume.
    final gougeBudget = stock.targetArea * MachiningStock.TOLERANCE;
    check(deviation.gouge < gougeBudget,
      'drill-tap stays within its machining tolerance: gouge ${deviation.gouge * 1e9} mm³, '
      + 'budget ${gougeBudget * 1e9} mm³ over ${Math.round(stock.targetArea * 1e6)} mm²');
  }

  public static function checkVisePoses(_root:String):Void {
    final generated = BenchMillSceneFixture.loadEnclosed();
    final definition = requiredAssemblyDefinition(generated.assemblyDefinition);
    final state = AssemblyState(definition, generated.assemblyState);
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      session.dispose();
    }
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "vise pose fixture builds: " + simulation.error);
    checkJawOccurrencePoses(session, simulation, definition, state, "mill/vise");
    final fixedVisual =
      [for (part in simulation.assemblyParts) if (part.id == ProjectSceneId.of("mill/vise/fixedJaw")) part][0];
    final movingVisual =
      [for (part in simulation.assemblyParts) if (part.id == ProjectSceneId.of("mill/vise/movingJaw")) part][0];
    var peak = 0.0;
    for (_ in 0...1000) {
      simulation.step();
      final fixed = AssemblyRobot.compose(Present.of(simulation.simulation).linkPose(fixedVisual.robotIndex,
        fixedVisual.linkIndex),
        fixedVisual.offset);
      final moving = AssemblyRobot.compose(Present.of(simulation.simulation).linkPose(movingVisual.robotIndex,
        movingVisual.linkIndex),
        movingVisual.offset);
      peak = Math.max(peak,
        Math.max(Math.abs(moving.position[0] - fixed.position[0]),
        Math.abs(moving.position[2] - fixed.position[2])));
    }
    println('vise jaws: peak transverse separation ${peak * 1000} mm over 1000 ticks');
    check(peak < 0.0001, "both jaw occurrences follow the mill slides within 0.1 mm");
  }

  /** The enclosure's pressure-clamped vise holds the bearing-block job. */
  public static function checkEnclosedMillProject(_root:String):Void {
    final generated = BenchMillSceneFixture.loadEnclosed();
    check(generated.projectVariant == "enclosed", "enclosed bench mill loads from its own project");
    check(generated.controllers != null
      && generated.controllers.length == 1 && generated.controllers[0].id == "cncController",
      "enclosed mill exports its wired CNC controller");
    final definition = requiredAssemblyDefinition(generated.assemblyDefinition);
    final model = AssemblySimulationBridge.toRobotModel(definition, generated.physical).model;
    var doorActuator:Null<Actuator> = null;
    for (actuator in model.actuators) {
      if (actuator.id == "door-cylinder") doorActuator = actuator;
    }
    final doorEffort:Float = doorActuator == null || doorActuator.maxEffort == null ? 0.0 : doorActuator.maxEffort;
    check(Math.abs(doorEffort - 294.524311274) < 0.01,
      'assembly bridge keeps the 25 mm door cylinder force in newtons, got $doorEffort');
    var viseActuator:Null<Actuator> = null;
    for (actuator in model.actuators) {
      if (actuator.id == "vise-cylinder") viseActuator = actuator;
    }
    final viseEffort:Float = viseActuator == null || viseActuator.maxEffort == null ? 0.0 : viseActuator.maxEffort;
    check(Math.abs(viseEffort - 482.54863159) < 0.01,
      'assembly bridge keeps the 32 mm vise cylinder force in newtons, got $viseEffort');
    // The telescopic way covers' segments slide too; they follow the axes and are not counted.
    final prismatic = [for (joint in model.joints) if (joint.type == JointType.Prismatic
      && !'${joint.id}'.contains("/cover")) '${joint.id}'];
    check(prismatic.length == 5, "enclosed project retains three mill axes, door and jaw: " + prismatic.join(", "));
    final cncJob = ProcessJobDecoder.cncJob(generated);
    check(cncJob != null && cncJob.mission != null && cncJob.mission.id == "bearing-block" && !cncJob.loop,
      "enclosed mill exports a named, finite bearing-block mission");
    final state = AssemblyState(definition);
    final opening = state.worldConnector("chipTray", "doorOpening");
    final datum = state.worldConnector("mill/vise/body", "datum");
    check(opening.y < datum.y && opening.z < datum.z, "door opening and vise datum survive project generation");
    if (doorActuator == null || viseActuator == null) throw "Enclosed mill lost its pneumatic drives";
    checkPneumaticDynamics(model, doorActuator, viseActuator);
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    session.openGeneratedScene(generated.objects, {
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions,
      mobile: generated.mobileBase,
      work: generated.missions,
      tools: generated.robotTools,
      sensors: generated.robotSensors,
      machine: generated.machineMotion,
      model: generated.assemblyModel,
      cellControllers: generated.controllers,
      cellSignals: generated.signals
    });
    if (cncJob != null)
      _ = SessionContributors(session).attachCapability(CncJobCapability.KIND, CncJobCapability(cncJob));
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    {
      defer {
        simulation.dispose();
        session.dispose();
      }
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        "enclosed mill builds: " + simulation.error);
      final player = CncSessionProvider.player(simulation);
      if (player == null) throw "Enclosed mill lost its CNC player";
      var ticks = 0;
      while (player.passes == 0 && Present.of(simulation.activeSession()).simulationTime() < 600 && ticks++ < 1000000) {
        simulation.step();
        final failure = CncSessionProvider.failure(simulation);
        if (failure
          != null) {
          throw 'Enclosed mill CNC fault at ${Present.of(simulation.activeSession()).simulationTime()} s: $failure';
        }
      }
      check(player.passes == 1, "enclosed mill completes one bearing-block pass");
      final stock = CncSessionProvider.stock(simulation);
      if (stock == null) throw "Enclosed mill lost its machining stock";
      final removal = (Math.PI * (121 * 7 + 2 * 25 * 5) + (144 - (4 - Math.PI) * 12.25) * 3) / 1e9;
      check(Math.abs(stock.removed - removal) < removal * 0.02 && stock.rapidContacts == 0 && stock.collisions == 0,
        "enclosed mill cuts the bearing block without rapid or holder contact");
      println('enclosed mill bearing block: ${Present.of(simulation.activeSession()).simulationTime()} s, ${stock.removed * 1e9} mm³ removed');
    }
    println('enclosed mill project: ${generated.objects.length} objects, five mechanical slides');
    checkSingleCabinetMotion(generated, null);
  }

  static function checkSingleCabinetMotion(generated:MachineScene, manifest:Null<String>):Void {
    final definition = requiredAssemblyDefinition(generated.assemblyDefinition);
    final model = AssemblySimulationBridge.toRobotModel(definition, generated.physical).model;
    check(generated.controllers != null && generated.controllers.length == 1,
      "the enclosed mill is a single-cabinet assembly");
    final identity = "assembly:" + definition.id;
    final relations = [for (term in model.couplings) if (term.leader == "mill/x"
      && term.follower == "mill/screwX-turn") term];
    check(relations.length == 1, "saved mill tracks use the exported screw relation");
    final relation = relations[0];
    ProcessJobDecoder.setCncJob(generated, null);
    generated.robotMotions = [
      RobotMotionTrack(identity,
        0,
        false,
        [{time: 0.0, position: 0.0}, {time: 0.5, position: 10.0}],
        "mill/screwX-turn"),
      RobotMotionTrack(identity,
        0,
        false,
        [
          {time: 0.0, position: -relation.offset / relation.ratio},
          {time: 0.5, position: (10.0 - relation.offset) / relation.ratio}
        ],
        "mill/x")
    ];
    final trackedSession = ProjectDocumentSession(false);
    trackedSession.openGeneratedProject(generated, manifest);
    final tracked = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    tracked.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      tracked.dispose();
      trackedSession.dispose();
    }
    check(tracked.rebuild(SensorConfiguration.of(trackedSession), trackedSession.scene,
      Present.of(trackedSession.extensions.get(SimulationHostServices.PROJECT))),
      "single-cabinet saved motion retains its robot id: " + tracked.error);
    check(tracked.simulatedRobotIds().join(",") == identity,
      "adding one cabinet preserves the assembly robot identity");
    final robot = tracked.world.robot(identity);
    if (robot == null) throw "Tracked single-cabinet robot is missing";
    final motor = robot.description().joints.indexOf("mill/screwX-turn");
    final axis = robot.description().joints.indexOf("mill/x");
    if (motor < 0 || axis < 0) throw "Tracked mill has no X motor and slide";
    final start = robot.snapshot().positions.get(axis);
    for (_ in 0...100) tracked.step();
    check(Math.abs(robot.snapshot().positions.get(motor) - 10.0) < 0.01
      && Math.abs(robot.snapshot().positions.get(axis) - start) > 0.001,
      "a motion track with the original assembly robot id drives its motor and coupled slide");
  }

  /** Run the assembled cylinders' real pressure and flow limits in MuJoCo. */
  static function checkPneumaticDynamics(model:RobotModel,
      doorActuator:Actuator,
      viseActuator:Actuator):Void {
    final doorMotor = doorActuator.drive;
    final viseMotor = viseActuator.drive;
    final doorDrive = doorMotor?.pneumatic();
    final viseDrive = viseMotor?.pneumatic();
    if (doorDrive == null
      || viseDrive == null) {
      throw "Enclosed mill needs typed double-solenoid door and vise cylinder drives";
    }
    final doorChannelB = doorDrive.channelB;
    if (doorChannelB == null) throw "Enclosed mill door needs a second valve coil";
    final fixture = RobotModel("enclosed mill pneumatic stroke");
    // This pressure/flow fixture has no collision geometry. Default fallback
    // boxes would put its independent door and vise sliders inside each other.
    fixture.collisionApproximation = materia.robot.model.CollisionApproximation.None;
    final base = fixture.addLink(Link("base"));
    final doorLink = fixture.addLink(Link("door"));
    final viseLink = fixture.addLink(Link("vise jaw"));
    final doorJointId = switch doorActuator.transmission {
      case SimpleTransmission(id, _, _):
        id;
    };
    final viseJointId = switch viseActuator.transmission {
      case SimpleTransmission(id, _, _):
        id;
    };
    var doorCompliance = 0.0;
    var viseCompliance = 0.0;
    for (joint in model.joints) {
      if (joint.id == doorJointId) doorCompliance = joint.limits.overtravel;
      if (joint.id == viseJointId) viseCompliance = joint.limits.overtravel;
    }
    check(doorCompliance > 0.0 && viseCompliance > 0.0, "pneumatic end cushion compression comes from cylinder parts");
    final doorJoint = fixture.addJoint(Joint("door", JointType.Prismatic, base, doorLink, doorJointId));
    doorJoint.axis = [0.0, 1.0, 0.0];
    doorJoint.limits = doorDrive.extendSign > 0.0 ? JointLimits(0.0, doorDrive.stroke) : JointLimits(
      -doorDrive.stroke,
      0.0);
    doorJoint.limits.overtravel = doorCompliance;
    doorJoint.limitTimeConstant = doorDrive.limitTimeConstant(doorLink.mass, doorCompliance);
    doorJoint.limitDampingRatio = 1.0;
    final viseJoint = fixture.addJoint(Joint("vise jaw", JointType.Prismatic, base, viseLink, viseJointId));
    viseJoint.axis = [1.0, 0.0, 0.0];
    // The preset blank stops the jaw before the cylinder's full empty stroke.
    final gripTravel = materia.machine.milling.PneumaticVise().grippedPosition * 0.001;
    viseJoint.limits = viseDrive.extendSign > 0.0 ? JointLimits(0.0,
      gripTravel) : JointLimits(-gripTravel, 0.0);
    viseJoint.limits.overtravel = viseCompliance;
    viseJoint.limitTimeConstant = viseDrive.limitTimeConstant(viseLink.mass, viseCompliance);
    viseJoint.limitDampingRatio = 1.0;
    fixture.addActuator(doorActuator);
    fixture.addActuator(viseActuator);
    final clampSwitch = [for (sensor in model.sensors) if (sensor.id == "vise-clamped") sensor];
    // The assembly bridge centres joint coordinates at the placed jaw (the
    // seated blank). Its switch must be true there and false at empty closure.
    final emptyTravel = viseDrive.stroke - gripTravel;
    check(clampSwitch.length == 1 && clampSwitch[0].windowLower < 0.0
      && 0.0 < clampSwitch[0].windowUpper && clampSwitch[0].windowUpper < emptyTravel,
      "clamped switch sees the seated blank and excludes the empty full stroke");
    final fixtureSwitch = materia.robot.model.Sensor(clampSwitch[0].name,
      clampSwitch[0].kind,
      clampSwitch[0].updateRate,
      clampSwitch[0].id) {
        joint = clampSwitch[0].joint,
        windowLower = clampSwitch[0].windowLower + gripTravel,
        windowUpper = clampSwitch[0].windowUpper + gripTravel,
        hysteresis = clampSwitch[0].hysteresis
      };
    fixture.addSensor(fixtureSwitch);
    final blueprint = RobotRuntimeCompiler.compile(fixture, materia.robot.profile.RobotProfile());
    final expectedDoorSeconds = doorDrive.stroke * 0.98 / doorDrive.ratedSpeed;
    final expectedDoorCloseSeconds = expectedDoorSeconds * doorDrive.extensionForce() / doorDrive.retractionForce();
    // MT10 widened the door. Derive both coil windows from this cylinder's
    // stroke and flow instead of reversing the older door at a fixed 1.6 s.
    final reverseTick = Math.ceil(1.15 * doorDrive.stroke / doorDrive.ratedSpeed / 0.01) + 2;
    final finalTick = reverseTick + Math.ceil(1.15 * expectedDoorCloseSeconds / 0.01) + 10;
    // Start with one 10 ms fixture step. addRobot derives the cylinder cushion's stability
    // interval from its pressure, mass and overtravel; this check has no servo-loop dependency.
    final physical = SimulationHarness(0.01, 1, SimulationSpace.MUJOCO);
    defer physical.dispose();
    final runtime = physical.simulation.addRobot(blueprint);
    final stroke = TrajectorySegment(Int64.ofInt(0),
      Int64.fromFloat(finalTick * 10000000.0),
      [[0.0, 0.0], [0.0, 0.0]]);
    final events = [
      ProcessTimedEvent(Int64.ofInt(10000000), doorDrive.channelA, ProcessEventValue.Digital(true)),
      ProcessTimedEvent(Int64.fromFloat(reverseTick * 10000000.0),
        doorDrive.channelA,
        ProcessEventValue.Digital(false)),
      ProcessTimedEvent(Int64.fromFloat(reverseTick * 10000000.0), doorChannelB, ProcessEventValue.Digital(true))
    ];
    runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(1202), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: [0.0, 0.0],
        velocity: [0.0, 0.0],
        acceleration: [0.0, 0.0]
      }, [stroke], {
        endsAtRest: true,
        events: events
      }),
      1);
    var doorOpenStart = -1;
    var doorOpenReached = -1;
    var doorCloseStart = -1;
    var doorCloseReached = -1;
    var viseClampEffort = 0.0;
    // MT14 C3: the controller energizes the vise coil before the first tick, so the valve is open over that
    // whole physics interval: the clamp is timed from t = 0 to the interpolated 98% crossing. A coil read back
    // after its tick, or an event's owner time stamp, lags the interval the physics moved the jaw in.
    var viseCrossing = -1.0;
    var lastVisePosition = 0.0;
    var lastDoorPosition = 0.0;
    var peakDoorPosition = 0.0;
    var peakDoorEffort = 0.0;
    for (tick in 1...finalTick + 1) {
      if (tick == 1) runtime.writeDigitalOutput(viseDrive.channelA, true);
      physical.step(Int64.fromFloat(tick * 10000000.0));
      final snapshot = runtime.snapshot();
      if (snapshot.safety != RobotKitRuntimeConstants.RK_SAFETY_READY
        && snapshot.safety != RobotKitRuntimeConstants.RK_SAFETY_STOPPING) {
        throw 'Pneumatic runtime fault at tick $tick: safety=${snapshot.safety}, fault=${snapshot.faultCode}, q=${snapshot.q.get(0)},${snapshot.q.get(1)}, effort=${snapshot.effort.get(0)},${snapshot.effort.get(1)}';
      }
      final doorPosition = snapshot.q.get(0) * doorDrive.extendSign;
      final visePosition = snapshot.q.get(1) * viseDrive.extendSign;
      final threshold = gripTravel * 0.98;
      if (viseCrossing < 0 && visePosition >= threshold && lastVisePosition < threshold) {
        viseCrossing = (tick - 1 + (threshold - lastVisePosition) / (visePosition - lastVisePosition)) * 0.01;
        viseClampEffort = Math.abs(snapshot.effort.get(1));
      }
      lastVisePosition = visePosition;
      lastDoorPosition = doorPosition;
      peakDoorPosition = Math.max(peakDoorPosition, doorPosition);
      peakDoorEffort = Math.max(peakDoorEffort, Math.abs(snapshot.effort.get(0)));
      final doorA = switch runtime.channelValue(doorDrive.channelA) {
        case Digital(value):
          value;
        case _:
          false;
      };
      final doorB = switch runtime.channelValue(doorChannelB) {
        case Digital(value):
          value;
        case _:
          false;
      };
      if (doorOpenStart < 0 && doorA) doorOpenStart = tick;
      if (doorOpenStart >= 0
        && doorOpenReached < 0 && doorPosition >= doorDrive.stroke * 0.98) {
        doorOpenReached = tick;
      }
      if (doorCloseStart < 0 && doorB) doorCloseStart = tick;
      if (doorCloseStart >= 0
        && doorCloseReached < 0 && doorPosition <= doorDrive.stroke * 0.02) {
        doorCloseReached = tick;
      }
    }
    final doorOpenSeconds = (doorOpenReached - doorOpenStart) * 0.01;
    final doorCloseSeconds = (doorCloseReached - doorCloseStart) * 0.01;
    final viseClampSeconds = viseCrossing;
    final expectedViseSeconds = gripTravel * 0.98 / viseDrive.ratedSpeed;
    check(doorOpenStart > 0
      && doorOpenReached > doorOpenStart && Math.abs(doorOpenSeconds / expectedDoorSeconds - 1.0) <= 0.1,
      'MuJoCo door extension takes stroke / rated speed within 10%, measured $doorOpenSeconds s; start=$doorOpenStart reached=$doorOpenReached position=$lastDoorPosition peak=$peakDoorPosition effort=$peakDoorEffort stroke=${doorDrive.stroke} speed=${doorDrive.ratedSpeed} sign=${doorDrive.extendSign} drives=${blueprint.cylinderDrives.length}, trajectory=${runtime.snapshot().trajectoryTimeNs}, active=${runtime.snapshot().trajectoryActive}, safety=${runtime.snapshot().safety}');
    check(doorCloseStart > 0
      && doorCloseReached > doorCloseStart && Math.abs(doorCloseSeconds / expectedDoorCloseSeconds - 1.0) <= 0.1,
      'MuJoCo door retraction takes stroke / rated speed within 10%, measured $doorCloseSeconds s');
    check(viseCrossing > 0 && Math.abs(viseClampSeconds / expectedViseSeconds - 1.0) <= 0.05,
      'MuJoCo seated-blank clamp takes grip travel / rated speed within 5%, measured $viseClampSeconds s against $expectedViseSeconds s');
    check(Math.abs(viseClampEffort - viseDrive.extensionForce()) <= viseDrive.extensionForce() * 0.05,
      'MuJoCo vise joint reports clamp force within 5% of p·A, measured $viseClampEffort N');
    final clampFrames = [for (frame in runtime.snapshot().sensors.toArray()) if (frame.sensorId
      == clampSwitch[0].id) frame];
    check(clampFrames.length == 1 && clampFrames[0].values.get(0) == 1.0,
      "clamped switch closes against the seated-blank stop");
    println('pneumatic mill: door open $doorOpenSeconds s, close $doorCloseSeconds s, '
      + 'vise clamp against seated blank $viseClampSeconds s at $viseClampEffort N');
  }

  /** Test deployment wiring is explicit; no physical bench pins are inferred here. */
  static function routerDeviceBinding(model:RobotModel, stepTickHz:Int):DeviceBinding {
    final inputs:Array<materia.robot.device.DeviceInput> = [];
    for (contact in model.switches) {
      final matches:Array<Actuator> = [];
      for (actuator in model.actuators) {
        switch actuator.transmission {
          case SimpleTransmission(shaft, _, _):
            if (shaft == contact.driveJoint) matches.push(actuator);
        }
      }
      check(matches.length == 1, "Router switch has exactly one physical motor side: " + contact.id);
      inputs.push(materia.robot.device.DeviceInput(inputs.length, contact.id, matches[0].id, false));
    }
    final channels = DeviceLayout.forActuators(model).channels;
    return DeviceBinding.bind(model, DeviceLayout(channels, inputs), stepTickHz);
  }

  /** Physical screw router homes using RKD6 switch captures, never host switch synthesis. */
  public static function checkVirtualRouterHoming(_root:String):Void {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CncRouterPreviewFixture.router());
    final definition:AssemblyDefinition = Present.of(generated.assemblyDefinition);
    final model = AssemblySimulationBridge.toRobotModel(definition, generated.physical).model;
    final homes = [for (contact in model.switches) if (contact.role == "home") contact];
    check(homes.length == 4, "Physical router declares X, Z and two independent Y home switches");
    final binding = routerDeviceBinding(model, 40000);
    final axes = [for (joint in binding.model.joints) if (joint.type == JointType.Prismatic) {
      final limits = binding.model.coupledLimits(joint.id, SteadyLoads());
      materia.motion.axis.MotionAxisBlueprint(joint.id,
        [joint.id],
        joint.limits.lower,
        joint.limits.upper,
        limits.requireVelocity(),
        limits.requireAcceleration(),
        {homePosition: joint.id == "z" ? joint.limits.upper : joint.limits.lower});
    }];
    final blueprint = materia.motion.robot.MotionSystemBlueprint.fromRobotModel(binding.model, axes);
    final options = materia.robot.runtime.VirtualDeviceOptions();
    // Four motors' short home ramps require more than the default 921600-baud link.
    // This is the virtual deployment's rate, not a verified bench UART assignment.
    options.baud = 2000000;
    options.actuators = binding.virtualActuators();
    options.inputs = binding.virtualInputs();
    final harness = SimulationHarness(0.01);
    defer harness.dispose();
    final runtime = harness.simulation.addRobot(blueprint.runtime, null, options);
    for (_ in 0...30) harness.step();
    final robot = materia.robot.simulation.SimulatedRobot("virtual-router",
      runtime,
      binding.model.name,
      [for (link in binding.model.links) link.name],
      [for (joint in binding.model.joints) joint.name]);
    final sides = materia.robot.device.DeviceHomingSides.install(runtime, blueprint.runtime, binding, 0.01);
    final motion = materia.motion.robot.MotionSystem(robot, blueprint);
    motion.configureRuntimeHoming(runtime, () -> {}, sides);
    motion.home();
    var ticks = 0;
    while (motion.homingStatus() != "Complete" && ticks++ < 60000) {
      harness.step();
      motion.update(0.01);
    }
    check(motion.homingStatus() == "Complete", "Router homes through virtual RKD6: " + motion.homingStatus());
    final snapshot = runtime.snapshot();
    for (index in 0...binding.model.joints.length) {
      if (binding.model.joints[index].type == JointType.Prismatic) {
        check(runtime.isReferenced(index), "Device-homed router axis is referenced");
        check(Math.abs(snapshot.q.get(index) - (binding.model.joints[index].id
          == "z" ? binding.model.joints[index].limits.upper : binding.model.joints[index].limits.lower)) < 0.00005,
          "Device-homed router returns to its reference within 50 micrometres");
      }
    }
  }

  /** Full-sheet source project loads, holds on MuJoCo and homes XYZ in Z/X/Y order. */
  public static function checkSheetRouter(_root:String):Void {
    final generated = SheetRouterSceneFixture.loadRouter();
    final definition = requiredAssemblyDefinition(generated.assemblyDefinition);
    final model = AssemblySimulationBridge.toRobotModel(definition, generated.physical, generated.assemblyState).model;
    check(model.validate().length == 0, "Sheet router source produces a valid physical model");
    final axes:Array<materia.motion.axis.MotionAxisBlueprint> = [];
    for (id in ["z", "x", "y"]) {
      for (joint in model.joints) {
        if (joint.id == id) {
          final limits = model.coupledLimits(id, SteadyLoads());
          axes.push(materia.motion.axis.MotionAxisBlueprint(id,
            [id],
            joint.limits.lower,
            joint.limits.upper,
            Math.min(0.1, limits.requireVelocity()),
            Math.min(0.5, limits.requireAcceleration()),
            {homePosition: joint.limits.lower}));
        }
      }
    }
    check(axes.length == 3, "Sheet router selects three machining leaders");
    final blueprint = materia.motion.robot.MotionSystemBlueprint.fromRobotModel(model, axes);
    // Assumed commissioning policy: square the loaded Y at 0.05 mm/s on its final pass.
    blueprint.homingCaptureSpeedLimits.set("y", 0.00005);
    final harness = SimulationHarness(0.01, 1, SimulationSpace.MUJOCO);
    defer harness.dispose();
    final runtime = harness.simulation.addRobot(blueprint.runtime);
    final robot = materia.robot.simulation.SimulatedRobot("sheet-router",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    final motion = materia.motion.robot.MotionSystem(robot, blueprint);
    motion.configureRuntimeHoming(runtime, () -> {}, harness.simulation.homingSides(0));
    final before = runtime.snapshot();
    for (tick in 0...100) {
      harness.step();
      final sample = runtime.snapshot();
      check(sample.faultCode == 0,
        "Sheet router hold fault " + sample.faultCode + " at tick " + tick + ", joints "
        + [for (index in 0...model.joints.length) model.joints[index].id + ":" + sample.q.get(index)].join(","));
      motion.update(0.01);
    }
    final held = runtime.snapshot();
    for (index in 0...model.joints.length) {
      final terms = [for (term in model.couplings) if (term.follower == model.joints[index].id) term];
      if (terms.length == 0) continue;
      var expected = 0.0;
      for (term in terms) {
        for (leader in 0...model.joints.length) {
          if (model.joints[leader].id
            == term.leader) {
            expected += term.ratio * held.setpoint.get(leader) + term.offset;
          }
        }
      }
      check(Math.abs(held.setpoint.get(index) - expected) < 1e-6, "Brake startup retains coupled command anchors");
    }
    for (index in 0...model.joints.length) {
      if ((switch model.joints[index].id {
        case "x" | "y" | "z": true;
        default: false;
      })) {
        check(Math.abs(held.q.get(index) - before.q.get(index)) < 0.0002,
          "Sheet router MuJoCo holds " + model.joints[index].id);
      }
    }
    motion.home();
    var ticks = 0;
    while (motion.homingStatus() != "Complete" && ticks++ < 60000) {
      harness.step();
      motion.update(0.01);
      if (ticks % 10000 == 0) {
        final sample = runtime.snapshot();
        println("Sheet router homing " + ticks
          + " " + motion.homingStatus() + " " + [for (index in 0...model.joints.length) model.joints[index].id + ":q="
          + sample.q.get(index) + ",v=" + sample.dq.get(index) + ",held=" + sample.setpoint.get(index)].join("; "));
      }
    }
    check(motion.homingStatus() == "Complete", "Sheet router homes: " + motion.homingStatus());
    for (index in 0...model.joints.length) {
      if ((switch model.joints[index].id {
        case "x" | "y" | "z": true;
        default: false;
      })) {
        check(runtime.isReferenced(index),
          "Sheet router homes " + model.joints[index].id);
      }
    }
    println("Sheet router source load, MuJoCo hold and homing passed");
  }

  public static function checkCncRouter(_root:String, belts:Bool = false):Void {
    final kind = belts ? "belt router" : "screw router";
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CncRouterPreviewFixture.router(belts));
    final definition:AssemblyDefinition = cast(Present.of(generated.assemblyDefinition), AssemblyDefinition);
    final model = AssemblySimulationBridge.toRobotModel(definition, generated.physical).model;
    final axes = [for (joint in model.joints) if (joint.type == JointType.Prismatic) joint];
    check([for (joint in axes) '${joint.id}'].join(",") == "y,x,z", 'the $kind simulates axes y, x and z');
    final leads = [for (coupling in model.couplings) '${coupling.leader}:${Math.round(Math.abs(coupling.ratio))}'];
    std.Comparison.sort(leads);
    if (belts) {
      // Pulley and idler on x, a pair on each Y belt, and the Z screw; 1 / 6.366 mm is 157 rad per metre.
      check(leads.join(",") == "x:157,x:157,y:157,y:157,y:157,y:157,z:3142",
        'belt axes turn by their pulleys, got $leads');
    } else {
      // Four rigid bodies and four lead screws, each screw turning with its coupling on the motor shaft.
      check(model.joints.length == 7 && model.links.length == 8,
        'the router simulates as four rigid bodies, four screws, three axes and four screw joints, got '
        + '${model.links.length} links and ${model.joints.length} joints');
      // A 2 mm lead turns its screw pi radians per millimetre: 3142 per metre.
      check(leads.join(",") == "x:3142,y:3142,y:3142,z:3142", 'each axis turns its screws by their lead, got $leads');
    }
    for (joint in axes) {
      final travel = joint.limits.upper - joint.limits.lower;
      check(Math.abs(travel - ('${joint.id}' == "z" ? 0.08 : 0.3)) < 1e-9,
        '$kind axis ${joint.id} travel is in metres, got $travel');
      check(joint.limits.overtravel > 0, '$kind axis ${joint.id} carries its overtravel');
    }
    final job = ProcessJobDecoder.cncJob(generated);
    final controller = job?.controller;
    if (controller == null) throw "the router names the controller its steppers are wired to";
    // Each axis respects all its installed motor/driver channels and screw limits.
    // Steady loads may tighten those ceilings; deployed integer pulse periods
    // are authoritative, rather than re-quantizing rounded continuous rates.
    final binding = routerDeviceBinding(model, controller.stepTickHz);
    final wired = binding.model;
    final steady = SteadyLoads();
    final derived:Array<String> = [];
    final free:Array<String> = [];
    for (joint in axes) {
      var motorRatio = 0.0;
      var critical = Math.POSITIVE_INFINITY;
      var leadRatio = 0.0;
      for (coupling in model.couplings) {
        if (coupling.leader == joint.id) {
          for (actuator in model.actuators) {
            switch actuator.transmission {
              case SimpleTransmission(target, _, _):
                if (target == coupling.follower) motorRatio = Math.abs(coupling.ratio);
            }
          }
          for (follower in model.joints) {
            if (follower.id == coupling.follower) {
              final mechanical = follower.mechanicalLimits;
              if (mechanical != null && mechanical.velocity != null) {
                critical = Math.min(critical, mechanical.requireVelocity() / Math.abs(coupling.ratio));
                leadRatio = Math.abs(coupling.ratio);
              }
            }
          }
        }
      }
      check(motorRatio > 0, '$kind axis ${joint.id} has a motor');
      var ceiling = critical;
      var channels = 0;
      for (channel in binding.channels) {
        if (wired.joints[channel.jointIndex].id == joint.id) {
          final pulseRate = binding.stepTickHz / (channel.minStepTicks * channel.stepsPerUnit);
          ceiling = Math.min(ceiling, Math.min(channel.maxRate, pulseRate) / Math.abs(channel.ratio));
          channels++;
        }
      }
      check(channels > 0, '$kind axis ${joint.id} has its own deployed pulse channels');
      final limits = wired.coupledLimits(joint.id, steady);
      check(limits.requireVelocity() > 0 && limits.requireVelocity() <= ceiling + 1e-9,
        '$kind axis ${joint.id} respects its motor, controller and screw ceilings: ${limits.requireVelocity()} m/s, ceiling $ceiling');
      check(limits.requireVelocity() <= wired.coupledLimits(joint.id).requireVelocity() + 1e-9,
        '$kind axis ${joint.id} steady loads cannot raise its unloaded speed limit');
      check(limits.requireAcceleration() > 0.5 && limits.requireAcceleration() < 50,
        '$kind axis ${joint.id} accelerates as its motors move it: ${limits.requireAcceleration()} m/s²');
      derived.push('${joint.id} ${Math.fround(limits.requireVelocity() * 1e4) / 10} mm/s, ${limits.requireAcceleration().roundTo(2)} m/s²'
        + (critical < Math.POSITIVE_INFINITY
        ? ' (screw held to ${Math.round(critical * (Math.abs(leadRatio) > 0 ? leadRatio : 1) * 60 / (2 * Math.PI))} rpm)'
        : ''));
      final bare = model.coupledLimits(joint.id);
      free.push('${joint.id} ${Math.fround(bare.requireVelocity() * 1e4) / 10} mm/s, ${bare.requireAcceleration().roundTo(2)} m/s²');
    }
    println('cnc $kind axes with the controller and steady loads: ${derived.join("; ")}');
    println('cnc $kind axes from their motors and screws alone: ${free.join("; ")}');
    check(job != null && job.loop && job.stocks.length == 1 && job.stocks[0] == "stock" && job.spindle == "spindle"
      && job.target != null && job.loadedTool == 1 && [for (tool in job.tools) tool.number].join(",") == "1,2",
      "the router generates a looping job that machines its stock to a target part with an end mill and a drill");
    if (job != null) {
      final originalScope = job.channelScope;
      job.channelScope = "other-cabinet/process";
      check(CncProgramPlayer.channelsFor(job).spindleSpeed == "other-cabinet/process/spindle.speed",
        "CNC process scope is explicit and independent of the spindle part path");
      job.channelScope = originalScope;
    }
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    session.openGeneratedScene(generated.objects, {
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions
    });
    final cncJob = ProcessJobDecoder.cncJob(generated);
    if (cncJob != null)
      _ = SessionContributors(session).attachCapability(CncJobCapability.KIND, CncJobCapability(cncJob));
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the router builds in the shared simulation: " + simulation.error);
    final player = CncSessionProvider.player(simulation);
    if (player == null) throw "the router has no CNC player";
    function toolPosition():Array<Float> {
      final tool = [for (pose in simulation.capturePresentationSnapshot().environment) if (pose.id
        == "project:tool") pose];
      check(tool.length == 1, "the router publishes its tool pose");
      return tool[0].position;
    }
    function partRotation(id:String):Array<Float> {
      final part = [for (pose in simulation.capturePresentationSnapshot().environment) if (pose.id
        == "project:" + id) pose];
      check(part.length == 1, 'the router publishes the pose of $id');
      return part[0].rotation;
    }
    simulation.step();
    var start = toolPosition();
    // The Z screw (and the X screw of the screw router) turns half a turn for every millimetre of its axis.
    final screwParts = belts ? ["", "screwZCoupling"] : ["screwXCoupling", "screwZCoupling"];
    var screwStart = [for (id in screwParts) id == "" ? [] : partRotation(id)];
    var lastHomingSeconds = player.homingSeconds;
    var machiningReference = false;
    var lowest = 0.0;
    var steps = 0;
    var stepping = 0.0;
    final tools:Array<Int> = [player.loadedTool];
    // Allocation is counted, not timed, so it holds whatever else the machine is doing.
    final allocatedBefore = std.memory.Collector.allocatedBytes().toFloat();
    final collectionsBefore = std.memory.Collector.collections().toFloat();
    while (player.passes == 0 && Present.of(simulation.activeSession()).simulationTime() < 600.0 && steps++ < 1000000) {
      final before = std.time.Clock.unixTime();
      simulation.step();
      stepping += std.time.Clock.unixTime() - before;
      check(CncSessionProvider.failure(simulation) == null,
        'the router program runs: ${CncSessionProvider.failure(simulation)}');
      if (machiningReference && steps % 10 == 0) lowest = Math.min(lowest, toolPosition()[2] - start[2]);
      if (player.loadedTool != tools[tools.length - 1]) tools.push(player.loadedTool);
      if (!machiningReference && lastHomingSeconds > 0 && player.homingSeconds == lastHomingSeconds) {
        // Homing establishes coordinate and drive zeros independently. Compare
        // physical screw travel from the completed homing reference.
        start = toolPosition();
        screwStart = [for (id in screwParts) id == "" ? [] : partRotation(id)];
        machiningReference = true;
        lowest = 0.0;
      } else if (machiningReference && steps % 1000 == 0) {
        // The X and Z screws turn half a turn for every millimetre their axes move.
        final now = toolPosition();
        for (axis in [0, 2]) {
          if (screwParts[axis == 0 ? 0 : 1] == "") continue;
          final started = screwStart[axis == 0 ? 0 : 1];
          final after = partRotation(screwParts[axis == 0 ? 0 : 1]);
          final dot = Math.abs(started[0] * after[0] + started[1] * after[1] + started[2] * after[2]
            + started[3] * after[3]);
          final turned = Math.PI * 1000 * (now[axis] - start[axis]);
          check(Math.abs(dot - Math.abs(Math.cos(turned / 2))) < 0.02,
            'the ${axis == 0 ? "X" : "Z"} screw turns with its axis: ${2 * Math.acos(Math.min(1.0, dot))} rad for $turned');
        }
      }
      lastHomingSeconds = player.homingSeconds;
    }
    check(player.passes == 1,
      'the $kind finishes its program: total=${Present.of(simulation.activeSession()).simulationTime()} s, homing=${player.homingSeconds} s, line=${player.currentLine}, homingStatus=${@:privateAccess Present.of(player.homing).homingStatus()}');
    final allocatedPerTick = (std.memory.Collector.allocatedBytes().toFloat() - allocatedBefore) / steps;
    final collections = std.memory.Collector.collections().toFloat() - collectionsBefore;
    // About 46 KB a tick when measured (2026-10-02, sensor values pooled per snapshot): mostly robot snapshots, then the stock's cut moves.
    check(allocatedPerTick < 80000,
      'the router allocates under 80 KB a simulated tick, got ${Math.round(allocatedPerTick)} bytes');
    // The pass ends with the drill; the next pass, started as this one is counted, loads the end mill again.
    final changes = tools.join(",");
    check(changes == "1,2" || changes == "1,2,1",
      'the router starts with the end mill and changes to the drill, got $tools');
    final totalSeconds = Present.of(simulation.activeSession()).simulationTime();
    final homingSeconds = player.homingSeconds;
    final seconds = totalSeconds - homingSeconds;
    check(homingSeconds > 0 && seconds > 0, 'the $kind reports homing separately from machining');
    check(player.passes == 1, 'the router finishes one pass of its program, at $seconds s');
    // What the plan checks found over the pass: stepper stalls and the drives' stretch against the tolerance.
    final checks = player.planChecks();
    final stalls = checks.count(PlanDiagnosticKind.StepperStall);
    final inaccurate = checks.count(PlanDiagnosticKind.Accuracy);
    final checkedPlans = checks.plans;
    final flaggedPlans = checks.flagged;
    final worstRatio = checks.worstTorqueRatio;
    final worstMotor = checks.worstMotor;
    final worstDeviation = checks.worstDeviation;
    final worstAxis = checks.worstAxis;
    final worstFinding = [for (diagnostic in checks.diagnostics) if (diagnostic.kind
      == PlanDiagnosticKind.Accuracy) diagnostic];
    worstFinding.sort((a, b) -> if (a.value < b.value) 1 else if (a.value > b.value) -1 else 0);
    final accuracyExample = worstFinding.length == 0 ? "" : player.describe(worstFinding[0]);
    check(checkedPlans > 0, "every plan the compiler makes is checked");
    final stallExamples = [for (diagnostic in checks.diagnostics) if (diagnostic.kind
      == PlanDiagnosticKind.StepperStall) player.describe(diagnostic)];
    // From 54 mm above the stock the 40 mm drill, 10 mm longer than the end mill, goes through the
    // 20 mm plate and its 1.65 mm point and 0.5 mm more into the spoilboard.
    check(Math.abs(lowest + 0.06615) < 0.0005, 'the drill goes through the plate, lowest $lowest m');
    final stock = CncSessionProvider.stock(simulation);
    if (stock == null) throw "the router cuts no stock";
    // The plate's recesses: a 38.3 mm pilot recess 6 mm deep, four 10 mm counterbores 5.4 mm deep, and
    // under them four 5.5 mm clearance holes through the rest of the 20 mm plate.
    final recesses = Math.PI
      * (0.01915 * 0.01915 * 0.006 + 4 * 0.005 * 0.005 * 0.0054 + 4 * 0.00275 * 0.00275 * (0.020 - 0.0054));
    check(Math.abs(stock.removed - recesses) < recesses * 0.02,
      'the stock loses the plate\'s recesses, ${stock.removed} m³ removed against $recesses');
    // Rapids reserve their cutter envelope plus modeled drive displacement; close approaches run explicitly at feed.
    check(stock.rapidContacts == 0 && stock.collisions == 0,
      'no rapid runs through the stock and the holder never touches it (${stock.rapidContacts} ticks, ${stock.rapidVolume * 1e9} mm³, ${stock.collisions})');
    println('cnc $kind rapid drive clearance: ${[for (value in player.rapidDisplacement) Math.round(value*1e6)]} um');
    final deviation = stock.deviation();
    // Homing has finite repeatability. Bound missing target volume by the
    // machined wall/floor area swept through the stated positional tolerance.
    // A raw ray-stock volume comparison includes even sub-tolerance offsets.
    final wallArea = Math.PI * (0.0383 * 0.006 + 4 * 0.010 * 0.0054 + 4 * 0.0055 * (0.020 - 0.0054));
    final floorArea = Math.PI * (0.01915 * 0.01915 + 4 * (0.005 * 0.005 - 0.00275 * 0.00275));
    final gougeAllowance = (wallArea + floorArea) * MachiningStock.TOLERANCE;
    check(deviation.gouge < gougeAllowance + 1e-9,
      'the homed plate stays within its machining tolerance: gouge ${deviation.gouge} m³, surface-volume bound $gougeAllowance m³');
    check(deviation.leftover < recesses * 0.02,
      'only slivers of stock are left on the plate, leftover ${deviation.leftover} m³');
    check(stock.geometry().triangleCount() > 12, "the machined stock meshes");
    // The program ends away from where it started; the next pass runs from there.
    final secondPass = Present.of(simulation.activeSession()).simulationTime() + 5.0;
    while (Present.of(simulation.activeSession()).simulationTime() < secondPass && steps++ < 1000000) {
      simulation.step();
      check(CncSessionProvider.failure(simulation) == null,
        'the looping program starts its next pass: ${CncSessionProvider.failure(simulation)}');
    }
    session.dispose();
    println('cnc $kind milled the motor plate in ${seconds.roundTo(1)} s of machining (homing ${homingSeconds.roundTo(1)} s, total ${totalSeconds.roundTo(1)} s): removed '
      + '${Math.fround(stock.removed * 1e10) / 10} mm³ of ${Math.fround(recesses * 1e10) / 10}, leftover '
      + '${Math.fround(deviation.leftover * 1e10) / 10} mm³, gouge ${Math.fround(deviation.gouge * 1e10) / 10} mm³; '
      + '${Math.fround(stepping / steps * 1e5) / 100} ms per simulated tick; ${stock.rapidContacts} ticks of rapid label cut');
    println('cnc $kind plan check: $checkedPlans plans, $flaggedPlans flagged, $stalls stepper stalls, $inaccurate over the '
      + '${Math.fround(player.checkOptions.tolerance * 1e6) / 1000} mm tolerance; worst torque ${Math.fround(worstRatio * 1000) / 10}% of what '
      + '$worstMotor can give; worst deviation ${Math.fround(worstDeviation * 1e5) / 100} mm on $worstAxis'
      + (accuracyExample == "" ? "" : "; e.g. " + accuracyExample));
    println('cnc $kind per tick: motion ${Math.fround(player.motionSeconds / steps * 1e5) / 100} ms, cutting '
      + '${Math.fround(player.cuttingSeconds / steps * 1e5) / 100} ms, meshing ${Math.fround(player.meshingSeconds / steps * 1e5) / 100} ms; '
      + 'compile ${Math.round(player.runSeconds * 1000)} ms, slowest update ${Math.round(player.slowestUpdate * 1000)} ms; '
      + '${Math.fround(allocatedPerTick / 100) / 10} KB allocated a tick, $collections collections');
    check(stalls == 0,
      'the planner\'s limits keep every stepper under its pull-out curve, got $stalls findings, e.g. '
      + stallExamples.slice(0,
      3).join("; "));
    if (belts) {
      println('cnc belt router against the screw router: ${seconds.roundTo(1)} s against ${screwRouterSeconds.roundTo(1)} s, '
        + 'worst drive deviation ${Math.fround(worstDeviation * 1e5) / 100} mm against ${Math.fround(screwRouterDeviation * 1e5) / 100} mm, '
        + '$inaccurate plans over the tolerance against none');
      check(worstDeviation > 5 * screwRouterDeviation && inaccurate > 0,
        "belts stretch much further than screws turn loose: the belt router has plans over the tolerance, the screw router none");
    } else {
      screwRouterSeconds = seconds;
      screwRouterDeviation = worstDeviation;
      check(inaccurate == 0,
        'the screw router stays within its tolerance: $inaccurate plans over, e.g. $accuracyExample');
    }
  }

  /**
   * The belt-driven router machines the same plate: its X and Y limits come from their pulleys (a
   * 20-tooth GT2 pulley has a 6.366 mm pitch radius, so a belt axis moves 20 times as fast as a screw
   * for the same motor speed) until the controller's step rate caps them, and its belts stretch.
   */
  public static function checkBeltRouter(root:String):Void checkCncRouter(root, true);

  /**
   * The router's job answers the operator: it reports the line it runs, stops on a feed hold and
   * carries on, takes a speed override, and restarts at the drilling with the drill loaded.
   */
  public static function checkCncControls(_root:String):Void {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CncRouterPreviewFixture.router());
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    session.openGeneratedScene(generated.objects, {
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions
    });
    final cncJob = ProcessJobDecoder.cncJob(generated);
    if (cncJob != null)
      _ = SessionContributors(session).attachCapability(CncJobCapability.KIND, CncJobCapability(cncJob));
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the router builds: " + simulation.error);
    final player = CncSessionProvider.player(simulation);
    if (player == null) throw "the router has no CNC player";
    function run(seconds:Float, ?until:() -> Bool):Bool {
      final end = Present.of(simulation.activeSession()).simulationTime() + seconds;
      while (Present.of(simulation.activeSession()).simulationTime() < end) {
        simulation.step();
        check(CncSessionProvider.failure(simulation) == null,
          'the router keeps running: ${CncSessionProvider.failure(simulation)}');
        if (until != null && until()) return true;
      }
      return until == null;
    }
    final lines = player.sourceLines();
    check(run(600.0, () -> @:privateAccess Present.of(player).homingComplete),
      "the router completes physical homing before machining controls");
    check(run(20.0, () -> Present.of(player).currentLine > 0), "the player reports the line it runs");
    check(lines[player.currentLine - 1].trim() != "", "the running line is a line of the program");
    // The CNC panel, laid out on its own and operated by pointer.
    final fonts = FontCollection.create();
    fonts.add(tests.TestPaths.font());
    final theme = Theme.dark();
    final ui = UiContext(null, fonts, theme);
    final panel = materia.machine.ui.CncPanel();
    final frame = LayoutFrame(480.0, 720.0);
    // As the editor does each frame: the panel samples the simulation, then a build reads what it sampled.
    function submit():RenderNode {
      panel.update(simulation);
      return ui.submit(panel.build(simulation, theme.tokens), frame);
    }
    function button(within:RenderNode, label:String):Null<RenderNode>
      return UiQuery.first(within,
        node -> node.semantics != null && node.semantics.role == AccessibilityRole.Button
        && node.semantics.label != null && node.semantics.label.startsWith(label));
    function press(target:Null<RenderNode>, label:String):Void {
      if (target == null) throw 'the CNC panel shows $label (it shows ${UiQuery.labels(submit())})';
      final resolved = target.resolved;
      if (resolved == null) throw 'the CNC panel lays out $label';
      final bounds = resolved.clippedViewportBounds();
      check(bounds.width > 0 && bounds.height > 0, 'the CNC panel shows $label on screen');
      final x = bounds.x + bounds.width / 2;
      final y = bounds.y + bounds.height / 2;
      ui.pointerDown(x, y, 0);
      ui.pointerUp(x, y, 0);
      submit();
    }
    press(button(submit(), "Hold"), "its hold button");
    check(run(5.0, () -> Present.of(player).held()), "the panel's hold stops the machine");
    final heldLine = player.currentLine;
    run(1.0);
    check(player.held() && player.currentLine == heldLine, "a held machine stays on its line");
    press(button(submit(), "Resume"), "its resume button");
    player.setSpeedOverride(0.5);
    check(run(5.0, () -> !Present.of(player).held()), "the panel's resume carries on");
    // Pick a later line of the listing and restart there from the panel.
    final list = UiQuery.first(submit(), node -> node.semantics != null
      && node.semantics.role == AccessibilityRole.Collection);
    check(list != null, "the panel lists the program");
    final rows = UiQuery.all(Present.of(list), node -> node.semantics != null
      && node.semantics.role == AccessibilityRole.CollectionItem && UiQuery.visible(node));
    check(rows.length > 4, 'the listing shows its lines, ${rows.length}');
    press(rows[rows.length - 2], "a line of the program");
    final picked = panel.selectedLine;
    check(picked > heldLine, 'clicking a line picks it to restart at, line $picked');
    press(button(submit(), "Restart at line"), "its restart button");
    check(run(30.0, () -> Present.of(player).currentLine >= picked),
      'the panel restarts the program at the picked line, now line ${player.currentLine}, held=${player.held()}, failure=${player.failure}, sim=${CncSessionProvider.failure(simulation)}');
    // Restart where the drill starts work: the first motion after the drill is loaded.
    var drillChange = -1;
    for (index in 0...lines.length) {
      if (lines[index].contains("T2 M6")) drillChange = index + 1;
    }
    check(drillChange > 0, "the program loads the drill");
    check(player.restartFromLine(drillChange), "the drilling has a line to restart at");
    check(run(60.0, () -> Present.of(player).loadedTool == 2 && Present.of(player).currentLine > drillChange),
      'a restart at the drilling loads the drill and runs from there, line ${player.currentLine}, tool ${player.loadedTool}');
    fonts.dispose();
    session.dispose();
    println('cnc controls: held at line $heldLine, restarted at line $picked from the panel, '
      + 'and at line ${player.currentLine} with tool ${player.loadedTool}');
  }

  public static function checkMillBrakeProject(_root:String):Void {
    final generated = BenchMillSceneFixture.loadBench();
    final definition = generated.assemblyDefinition;
    if (definition == null) throw "Mill brake check has no assembly definition";
    checkMillBrake(AssemblySimulationBridge.toRobotModel(definition, generated.physical).model);
  }

  public static function checkEnclosedCabinetIdentity(_root:String):Void {
    checkSingleCabinetMotion(BenchMillSceneFixture.loadEnclosed(), null);
  }
}
