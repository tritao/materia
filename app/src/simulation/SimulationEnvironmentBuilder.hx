package app.simulation;

import app.project.ProjectDocumentSession;
import app.project.ProjectSessionBuildContext;
import app.ui.EditorScene;
import app.workbench.BuiltinWorkbenches;
import app.workbench.WorkbenchCapabilities.WorkbenchSessionProviders;
import collisionkit.native.NativeCollisionWorld;
import humankit.sim.WorkforceSessionProvider;
import machinekit.process.AssemblyToolRuntimes;
import machinekit.process.SimulationContactSurfaces;
import machinekit.process.assembly.BeltVisuals;
import machinekit.process.assembly.CableChainVisuals;
import machinekit.process.pressbrake.SheetStockSessionProvider;
import machinekit.process.pressbrake.SimulatedSheetStock;
import machinekit.ui.MachineControlModel;
import machinekit.ui.ProcessJobCapabilities.CncJobCapability;
import machinekit.ui.ProcessJobCapabilities.PrintJobCapability;
import machinekit.ui.ProcessJobCapabilities.WireCutJobCapability;
import machinekit.ui.SensorConfiguration;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifactSheet;
import motionkit.event.EventValue;
import nativekit.scene.SceneRenderer;
import nativekit.sim.MotionType;
import nativekit.sim.SimContactFilter;
import nativekit.sim.SimInertialProperties;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import nativekit.sim.SimWorldOptions;
import nativekit.sim.SimulationFidelity;
import processkit.session.AssemblyRobot;
import processkit.session.AssemblyRobot.AssemblyPart;
import processkit.session.CellSignals;
import processkit.session.CellSignals.CellSignalInputOverride;
import processkit.session.MissionPlayer.FloorObstacle;
import processkit.session.ServoGravityFeedforward;
import processkit.session.SessionBuild;
import processkit.session.SessionBuild.SessionEntry;
import processkit.session.SessionCapabilities.SessionTimestep;
import processkit.session.SessionController;
import processkit.session.SessionOrder;
import processkit.session.SessionParticipant;
import processkit.session.SessionProvider;
import processkit.session.SimulatedTools;
import processkit.session.SimulatedToolsSessionProvider;
import processkit.simulation.SimulatedWelder;
import processkit.simulation.SimulationWelderSupply;
import projectkit.scene.ProjectLoadControl;
import projectkit.scene.SceneObjectData;
import robotkit.autonomy.mobile.MobileBase;
import robotkit.collision.CollisionClearance;
import robotkit.execution.ProcessEventValue;
import robotkit.model.RobotModel;
import robotkit.profile.RobotProfile;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedFluidSupplies;
import robotkit.simulation.SimulatedPresenceInputAdapter;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulatedRobotZoneAdapter;
import robotkit.simulation.Simulation;
import robotkit.simulation.SimulationSpace;
import robotkit.world.RobotWorld;
import spatialkit.Transform3;
import std.Int64;

/** Geometry-centred part frame, prepared once for the active simulation configuration. */
internal typedef AssemblyVisual = {
  var id:String;
  var robotIndex:Int;
  var linkIndex:Int;
  var offset:AssemblyFrame;
}

/** Pre-resolved robot configuration passed into a simulation rebuild. */
typedef PreparedRobotModel = {
  var id:String;
  var model:RobotModel;
  var profile:RobotProfile;
  var position:Array<Float>;
  var rotation:Array<Float>;
}

/** Inputs required to compile a candidate simulation before swapping it onto the live world. */
internal typedef SimulationBuildInput = {
  var host:ApplicationSimulation;
  var configuration:SensorConfiguration;
  var scene:EditorScene;
  var session:Null<ProjectDocumentSession>;
  var control:Null<ProjectLoadControl>;
  var preparedModels:Null<Array<PreparedRobotModel>>;
  var world:RobotWorld;
  var simulatedIds:Array<String>;
  var participants:Array<SessionParticipant>;
  var backend:Int;
  var fidelity:SimulationFidelity;
  var timestep:Float;
  var appliedRevision:Int;
  var virtualWelder:Bool;
  var virtualNutrunner:Bool;
  var welderSupplyFactory:Null<(SimulatedWelder) -> SimulationWelderSupply>;
  var laserRendererFactory:Null<() -> SceneRenderer>;
}

/** Complete, self-contained simulation candidate ready for atomic installation into `ApplicationSimulation`. */
internal class BuiltSimulationCandidate {
  public final space:SimulationSpace;
  public final simulation:Simulation;
  public final timestep:Float;
  public final robots:Array<SimulatedRobot>;
  public final links:Array<Array<String>>;
  public final objects:Array<{id:String, object:SimObject}>;
  public final zones:Array<SimulatedRobotZoneAdapter>;
  public final cameras:Null<SimulatedCameras>;
  public final fluidSupplies:Null<SimulatedFluidSupplies>;
  public final toolRuntimes:Null<AssemblyToolRuntimes>;
  public final beltVisuals:Array<BeltVisuals>;
  public final cableChainVisuals:Array<CableChainVisuals>;
  public final mobile:Null<MobileBase>;
  public final assemblyParts:Array<AssemblyVisual>;
  public final warnings:Array<String>;
  public final build:SessionBuild;
  public final sheets:Array<SimulatedSheetStock>;
  public final sheetsRegistered:Bool;

  public function new(state:CandidateBuildState) {
    final readySpace = state.space ?? throw Exception("Simulation candidate missing space");
    final readySimulation = state.simulation ?? throw Exception("Simulation candidate missing simulation");
    final readyBuild = state.build ?? throw Exception("Simulation candidate missing session build");
    this.space = readySpace;
    this.simulation = readySimulation;
    this.timestep = state.timestep;
    this.robots = state.robots;
    this.links = state.links;
    this.objects = state.objects;
    this.zones = state.zones;
    this.cameras = state.cameras;
    this.fluidSupplies = state.fluidSupplies;
    this.toolRuntimes = state.toolRuntimes;
    this.beltVisuals = state.beltVisuals;
    this.cableChainVisuals = state.cableChainVisuals;
    this.mobile = state.mobile;
    this.assemblyParts = state.assemblyParts;
    this.warnings = state.warnings;
    this.build = readyBuild;
    this.sheets = state.sheets;
    this.sheetsRegistered = state.sheetsRegistered;
  }

  /** Releases all native and session resources owned by an uninstalled candidate. */
  public function disposeOnFailure():Void {
    if (!sheetsRegistered) {
      for (stock in sheets) stock.dispose();
    }
    SimulationEnvironmentBuilder.retire(build.members(), SessionOrder.FAILED_BUILD);
    cameras?.dispose();
    SimulationEnvironmentBuilder.releaseSpace(space, simulation);
    for (zone in zones) zone.dispose();
  }
}

private class CandidateBuildState {
  public var space:Null<SimulationSpace> = null;
  public var openTopology:Null<SimSession> = null;
  public var simulation:Null<Simulation> = null;
  public final robots:Array<SimulatedRobot> = [];
  public final links:Array<Array<String>> = [];
  public final robotModels:Array<RobotModel> = [];
  public final runtimes:Array<RobotRuntime> = [];
  public final blueprints:Array<RobotRuntimeBlueprint> = [];
  public final zones:Array<SimulatedRobotZoneAdapter> = [];
  public var fluidSupplies:Null<SimulatedFluidSupplies> = null;
  public var cameras:Null<SimulatedCameras> = null;
  public final objects:Array<{id:String, object:SimObject}> = [];
  public final sheets:Array<SimulatedSheetStock> = [];
  public var sheetsRegistered:Bool = false;
  public final assemblyParts:Array<AssemblyVisual> = [];
  public final warnings:Array<String> = [];
  public final beltVisuals:Array<BeltVisuals> = [];
  public final cableChainVisuals:Array<CableChainVisuals> = [];
  public var build:Null<SessionBuild> = null;
  public var mobile:Null<MobileBase> = null;
  public var signals:Null<CellSignals> = null;
  public var toolRuntimes:Null<AssemblyToolRuntimes> = null;
  public final byController:Map<String, AssemblyRobot> = Map();
  public final indexByController:Map<String, Int> = Map();
  public final heldBoxes:Array<FloorObstacle> = [];
  public final pendingSheets:Array<{record:SceneArtifactSheet, object:SceneObjectData}> = [];

  public function new(public var timestep:Float) {}

  public function closeTopology():Void {
    final batched = openTopology;
    if (batched == null) return;
    openTopology = null;
    batched.endTopologyUpdate();
  }

  public function disposeOnError():Void {
    try closeTopology() catch (_:Exception) {
      // The original build failure is what is reported.
    }
    if (!sheetsRegistered) {
      for (stock in sheets) stock.dispose();
    }
    if (build != null) SimulationEnvironmentBuilder.retire(build.members(), SessionOrder.FAILED_BUILD);
    cameras?.dispose();
    SimulationEnvironmentBuilder.releaseSpace(space, simulation);
    for (zone in zones) zone.dispose();
  }
}

/**
 * Compiles a candidate physics environment, scene collision bodies, assembly robots, tool changers,
 * auxiliary observers, and fidelity preview-block diagnostics for `ApplicationSimulation`.
 */
internal class SimulationEnvironmentBuilder {
  /**
   * Compound cut surfaces can legitimately generate tens of thousands of
   * contacts. Keep their solver workspace explicit and bounded.
   */
  static inline final WIRE_SOLVER_WORKSPACE_BYTES = 256 * 1024 * 1024;
  public static inline final SIGNALS_ID = "signals";
  public static inline final TOOL_RUNTIMES_ID = "tool-runtimes";

  /** Whether the scene and project session can be compiled on a background worker thread. */
  public static function supportsBackgroundBuild(scene:EditorScene, ?session:ProjectDocumentSession):Bool {
    for (record in scene.records()) {
      if (record.type == "human-worker") return false;
    }
    if (session != null) {
      for (sensor in session.robotSensors) {
        if (sensor.kind == "laser") return false;
      }
    }
    return true;
  }

  /** Why the open project cannot be previewed at `level`, or null when it can. */
  public static function previewBlock(backend:Int, level:SimulationFidelity,
      session:ProjectDocumentSession):Null<String> {
    if (level != SimulationFidelity.Kinematic) {
      return backend == ApplicationSimulation.MUJOCO ? null
        : "it needs the MuJoCo backend; the Test backend is only diagnostic";
    }
    // The conditions `ProjectKinematicPreview` refuses, cheapest first because the interface asks on every build.
    final definition = session.projectAssemblyDefinition;
    if (definition == null || session.projectPhysical == null || PrintJobCapability.of(session) == null)
      return "it needs a project with a generated print job";
    final missions = session.missions;
    final machine = session.machineMotion;
    if (session.controllers.length > 1 || (missions != null && missions.length > 0) || session.mobileBase != null
      || CncJobCapability.of(session) != null || session.sheets.length > 0 || session.robotMotions.length > 0
      || (machine != null && (machine.program != null || machine.digitalProgram != null || machine.pressBrake != null
      || machine.hobbing != null))) {
      return "it cannot replay coordinated, sheet or non-print programs";
    }
    if (hasMovingClosure(definition)) return "it cannot solve assembly closures";
    final joint = undrivenJoint(session);
    if (joint == null) return null;
    final name = joint.type == Prismatic ? joint.id : MachineControlModel.rotaryTitle(joint.id);
    return 'the print job does not drive "$name"';
  }

  /**
   * The first moving joint that is neither an axis of the print job, nor its extruder, nor coupled to those alone. The
   * geometry preview follows the job, and refuses a machine with a joint the job says nothing about.
   */
  static function undrivenJoint(session:ProjectDocumentSession):Null<KinematicJoint> {
    final definition = session.projectAssemblyDefinition;
    final job = PrintJobCapability.of(session);
    if (definition == null || job == null) return null;
    final driven = Map<String, Bool>();
    for (id in job.axes) driven.set(id, true);
    driven.set(job.extruder, true);
    final couplings = definition.couplings ?? [];
    var changed = true;
    while (changed) {
      changed = false;
      for (coupling in couplings) {
        if (!driven.exists(coupling.target)
          && !couplings.any(other -> other.target == coupling.target && !driven.exists(other.source))) {
          driven.set(coupling.target, true);
          changed = true;
        }
      }
    }
    final undriven = definition.joints.filter(joint -> joint.role == Tree && joint.type != Fixed
      && !driven.exists(joint.id));
    if (undriven.length == 0) return null;
    // A part simulated as a free object is not on the machine, and neither is its joint.
    final free = AssemblyRobotBuilder.freeOccurrences(session.scene, definition);
    for (joint in undriven) {
      if (!free.exists(joint.child) && !free.exists(joint.parent)) return joint;
    }
    return null;
  }

  /** Whether a closure joins separate rigid bodies. A fixed one between parts already fixed together does not. */
  static function hasMovingClosure(definition:AssemblyDefinition):Bool {
    final closures = definition.joints.filter(joint -> joint.role == Closure);
    if (closures.length == 0) return false;
    if (closures.any(joint -> joint.type != Fixed)) return true;
    final fixedTo = Map<String, String>();
    for (joint in definition.joints) {
      if (joint.role == Tree && joint.type == Fixed)
        fixedTo.set(joint.child, joint.parent);
    }
    function body(part:String):String {
      var root = part;
      var parent = fixedTo.get(root);
      while (parent != null) {
        root = parent;
        parent = fixedTo.get(root);
      }
      return root;
    }
    for (joint in closures) {
      if (body(joint.parent) != body(joint.child)) return true;
    }
    return false;
  }

  /** Retires the members of the kinds in `orders`, kind by kind in that order. */
  public static function retire(retired:Array<SessionEntry>, orders:Array<Int>,
      ?releases:Array<() -> Void>):Void {
    for (order in orders) {
      for (entry in retired) {
        if (entry.order == order) entry.member.dispose(releases);
      }
    }
  }

  /** Stops a space, removes its robots, then releases the space itself. */
  public static function releaseSpace(released:Null<SimulationSpace>, robots:Null<Simulation>):Void {
    if (released != null) {
      released.session.stop();
      // Never ended: the world goes with everything in it, so its model is not compiled again without its robots.
      if (!released.session.isUpdatingTopology()) released.session.beginTopologyUpdate();
    }
    robots?.dispose();
    released?.dispose();
  }

  public static function rotateOffset(x:Float, y:Float, z:Float, rotation:Null<Array<Float>>):Array<Float> {
    if (rotation == null) return [x, y, z];
    final qx = rotation[0];
    final qy = rotation[1];
    final qz = rotation[2];
    final qw = rotation[3];
    final tx = 2 * (qy * z - qz * y);
    final ty = 2 * (qz * x - qx * z);
    final tz = 2 * (qx * y - qy * x);
    return [x + qw * tx + qy * tz - qz * ty, y + qw * ty + qz * tx - qx * tz, z + qw * tz + qx * ty - qy * tx];
  }

  public static function prepareAssemblyVisual(part:AssemblyPart):AssemblyVisual {
    return {
      id: part.id,
      robotIndex: part.robotIndex,
      linkIndex: part.linkIndex,
      offset: AssemblyFrames.compose(part.offset,
        AssemblyFrames.translation(part.center[0], part.center[1], part.center[2]))
    };
  }

  /** Builds a complete candidate simulation from the current scene, configuration, and project session. */
  public static function buildCandidate(input:SimulationBuildInput):BuiltSimulationCandidate {
    final session = input.session;
    final control = input.control;
    final workbenches = session?.workbenches() ?? BuiltinWorkbenches.standard();
    final providers = WorkbenchSessionProviders.collect(workbenches);
    final state = CandidateBuildState(input.timestep);
    try {
      if (control != null) {
        control.throwIfCancelled();
        control.phase("Building controllers");
      }
      final models = input.preparedModels ?? input.configuration.robotModels();
      var hasWorkers = false;
      for (record in input.scene.records()) {
        if (record.type == "human-worker") {
          hasWorkers = true;
          break;
        }
      }
      final assembly = session?.projectAssemblyDefinition;
      final missions = session?.missions;
      if (assembly != null && session != null && missions != null
        && [for (program in missions) if (program.toolChanger != null) program].length > 0) {
        state.toolRuntimes = AssemblyToolRuntimes(assembly, session.projectAssemblyState, missions);
      }
      final buildContext = session == null ? null : ProjectSessionBuildContext(session);
      final restContactGroup = Int64.ofInt(1); // This session contains one generated assembly.
      if (models.length == 0 && assembly == null && input.participants.length == 0 && !hasWorkers) {
        throw "Nothing to simulate";
      }
      for (configured in models) {
        final id = configured.id;
        final existing = input.world.robot(id);
        if (existing != null && !input.simulatedIds.contains(id)) throw 'Robot "$id" is remote and read-only';
      }
      for (provider in providers) {
        if ((provider is SessionTimestep)) {
          final rate = provider.timestep(buildContext);
          if (rate != null) state.timestep = rate;
        }
      }
      final solver = solverOptions(input.backend, input.fidelity, input.session);
      final createdSpace = SimulationSpace.create(input.backend, state.timestep, 1, solver);
      state.space = createdSpace;
      final candidate = Simulation.inSpace(createdSpace);
      state.simulation = candidate;
      if (input.session != null && input.session.signals.length > 0) {
        state.signals = createSignalBus(input.session, createdSpace.session, state);
      }
      final build = SessionBuild(buildContext,
        input.world,
        candidate,
        createdSpace.session,
        state.timestep,
        {
          geometry: input.scene,
          signals: state.signals,
          virtualWelder: input.virtualWelder,
          virtualNutrunner: input.virtualNutrunner,
          welderSupplyFactory: input.welderSupplyFactory
        });
      state.build = build;
      if (state.toolRuntimes != null) build.add(TOOL_RUNTIMES_ID, state.toolRuntimes, SessionOrder.TOOL_RUNTIMES);
      if (state.signals != null) build.add(SIGNALS_ID, state.signals, SessionOrder.SIGNALS);
      final plant = candidate;
      final plantPoses = () -> SimulationPresentationCollector.capturePlantPoses(plant, state.assemblyParts,
        state.objects);
      AppSessionProviders.prepare(build, input.scene, input.session, input.laserRendererFactory, plantPoses);
      // The robots, the environment and the programs' contact exclusions all join this batch.
      createdSpace.session.beginTopologyUpdate();
      state.openTopology = createdSpace.session;
      addConfiguredRobots(input, state, build, candidate, models);
      if (assembly != null && input.session != null) {
        addAssemblyRobots(input, state, build, buildContext, restContactGroup, providers);
        addToolChangerRobots(input, state, build, restContactGroup);
      }
      buildEnvironmentObjects(input, state, createdSpace.session, restContactGroup);
      attachSheetStockAndTools(input, state, build, buildContext, providers);
      attachStepObservers(input, state, createdSpace.session, candidate);
      for (provider in providers) {
        // People are actors, and creating an actor is a topology batch of its own.
        if (hasWorkers && provider.id() == WorkforceSessionProvider.ID) state.closeTopology();
        provider.sessionBuilt(build);
      }
      state.closeTopology();
      for (warning in build.warnings) state.warnings.push(warning);
      return BuiltSimulationCandidate(state);
    } catch (failure:Exception) {
      state.disposeOnError();
      throw failure;
    }
  }

  static function solverOptions(backend:Int, fidelity:SimulationFidelity,
      session:Null<ProjectDocumentSession>):Null<SimWorldOptions> {
    if (backend != ApplicationSimulation.MUJOCO) return null;
    // Compound wire-cut surfaces can legitimately generate thousands of
    // contacts on curved/twisted offcuts; the dual no-slip pass allocates an
    // O(nefc^2) dense AR matrix, whereas primal Newton stays O(nefc) within
    // WIRE_SOLVER_WORKSPACE_BYTES and hot-wire cutting applies no lateral
    // mechanical cutting load.
    final cutsWire = session != null && WireCutJobCapability.of(session) != null;
    if (cutsWire) {
      return {
        fidelity: fidelity,
        arenaMemoryBytes: WIRE_SOLVER_WORKSPACE_BYTES,
        noslipIterations: 0
      };
    }
    return {fidelity: fidelity};
  }

  static function createSignalBus(session:ProjectDocumentSession, simSession:SimSession,
      state:CandidateBuildState):CellSignals {
    var measuredChangerInput:Null<(String, String) -> Null<CellSignalInputOverride>> = null;
    final toolRuntimes = state.toolRuntimes;
    if (toolRuntimes != null) {
      final changer:AssemblyToolRuntimes = toolRuntimes;
      measuredChangerInput = (controller, channel) -> changer.input(controller, channel);
    }
    final byController = state.byController;
    return CellSignals(session.signals, () -> simSession.simulationTime(), (controller, channel) -> {
      final source = byController.get(controller);
      if (source == null) throw 'Signal source controller "$controller" has no runtime';
      return switch source.runtime.channelValue(channel) {
        case Digital(on):
          EventValue.Digital(on);
        case Analog(number):
          EventValue.Analog(number);
        case Process(_, _):
          throw 'Signal "$channel" is not a digital or analog output';
      };
    }, (controller, channel, value, sequence, stamp) -> {
      final target = byController.get(controller);
      if (target == null) throw 'Signal target controller "$controller" has no runtime';
      final sample = switch value {
        case Digital(on):
          on ? 1.0 : 0.0;
        case Analog(number):
          number;
        case Process(_, _):
          throw 'Signal "$channel" is not a sensor value';
      };
      target.runtime.publishSensorFrame(channel, [sample], sequence, stamp, "cell.controller.tick");
    }, (controller, channel, value) -> {
      final source = byController.get(controller);
      if (source == null) throw 'Signal source controller "$controller" has no runtime';
      final output = switch value {
        case Digital(on):
          ProcessEventValue.Digital(on);
        case Analog(number):
          ProcessEventValue.Analog(number);
        case Process(_, _):
          throw 'Signal "$channel" is not a controller output';
      };
      source.runtime.writeOutput(channel, output);
    }, measuredChangerInput);
  }

  static function addConfiguredRobots(input:SimulationBuildInput, state:CandidateBuildState, build:SessionBuild,
      candidate:Simulation, models:Array<PreparedRobotModel>):Void {
    for (index in 0...models.length) {
      input.control?.throwIfCancelled();
      final editable = models[index];
      final blueprint = RobotRuntimeCompiler.compile(editable.model, editable.profile, input.appliedRevision + 1);
      final runtime = candidate.addRobotAtPose(blueprint, editable.position, editable.rotation);
      final id = editable.id;
      state.robots.push(SimulatedRobot(id,
        runtime,
        editable.model.name,
        [for (link in editable.model.links) link.id],
        [for (joint in editable.model.joints) joint.id]));
      state.links.push([for (link in editable.model.links) link.id]);
      state.robotModels.push(editable.model);
      build.robotIds.push(id);
      build.robotModels.push(editable.model);
      state.runtimes.push(runtime);
      state.blueprints.push(blueprint);
    }
  }

  static function addAssemblyRobots(input:SimulationBuildInput, state:CandidateBuildState, build:SessionBuild,
      buildContext:Null<ProjectSessionBuildContext>, restContactGroup:Int64,
      providers:Array<SessionProvider>):Void {
    final session = input.session;
    final assembly = session?.projectAssemblyDefinition;
    final candidate = state.simulation;
    if (session == null || assembly == null || candidate == null) return;
    final controls:Array<Null<SceneArtifactCellController>> = session.controllers.length == 0 ? [null]
      : [for (sessionControl in session.controllers) sessionControl];
    for (sessionControl in controls) {
      final id = AssemblyRobot.idFor(assembly,
        sessionControl == null || session.controllers.length == 1 ? null : sessionControl.id);
      if (input.world.robot(id) != null && !input.simulatedIds.contains(id))
        throw 'Robot "$id" is remote and read-only';
      final robotIndex = state.robots.length;
      final controller = SessionController(sessionControl, id, robotIndex, session.controllers.length);
      for (provider in providers) provider.channels(build, controller);
      final processChannels = build.channelsFor(controller);
      final built = AssemblyRobotBuilder.add(candidate,
        input.scene,
        session,
        state.toolRuntimes?.partition?.armDefinition ?? assembly, {
          supportsClosures: input.backend == ApplicationSimulation.MUJOCO,
          revision: input.appliedRevision + 1,
          robotIndex: robotIndex,
          channels: processChannels,
          virtualWelder: input.virtualWelder,
          control: sessionControl,
          restContactGroup: restContactGroup,
          virtualNutrunner: input.virtualNutrunner,
          savedState: state.toolRuntimes?.partition?.armState
        });
      state.robots.push(built.robot);
      final holding = ServoGravityFeedforward.of(candidate, robotIndex, built.runtime, built.model, built.blueprint);
      if (holding != null) build.add("gravity", holding, SessionOrder.GRAVITY);
      state.links.push([for (link in built.model.links) link.id]);
      state.robotModels.push(built.model);
      build.robotIds.push(built.robot.id());
      build.robotModels.push(built.model);
      state.runtimes.push(built.runtime);
      state.blueprints.push(built.blueprint);
      for (part in built.parts) state.assemblyParts.push(prepareAssemblyVisual(part));
      for (warning in built.warnings) state.warnings.push(warning);
      if (sessionControl != null) {
        state.byController.set(sessionControl.id, built);
        state.indexByController.set(sessionControl.id, robotIndex);
      }
      if (built.mobile != null) state.mobile = built.mobile;
      build.controllerReady(controller, built);
      for (provider in providers) provider.controllerBuilt(build, controller, built);
      appendMachineVisuals(session, buildContext, candidate, built, state);
    }
  }

  static function appendMachineVisuals(session:ProjectDocumentSession,
      buildContext:Null<ProjectSessionBuildContext>, candidate:Simulation, built:AssemblyRobot,
      state:CandidateBuildState):Void {
    final machine = session.machineMotion;
    if (machine == null || buildContext == null) return;
    final jointIds = [for (joint in built.model.joints) joint.id];
    final ownedBelts = [for (belt in machine.belts) if (jointIds.contains(belt.driverJoint)) belt];
    if (ownedBelts.length > 0) state.beltVisuals.push(BeltVisuals(buildContext, built, candidate, ownedBelts));
    if (machine.cableChains != null) {
      final ownedChains = [for (chain in machine.cableChains) if (jointIds.contains(chain.axisJoint)) chain];
      if (ownedChains.length > 0) {
        state.cableChainVisuals.push(CableChainVisuals(buildContext, built, candidate, ownedChains));
      }
    }
  }

  static function addToolChangerRobots(input:SimulationBuildInput, state:CandidateBuildState, build:SessionBuild,
      restContactGroup:Int64):Void {
    final toolRuntimes = state.toolRuntimes;
    final session = input.session;
    final candidate = state.simulation;
    if (toolRuntimes == null || session == null || candidate == null) return;
    final toolRobots = Map<String, {robot:AssemblyRobot, index:Int}>();
    for (entry in toolRuntimes.tools) {
      final owner = entry.program.controllerId == null ? null : [
        for (controller in session.controllers) if (controller.id == entry.program.controllerId) controller
      ][0];
      final robotIndex = state.robots.length;
      final built = AssemblyRobotBuilder.add(candidate,
        input.scene,
        session,
        entry.source.definition, {
          supportsClosures: input.backend == ApplicationSimulation.MUJOCO,
          revision: input.appliedRevision + 1,
          robotIndex: robotIndex,
          virtualWelder: input.virtualWelder,
          control: owner,
          restContactGroup: restContactGroup,
          virtualNutrunner: input.virtualNutrunner,
          floating: entry.source
        });
      if (input.world.robot(built.robot.id()) != null && !input.simulatedIds.contains(built.robot.id())) {
        throw 'Robot "${built.robot.id()}" is remote and read-only';
      }
      entry.robot = built;
      entry.robotIndex = robotIndex;
      toolRobots.set(entry.tool.channel, {robot: built, index: robotIndex});
      build.addAssemblyRobot(built);
      state.robots.push(built.robot);
      state.links.push([for (link in built.model.links) link.id]);
      state.robotModels.push(built.model);
      build.robotIds.push(built.robot.id());
      build.robotModels.push(built.model);
      state.runtimes.push(built.runtime);
      state.blueprints.push(built.blueprint);
      for (part in built.parts) state.assemblyParts.push(prepareAssemblyVisual(part));
      for (warning in built.warnings) state.warnings.push(warning);
    }
    build.put(SimulatedToolsSessionProvider.TOOL_ROBOTS, toolRobots);
  }

  static function buildEnvironmentObjects(input:SimulationBuildInput, state:CandidateBuildState,
      simSession:SimSession, restContactGroup:Int64):Void {
    final control = input.control;
    final environmentRecords = input.scene.records();
    if (control != null) {
      control.throwIfCancelled();
      control.phase("Building environment");
    }
    environmentRecords.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final session = input.session;
    final assemblyOwned = Map<String, Bool>();
    for (part in state.assemblyParts) assemblyOwned.set(part.id, true);
    for (object in environmentRecords) {
      if ((object.collisionEnabled || object.dynamicBody) && !assemblyOwned.exists(object.id)
        && input.scene.hasCollisionBody(object.id)) {
        input.control?.throwIfCancelled();
        final authoredSheets = session == null ? [] : [
          for (stock in session.sheets) if (object.id == session.assemblySceneId(stock.occurrence)) stock
        ];
        if (authoredSheets.length > 0) {
          if (authoredSheets.length != 1) throw "Physical sheet stock has duplicate scene records";
          // Sheet stock builds its bodies in its own topology batches, after this one closes.
          state.pendingSheets.push({record: authoredSheets[0], object: object});
          continue;
        }
        addEnvironmentBody(input, state, simSession, object, restContactGroup);
      }
    }
  }

  static function addEnvironmentBody(input:SimulationBuildInput, state:CandidateBuildState, simSession:SimSession,
      object:SceneObjectData, restContactGroup:Int64):Void {
    final session = input.session;
    final assembly = session?.projectAssemblyDefinition;
    final customMaterials = session?.customMaterials;
    var centerX = object.x;
    var centerY = object.y;
    var centerZ = object.z;
    var halfX = object.width / 2.0;
    var halfY = object.height / 2.0;
    var halfZ = object.depth / 2.0;
    var shape = SimShape.box(halfX, halfY, halfZ);
    var inertial:Null<SimInertialProperties> = null;
    if (input.scene.isCadPart(object.id)) {
      final bounds = input.scene.cadSession(object.id).collisionBounds;
      if (bounds == null) throw "CAD collision bounds are unavailable for: " + object.id;
      final offset = rotateOffset(bounds.center.x, bounds.center.y, bounds.center.z, object.rotation);
      centerX += offset[0];
      centerY += offset[1];
      centerZ += offset[2];
      halfX = bounds.halfExtents.x;
      halfY = bounds.halfExtents.y;
      halfZ = bounds.halfExtents.z;
      shape = SimShape.convex(resolveCadCollisionHull(input.scene, session, object.id, state.warnings));
    }
    // Generated previews are already centred and have no editable CAD
    // session. Their authored pieces are still component facts.
    final authored = projectEnvironmentShape(session, object.id);
    if (authored != null) shape = authored;
    // A free project part turns with its own CAD inertia, not a solver's nominal one.
    if (object.dynamicBody) inertial = projectInertial(session, object.id, object.mass);
    final rotation = object.rotation ?? [0.0, 0.0, 0.0, 1.0];
    // A machining stock has ordinary layer collisions disabled so it can enter the cutter. It stays a real
    // free body that rests on fixtures and contacts its vise; cutter contact is excluded for the CNC link below.
    final friction = SimulationContactSurfaces.materialFriction(object.materialId, customMaterials);
    final contactFilter = object.collisionEnabled ? SimContactFilter.Layers : SimContactFilter.PairsAndEnvironment;
    final surface = object.dynamicBody ? SimulationContactSurfaces.workpiece(friction, contactFilter)
      : SimulationContactSurfaces.environmentPart(friction);
    final hasUniqueAssemblyOccurrence = !object.dynamicBody && session != null && assembly != null
      && [for (part in assembly.occurrences) if (object.id == session.assemblySceneId(part.id)) part].length == 1;
    final created = simSession.createObject(object.dynamicBody ? MotionType.Dynamic : MotionType.Static,
      shape,
      Transform3(centerX, centerY, centerZ, rotation[0], rotation[1], rotation[2], rotation[3]),
      object.dynamicBody ? object.mass : 0.0,
      hasUniqueAssemblyOccurrence ? restContactGroup : null,
      surface,
      inertial);
    state.objects.push({id: object.id, object: created});
    if (!object.dynamicBody) {
      state.heldBoxes.push({
        id: object.id,
        x: centerX,
        y: centerY,
        z: centerZ,
        halfX: halfX,
        halfY: halfY,
        halfZ: halfZ,
        yaw: Math.atan2(2 * (rotation[3] * rotation[2] + rotation[0] * rotation[1]),
          1 - 2 * (rotation[1] * rotation[1] + rotation[2] * rotation[2]))
      });
    }
  }

  static function resolveCadCollisionHull(scene:EditorScene, session:Null<ProjectDocumentSession>, id:String,
      warnings:Array<String>):Array<Float> {
    final definition = session?.projectAssemblyDefinition;
    final physical = session?.projectPhysical;
    if (session != null && definition != null && physical != null) {
      for (occurrence in definition.occurrences) {
        if (id == session.assemblySceneId(occurrence.id)) {
          for (part in physical.parts) {
            if (part.id == occurrence.definition) {
              final vertices = part.collisionHull;
              if (vertices == null) throw "Environment part has no physical collision hull: " + id;
              final centre = session.assemblyPreviewCenter(occurrence.definition);
              if (centre == null) throw "Environment part has no preview centre: " + id;
              return [for (i in 0...vertices.length)(vertices[i] - centre[i % 3]) * physical.metresPerUnit];
            }
          }
        }
      }
    }
    final derived = scene.cadSession(id).collisionHull();
    if (derived.warning != null) warnings.push(id + ": " + derived.warning);
    return derived.vertices;
  }

  static function attachSheetStockAndTools(input:SimulationBuildInput, state:CandidateBuildState, build:SessionBuild,
      buildContext:Null<ProjectSessionBuildContext>, providers:Array<SessionProvider>):Void {
    final createdSpace = state.space;
    final candidate = state.simulation;
    if (createdSpace == null || candidate == null) return;
    // Sheet stock and mounted tools read the compiled bodies and edit the topology in batches of their own, so they
    // need this one closed.
    if (state.pendingSheets.length > 0 || state.toolRuntimes != null) state.closeTopology();
    final session = input.session;
    if (session != null && buildContext != null && state.pendingSheets.length > 0) {
      for (pending in state.pendingSheets) {
        final stock = SimulatedSheetStock(pending.record, pending.object, buildContext, createdSpace.session,
          input.scene);
        state.sheets.push(stock);
        state.objects.push({id: pending.object.id, object: stock.sheet.root});
      }
      build.put(SheetStockSessionProvider.STOCKS, state.sheets);
    }
    final toolRuntimes = state.toolRuntimes;
    final assembly = session?.projectAssemblyDefinition;
    if (toolRuntimes != null && assembly != null && session != null) {
      final previewSession = session;
      final supports = Map<String, SimObject>();
      for (entry in state.objects) supports.set(entry.id, entry.object);
      final flat = AssemblyDefinitionFlattener.flattenView(assembly);
      final physical = previewSession.projectPhysical;
      if (physical == null) throw "Tool runtimes require CAD physical properties";
      toolRuntimes.attachInitial(candidate,
        assembly,
        physical.metresPerUnit,
        build.assemblyRobots(),
        supports,
        occurrence -> {
          for (part in flat.occurrences) {
            if (part.id == occurrence)
              return previewSession.assemblyPreviewCenter(part.definition);
          }
          return null;
        },
          () -> createdSpace.session.simulationTime());
    }
    // The robot's tools act on the free objects after each step, as their channels say.
    final candidateTools = SimulatedTools([for (entry in state.objects) {
      id: entry.id,
      object: entry.object
    }], candidate);
    build.environmentReady(state.objects, candidateTools, state.heldBoxes);
    final control = input.control;
    if (control != null) {
      control.throwIfCancelled();
      control.phase("Preparing programs and mission");
    }
    for (provider in providers) {
      provider.environmentBuilt(build);
      if (provider.id() == SheetStockSessionProvider.ID) state.sheetsRegistered = true;
    }
    attachSensorAdapters(state, candidate, candidateTools);
  }

  static function attachSensorAdapters(state:CandidateBuildState, candidate:Simulation,
      candidateTools:SimulatedTools):Void {
    final freeObjects = [for (entry in state.objects) entry.object];
    for (index in 0...state.blueprints.length) {
      var hasPresenceInput = false;
      var hasZone = false;
      for (sensor in state.blueprints[index].externalSensorLayout()) {
        if (sensor.kind == "presence_input") hasPresenceInput = true;
        if (sensor.kind == "zone_input") hasZone = true;
      }
      if (hasPresenceInput) {
        candidate.addStepObserver(SimulatedPresenceInputAdapter(candidate,
          state.runtimes[index],
          state.blueprints[index],
          index,
          freeObjects));
      }
      // A machine's robot zone watches every other robot's simulated links and the parts they carry.
      if (hasZone) {
        final zone = SimulatedRobotZoneAdapter(candidate, state.runtimes[index], state.blueprints[index], index, {
          mechanisms: [for (other in 0...state.blueprints.length) if (other != index) {
            robotIndex: other,
            shapes: state.blueprints[other].linkCollisionShapes
          }],
          objects: freeObjects,
          margin: CollisionClearance.MARGIN,
          makeWorld: () -> NativeCollisionWorld(),
          grippers: candidateTools.grippers
        });
        state.zones.push(zone);
        candidate.addStepObserver(zone);
      }
    }
  }

  static function attachStepObservers(input:SimulationBuildInput, state:CandidateBuildState, simSession:SimSession,
      candidate:Simulation):Void {
    // Cameras image the scene as it is drawn, at their robots' live poses.
    if (input.session != null) {
      final built = SimulatedCameras(input.host, input.scene, candidate, state.runtimes, state.blueprints,
        input.session.robotSensors);
      if (built.empty()) {
        built.dispose();
      } else {
        state.cameras = built;
        candidate.addStepObserver(built);
      }
    }
    var supplied = false;
    for (blueprint in state.blueprints) {
      if (blueprint.cylinderDrives.length > 0) supplied = true;
    }
    if (supplied) {
      final supplies = SimulatedFluidSupplies(candidate, simSession, [
        for (index in 0...state.blueprints.length) {
          runtime: state.runtimes[index],
          blueprint: state.blueprints[index]
        }
      ]);
      candidate.addStepObserver(supplies);
      state.fluidSupplies = supplies;
    }
  }

  /** Authored CAD pieces use the same source as robot links, centred on the scene body. */
  static function projectEnvironmentShape(project:Null<ProjectDocumentSession>, id:String):Null<SimShape> {
    if (project == null) return null;
    final definition = project.projectAssemblyDefinition;
    if (definition == null) return null;
    final occurrences = [for (item in definition.occurrences) if (id == project.assemblySceneId(item.id)) item];
    if (occurrences.length == 0) return null;
    if (occurrences.length != 1) throw "Environment body has ambiguous CAD identity: " + id;
    final occurrence = occurrences[0];
    final components = [for (item in definition.definitions) if (item.id == occurrence.definition) item];
    if (components.length != 1) throw "Environment body has no unique CAD component: " + id;
    final component = components[0];
    if (component.collisionHulls == null) return null;
    final physical = project.projectPhysical;
    final center = project.assemblyPreviewCenter(occurrence.definition);
    if (physical == null || center == null) throw "Environment body has no CAD collision frame: " + id;
    final source = AssemblyPhysical.collisionPieces(occurrence.id, component, null);
    final pieces = [
      for (vertices in source) [for (i in 0...vertices.length)(vertices[i] - center[i % 3]) * physical.metresPerUnit]
    ];
    return pieces.length == 1 ? SimShape.convex(pieces[0]) : SimShape.compoundConvex(pieces);
  }

  /**
   * A CAD part's mass properties in its free body's frame: the part frame, translated to the preview centre the body's
   * hull is built around. The tensor is centroidal, from the resolved kg m^2 inertia or the unit-density one, scaled
   * to the body's mass.
   */
  static function projectInertial(session:Null<ProjectDocumentSession>, id:String,
      mass:Float):Null<SimInertialProperties> {
    final definition = session?.projectAssemblyDefinition;
    final physical = session?.projectPhysical;
    if (session == null || definition == null || physical == null) return null;
    for (occurrence in definition.occurrences) {
      if (id == session.assemblySceneId(occurrence.id)) {
        for (part in physical.parts) {
          if (part.id == occurrence.definition) {
            final centre = session.assemblyPreviewCenter(occurrence.definition);
            if (centre == null) throw "Dynamic project part has no preview centre: " + id;
            return cadInertial(part, centre, physical.metresPerUnit, mass);
          }
        }
      }
    }
    return null;
  }

  static function cadInertial(part:AssemblyPhysicalPart, centre:Array<Float>, metresPerUnit:Float,
      mass:Float):SimInertialProperties {
    if (!Math.isFinite(mass) || mass <= 0) throw 'Dynamic CAD part "${part.id}" needs a positive mass';
    final center = [for (axis in 0...3)(part.centerOfMass[axis] - centre[axis]) * metresPerUnit];
    final resolved = part.physicalInertiaKgM2;
    final resolvedMass = part.physicalMassKg;
    var tensor:Array<Float>;
    if (resolved != null && resolvedMass != null) {
      tensor = [for (value in resolved) value * mass / resolvedMass];
    } else {
      final baseMass = part.volume * part.density * Math.pow(metresPerUnit, 3);
      final factor = part.density * Math.pow(metresPerUnit, 5) * mass / baseMass;
      tensor = [for (value in part.inertia) value * factor];
    }
    return SimInertialProperties(center, tensor);
  }
}
