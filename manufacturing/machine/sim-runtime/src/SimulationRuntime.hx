package materia.machine.sim.runtime;

import RobotKitRuntime;
import materia.machine.process.AssemblyToolRuntimes;
import materia.machine.process.BeltVisuals;
import materia.machine.process.CableChainVisuals;
import materia.machine.sim.runtime.RobotSources.PreparedRobotModel;
import materia.machine.sim.runtime.RobotSources.SimulationRobotSource;
import materia.machine.sim.runtime.RuntimePresentationSnapshot.PresentationSnapshotOptions;
import materia.machine.sim.runtime.RuntimePresentationSnapshot.RuntimePhysicsFrame;
import materia.machine.sim.runtime.RuntimePresentationSnapshot.SimulationRobotVisual;
import materia.machine.sim.runtime.SimulationEnvironmentBuilder.AssemblyVisual;
import materia.machine.sim.runtime.SimulationEnvironmentBuilder.BuiltSimulationCandidate;
import materia.motion.robot.ProgramPlanner;
import materia.process.session.AssemblyRobot.AssemblyPart;
import materia.process.session.CellSignals;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionSessionProvider;
import materia.process.session.SessionWorldBinding;
import materia.process.simulation.SimulatedWelder;
import materia.process.simulation.SimulationWelderSupply;
import materia.project.scene.ProjectLoadControl;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.core.Robot;
import materia.robot.core.RobotId;
import materia.robot.core.RobotStatus;
import materia.robot.core.StopMode;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedFluidSupplies;
import materia.robot.simulation.SimulatedRobotZoneAdapter;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationSpace;
import materia.robot.world.RobotWorld;
import materia.robot.world.WorldSnapshot;
import materia.scene.SceneRenderer;
import materia.sim.SimObject;
import materia.sim.SimSession;
import materia.sim.SimulationCheck;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.PreviewPerformanceTrace.SimulationTraceSource;
import materia.sim.runtime.SessionBuild.SessionEntry;
import materia.sim.runtime.SessionCapabilities.SessionOwnerThread;
import materia.sim.runtime.SessionCapabilities.SessionPhysicsPresentation;
import materia.sim.runtime.SessionCapabilities.SessionPlanAhead;
import materia.sim.runtime.SessionCapabilities.SessionRetry;
import materia.sim.runtime.SessionCapabilities.SessionRunState;
import materia.sim.runtime.SessionCapabilities.SessionStopSafety;
import materia.sim.runtime.SessionCapabilities.SessionTraceStatus;
import materia.sim.runtime.SessionCapabilities.SessionVirtualDeviceWait;
import materia.sim.runtime.SessionCapabilities.SessionVirtualDevices;
import materia.sim.runtime.SessionCapabilities.SessionWallClock;
import materia.sim.runtime.SessionMember;
import materia.sim.runtime.SessionRetirement;
import materia.sim.runtime.SessionRetirement.SessionRetirementPoint;
import materia.sim.runtime.SessionParticipant;
import materia.sim.runtime.SessionProvider;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.runtime.SimulationParticipantHost;
import materia.sim.runtime.SimulationPoseVisual;
import materia.toolpath.motion.CncSessionProvider;
import std.Int64;
import std.Observable;
import std.collections.ReadonlyArray;
import std.thread.Guarded;
import std.time.Clock;
#if !wasm
import std.thread.Semaphore;
import std.thread.Thread;
#end

typedef RobotStateDiagnostic = {
  var robotId:String;
  var sequence:String;
  var timestampNs:String;
  var q:Array<Float>;
  var dq:Array<Float>;
  var effort:Array<Float>;
  var mode:Int;
  var fault:Int;
}

typedef RobotFaultDiagnostic = {
  var robotId:String;
  var code:Int;
  var message:String;
  var fatal:Bool;
}

typedef RobotDiagnostic = {
  var id:String;
  var status:String;
  var state:Null<RobotStateDiagnostic>;
  var fault:Null<RobotFaultDiagnostic>;
}

typedef RobotWorldDiagnostic = {
  var status:String;
  var sequence:Int;
  var topologyRevision:Int;
  var timestampNs:String;
  var robots:Array<RobotDiagnostic>;
}

typedef RuntimeWorld = RobotWorld;

private class SimulationPlaybackState {
  public var stop = false;
  public var commands:Array<() -> Void> = [];
  public var failure:Null<String> = null;
  public var frame:Null<RuntimePresentationSnapshot> = null;

  public function new() {}
}

/**
 * Owns the one shared simulation of a host's scene, attached to its robot world: a SimKit session in which the
 * robots, the environment props, and any people take part. It needs no window or widgets, so desktop, command-line
 * and test hosts run the same simulation; a host supplies its scene and project through `SimulationSceneHost` and
 * `SimulationProjectHost`.
 */
class SimulationRuntime implements Observable implements SimulationParticipantHost implements SimulationTraceSource implements std.Disposable {
  public static inline final DETERMINISTIC:Int = 0;
  public static inline final MUJOCO:Int = 1;
  static inline final SIGNALS_ID = SimulationEnvironmentBuilder.SIGNALS_ID;
  /** Most ticks one pump runs; a slower owner loses simulation time instead of bursting. */
  static inline final MAX_TICKS_PER_PUMP:Int = 5;

  /** Cancels active robot motion planners and waits for their worker threads to exit cleanly. */
  public static function shutdownPlanners():Void {
    _ = ProgramPlanner.shutdown();
  }

  /** Validates prepared robot models against `RobotRuntimeCompiler`, throwing the first issue. */
  public static function validateRobotModels(models:Array<PreparedRobotModel>):Void {
    for (robot in models) {
      final issues = RobotRuntimeCompiler.validate(robot.model, robot.profile);
      if (issues.length > 0) throw issues[0].code + ": " + issues[0].message;
    }
  }

  /** Creates a new standalone robot world for hosts that do not import `materia.robot.world`. */
  public static function createDefaultWorld():RobotWorld return RobotWorld();

  public final world:RobotWorld;
  /** Supply selection belongs to the cell, while its authored mission stays unchanged. */
  public var virtualWelder:Bool = false;
  public var virtualNutrunner:Bool = false;
  var virtualDevicePrepared:Bool = false;
  public var welderSupplyFactory:Null<(SimulatedWelder) -> SimulationWelderSupply> = null;
  /** The host provides a live GPU renderer; each simulation epoch owns its scene executor. */
  public var laserRendererFactory:Null<() -> SceneRenderer> = null;
  /** The host's process providers for a scene simulated without a project. */
  public var defaultProviders:() -> Array<SessionProvider> = () -> [];
  public private(set) var appliedRevision:Int = 0;
  public private(set) var appliedDocumentRevision:Int = -1;
  public private(set) var appliedEnvironmentRevision:Int = -1;
  public private(set) var backend:Int;
  public private(set) var appliedBackend:Int = -1;
  public private(set) var fidelity:SimulationFidelity = SimulationFidelity.Physical;
  public private(set) var appliedFidelity:SimulationFidelity = SimulationFidelity.Physical;
  public private(set) var timestep:Float = 0.01;
  public private(set) var appliedTimestep:Float = -1.0;
  public private(set) var error:Null<String> = null;
  public private(set) var collisionWarnings:Array<String> = [];
  var space:Null<SimulationSpace> = null;
  var simulation:Null<Simulation> = null;
  var simulatedIds:Array<String> = [];
  var ownedRobots:Array<Robot> = [];
  var detachedPreparedRobots:Null<Array<Robot>>;
  var preparationOnly = false;
  var simulatedLinks:Array<Array<String>> = [];
  var simulatedObjects:Array<{id:String, object:SimObject}> = [];
  /** Robot zone monitors own native collision worlds; they go with their simulation. */
  var zoneMonitors:Array<SimulatedRobotZoneAdapter> = [];
  /** The robots' simulated cameras, when any robot carries one. */
  var cameras:Null<SimulatedCameras> = null;
  /** The cell's air and oil supplies, or null when no simulated cylinder has one. */
  var fluidSupplies:Null<SimulatedFluidSupplies> = null;
  var toolRuntimes:Null<AssemblyToolRuntimes> = null;
  var beltVisuals:Array<BeltVisuals> = [];
  var cableChainVisuals:Array<CableChainVisuals> = [];
  /** The project's wheeled assembly's drive, when it has one. */
  var mobile:Null<MobileBase> = null;
  /** The editor scene the live session was built from, whose worker objects it hides while it is live. */
  var visualsScene:Null<SimulationSceneHost> = null;
  /** The members the providers built for the live session, in feed order. */
  var entries:Array<SessionEntry> = [];
  /** Everything that follows the session's lifecycle, in the order it is fed. */
  var members:Array<SessionMember> = [];
  /** The members that also advance on the wall clock, in feed order. */
  var wallClocks:Array<SessionWallClock> = [];
  var assemblyParts:Array<AssemblyVisual> = [];
  var running:Bool = false;
  /** Desktop playback owns its ticks on a worker; headless callers keep explicit stepping. */
  public var backgroundPacing:Bool = false;
  final playbackState = Guarded(SimulationPlaybackState());
  var playbackActive = false;
  var retirementFrame:Null<RuntimePresentationSnapshot>;
  var presentedPlaybackRevision = -1;
  #if !wasm
  var playbackDone:Null<Semaphore>;
  #end
  /** Wall-clock stamp of the previous pump, or negative when pacing restarts. */
  var pumpStamp:Float = -1.0;
  var presentAssemblyPhysics:Bool = false;
  var presentationEpoch:Int = 0;
  final participants:Array<SessionParticipant> = [];
  var participantRevision:Int = 0;
  var appliedParticipantRevision:Int = -1;

  final defaults:ReadonlyArray<SimulationDomainContributor>;
  var domains:ReadonlyArray<SimulationDomainContributor> = [];

  public function new(world:RobotWorld, backend:Int = DETERMINISTIC, ?contributors:Array<SimulationDomainContributor>) {
    defaults = contributors == null ? [] : contributors.copy();
    this.world = world;
    this.backend = DETERMINISTIC;
    setBackend(backend);
  }

  public function setBackend(value:Int):Bool {
    if (value != DETERMINISTIC && value != MUJOCO) throw "Unsupported simulation backend";
    if (backend == value) return false;
    backend = value;
    return true;
  }

  public function backendName():String return backend == MUJOCO ? "MuJoCo" : "Deterministic";
  public function userBackendName():String return backend == MUJOCO ? "MuJoCo" : "Test backend";

  public function setTimestep(value:Float):Bool {
    if (!Math.isFinite(value) || value <= 0) throw "Simulation timestep must be finite and positive";
    if (timestep == value) return false;
    timestep = value;
    return true;
  }

  public function setFidelity(value:SimulationFidelity):Bool {
    if (value != SimulationFidelity.Physical && value != SimulationFidelity.Ideal)
      throw "Dynamics preview requires Physical or Ideal";
    if (fidelity == value) return false;
    fidelity = value;
    return true;
  }

  /** Why the open project cannot be previewed at `level`, or null when it can. */
  public function previewBlock(level:SimulationFidelity, session:SimulationProjectHost):Null<String>
    return SimulationEnvironmentBuilder.previewBlock(backend, level, session, jointTitle);

  /** How messages to the user name a rotary joint. */
  function jointTitle(id:String):String return id;

  public function fidelityLabel():String {
    final active = activeSession();
    if (active != null) return SimulationCheck.label(active.fidelity);
    return backend == DETERMINISTIC ? "Test" : SimulationCheck.label(fidelity);
  }

  /** Whether the scene, the robots' document or a setting has changed since the live session was built. */
  public function changedSince(documentRevision:Int, scene:SimulationSceneHost):Bool return appliedDocumentRevision
    != documentRevision || appliedEnvironmentRevision != scene.environmentRevision
    || appliedBackend != backend || appliedTimestep != timestep || appliedParticipantRevision != participantRevision
    || appliedFidelity != fidelity;

  /** Adds a participant to every session built from the next rebuild on. */
  public function addParticipant(participant:SessionParticipant):Void {
    if (participants.contains(participant)) return;
    participants.push(participant);
    participantRevision++;
    refreshMembers();
  }

  /**
   * Removes a participant from the next rebuild on. It leaves the live session
   * now; a body it placed there stays, unmoving, until that rebuild.
   */
  public function removeParticipant(participant:SessionParticipant):Void {
    if (!participants.remove(participant)) return;
    participant.leave();
    participantRevision++;
    refreshMembers();
  }

  /** Rebuilds the list every tick walks, so the tick itself allocates nothing. */
  function refreshMembers():Void {
    members = [for (entry in entries) entry.member];
    for (participant in participants) members.push(participant);
    wallClocks = [for (member in members) if ((member is SessionWallClock)) member];
  }

  /** Tells every member that follows the realtime run whether it runs. */
  function setMembersRunning(on:Bool):Void {
    for (member in members) {
      if ((member is SessionRunState)) member.setRunning(on);
    }
  }

  /** Whether a member must run on this owner's thread rather than in background playback. */
  function membersNeedOwnerThread():Bool {
    for (member in members) {
      if ((member is SessionOwnerThread) && member.needsOwnerThread()) {
        return true;
      }
    }
    return false;
  }

  function advanceMembers(seconds:Float):Void for (member in wallClocks) member.advance(seconds);

  /** The cell's wired controller signals in the live session, or null when it has none. */
  public function signalBus():Null<CellSignals> {
    for (member in membersOf(SIGNALS_ID)) {
      return member as? CellSignals ?? throw Exception("Expected CellSignals session member");
    }
    return null;
  }

  /** The live session's members provider `id` added, in feed order. */
  public function membersOf(id:String):Array<SessionMember>
    return [for (entry in entries) if (entry.id == id) entry.member];

  /** Builds the complete candidate before changing any live world adapter. */
  public function build(robots:SimulationRobotSource,
      scene:SimulationSceneHost,
      ?session:SimulationProjectHost,
      publishVisuals:Bool = true,
      ?control:ProjectLoadControl,
      ?preparedModels:Array<PreparedRobotModel>):Bool {
    var built:Null<BuiltSimulationCandidate> = null;
    try {
      final candidate = SimulationEnvironmentBuilder.buildCandidate({
        host: this,
        domains: session == null ? defaults : session.domains(),
        robots: robots,
        scene: scene,
        session: session,
        control: control,
        preparedModels: preparedModels,
        world: world,
        simulatedIds: simulatedIds,
        participants: participants,
        backend: backend,
        fidelity: fidelity,
        timestep: timestep,
        appliedRevision: appliedRevision,
        virtualWelder: virtualWelder,
        virtualNutrunner: virtualNutrunner,
        welderSupplyFactory: welderSupplyFactory,
        laserRendererFactory: laserRendererFactory,
        defaultProviders: defaultProviders
      });
      built = candidate;
      control?.throwIfCancelled();
      installCandidate(candidate, robots, scene, publishVisuals);
      return true;
    } catch (failure:Exception) {
      error = '$failure';
      built?.disposeOnFailure();
      return false;
    }
  }

  function installCandidate(candidate:BuiltSimulationCandidate, source:SimulationRobotSource,
      scene:SimulationSceneHost, publishVisuals:Bool):Void {
    final previousSimulation = simulation;
    final previousSpace = space;
    // Finish the old mission's planning before retiring its native worlds.
    final previousEntries = entries;
    SessionRetirement.retire(previousEntries, SessionRetirementPoint.ReplaceBeforeWorld);
    final previousIds = simulatedIds.copy();
    final previousRobots:Array<Robot> = [];
    for (id in previousIds) {
      final detached = world.detach(id);
      if (detached != null) previousRobots.push(detached);
    }
    final attached:Array<String> = [];
    try {
      for (robot in candidate.robots) {
        world.attach(robot);
        attached.push(robot.id());
      }
    } catch (failure:Exception) {
      for (id in attached) world.detach(id);
      for (robot in previousRobots) world.attach(robot);
      throw failure;
    }
    // Nothing below can fail: participants move to the new session, which
    // then starts if the old one was running.
    for (participant in participants) participant.join(candidate.space.session);
    pumpStamp = -1.0;
    timestep = candidate.timestep;
    domains = candidate.domains;
    simulation = candidate.simulation;
    virtualDevicePrepared = false;
    space = candidate.space;
    simulatedIds = [for (robot in candidate.robots) robot.id()];
    ownedRobots = [for (robot in candidate.robots)(robot:Robot)];
    simulatedLinks = candidate.links;
    simulatedObjects = candidate.objects;
    visualsScene = scene;
    for (visual in beltVisuals) visual.reset();
    for (visual in cableChainVisuals) visual.reset();
    beltVisuals = candidate.beltVisuals;
    cableChainVisuals = candidate.cableChainVisuals;
    SessionRetirement.retire(previousEntries, SessionRetirementPoint.ReplaceAfterInstall);
    entries = candidate.build.members();
    final previousZones = zoneMonitors;
    zoneMonitors = candidate.zones;
    cameras?.dispose();
    cameras = candidate.cameras;
    final cellCameras = cameras;
    for (member in membersOf(MissionSessionProvider.ID)) {
      final program = member as? MissionPlayer ?? throw Exception("Expected MissionPlayer session member");
      program.perception.trigger = cellCameras?.trigger;
    }
    fluidSupplies = candidate.fluidSupplies;
    toolRuntimes = candidate.toolRuntimes;
    mobile = candidate.mobile;
    refreshMembers();
    assemblyParts = candidate.assemblyParts;
    appliedRevision++;
    appliedDocumentRevision = source.documentRevision();
    appliedEnvironmentRevision = scene.environmentRevision;
    appliedBackend = backend;
    appliedFidelity = fidelity;
    appliedTimestep = timestep;
    appliedParticipantRevision = participantRevision;
    error = null;
    collisionWarnings = candidate.warnings;
    presentAssemblyPhysics = running;
    presentationEpoch++;
    if (publishVisuals) {
      for (domain in domains) domain.showAuthored(scene, false);
    }
    SessionRetirement.retire(previousEntries, SessionRetirementPoint.ReplaceAfterVisuals);
    SimulationEnvironmentBuilder.releaseSpace(previousSpace, previousSimulation);
    for (zone in previousZones) zone.dispose();
    for (robot in previousRobots) robot.close();
  }

  /** Custom participants, character visuals, and GPU laser profilers retain their owner-thread lifecycle. */
  public function supportsBackgroundBuild(scene:SimulationSceneHost, ?session:SimulationProjectHost):Bool
    return participants.length == 0 && SimulationEnvironmentBuilder.supportsBackgroundBuild(scene, session,
      session == null ? defaults : session.domains());

  /** Prepare in a separate world, preserving the live simulation until installation. */
  public function preparationTarget():SimulationRuntime {
    final target = SimulationRuntime(RobotWorld(), backend, [for (domain in defaults) domain]);
    target.setTimestep(timestep);
    target.setFidelity(fidelity);
    target.appliedRevision = appliedRevision;
    target.preparationOnly = true;
    target.virtualWelder = virtualWelder;
    target.virtualNutrunner = virtualNutrunner;
    target.welderSupplyFactory = welderSupplyFactory;
    target.laserRendererFactory = laserRendererFactory;
    target.defaultProviders = defaultProviders;
    return target;
  }

  /** Release logical-world ownership on the builder before publishing its result. */
  public function detachPreparedRobots():Void {
    final detached = [];
    for (id in simulatedIds) {
      final robot = world.detach(id);
      if (robot == null) throw 'Prepared robot "$id" is unavailable';
      detached.push(robot);
    }
    detachedPreparedRobots = detached;
    world.close();
  }

  /** Called on the UI thread after preparation has finished; transport keeps this object's identity. */
  public function installPrepared(prepared:SimulationRuntime, scene:SimulationSceneHost):Void {
    for (id in prepared.simulatedIds) {
      if (world.robot(id) != null && !simulatedIds.contains(id)) {
        throw 'Robot "$id" is remote and read-only';
      }
    }
    final readySpace = prepared.space;
    if (readySpace == null) throw "Prepared simulation has no native world";
    readySpace.session.stop(); // Return the prepared native world to this thread.
    final robots = prepared.detachedPreparedRobots;
    if (robots == null || robots.length != prepared.simulatedIds.length) {
      throw "Prepared robots were not released by their builder";
    }
    clear();
    for (robot in robots) world.attach(robot);
    fidelity = prepared.fidelity;
    appliedFidelity = prepared.appliedFidelity;
    space = prepared.space;
    domains = prepared.domains;
    simulation = prepared.simulation;
    simulatedIds = prepared.simulatedIds;
    ownedRobots = prepared.ownedRobots;
    simulatedLinks = prepared.simulatedLinks;
    simulatedObjects = prepared.simulatedObjects;
    zoneMonitors = prepared.zoneMonitors;
    cameras = prepared.cameras;
    cameras?.install(this, scene);
    prepared.cameras = null;
    fluidSupplies = prepared.fluidSupplies;
    prepared.fluidSupplies = null;
    beltVisuals = prepared.beltVisuals;
    cableChainVisuals = prepared.cableChainVisuals;
    entries = [for (entry in prepared.entries) {
      (entry.member is SessionWorldBinding) ? SessionEntry(entry.id, entry.member.inWorld(world), entry.slot)
        : entry;
    }];
    mobile = prepared.mobile;
    visualsScene = scene;
    assemblyParts = prepared.assemblyParts;
    appliedRevision = prepared.appliedRevision;
    appliedDocumentRevision = prepared.appliedDocumentRevision;
    appliedEnvironmentRevision = prepared.appliedEnvironmentRevision;
    appliedBackend = prepared.appliedBackend;
    timestep = prepared.timestep;
    appliedTimestep = prepared.appliedTimestep;
    appliedParticipantRevision = participantRevision;
    collisionWarnings = prepared.collisionWarnings;
    virtualDevicePrepared = false;
    presentAssemblyPhysics = false;
    pumpStamp = -1.0;
    error = null;
    presentationEpoch++;
    refreshMembers();
    for (domain in domains) domain.showAuthored(scene, false);
    prepared.space = null;
    prepared.simulation = null;
    prepared.simulatedIds = [];
    prepared.entries = [];
    prepared.refreshMembers();
    prepared.detachedPreparedRobots = null;
  }

  static function prepareAssemblyVisual(part:AssemblyPart):AssemblyVisual
    return SimulationEnvironmentBuilder.prepareAssemblyVisual(part);

  /** Advances the simulation one tick. Read what it produced with `snapshot()`. */
  public function step(?timestampNs:Int64):Void {
    final active = space;
    if (active == null) throw "Apply the pending simulation configuration first";
    if (running) throw "Stop realtime simulation before deterministic stepping";
    advanceMembers(active.session.fixedTimestep());
    feedMembers();
    presentMembers();
    stepSession(active.session, timestampNs, false);
    presentAssemblyPhysics = true;
  }

  /** Preserve a participant's specific rejection when the shared clock can report only a backend failure. */
  function stepSession(session:SimSession, timestamp:Null<Int64>, paced:Bool):Void {
    try {
      if (paced) session.stepPaced();
      else session.step(timestamp ?? Int64.ofInt(0));
    } catch (failure:Exception) {
      final robots = simulation;
      if (robots != null) {
        final rejected = robots.rejection();
        if (rejected != RobotKitRuntimeConstants.RK_OK)
          throw 'RobotKit rejected the shared simulation tick with status $rejected: $failure';
      }
      throw failure;
    }
  }

  /** Every robot's latest observation. Built on request: stepping does not need it. */
  public function snapshot():WorldSnapshot return world.snapshot();

  public function start():Void {
    final active = space;
    if (active == null) throw "Apply the pending simulation configuration first";
    if (!running) {
      pumpStamp = -1.0;
      presentationEpoch++;
    }
    running = true;
    presentAssemblyPhysics = true;
    setMembersRunning(true);
    #if !wasm
    if (backgroundPacing && !playbackActive && !membersNeedOwnerThread() && participants.length == 0) {
      startPlayback();
    }
    #end
  }

  public function stop():Void {
    stopPlayback();
    final active = space;
    active?.session?.stop();
    running = false;
    pumpStamp = -1.0;
    setMembersRunning(false);
    for (member in members) {
      if ((member is SessionStopSafety)) member.makeSafe();
    }
    if (presentAssemblyPhysics) presentationEpoch++;
    presentAssemblyPhysics = false;
    for (member in members) {
      if ((member is SessionPhysicsPresentation)) member.presentPhysics(false);
    }
  }

  public function reset():Bool {
    final active = space;
    if (active == null) return false;
    stopPlayback();
    active.session.stop();
    // Members stop what they run while the robots' runtimes still answer; the session's reset starts them over.
    for (member in members) member.beforeReset();
    active.session.reset();
    virtualDevicePrepared = false;
    running = false;
    presentAssemblyPhysics = false;
    setMembersRunning(false);
    pumpStamp = -1.0;
    // The session's own reset has restored its objects and actors; what lives beside it follows.
    for (member in members) member.reset();
    for (visual in beltVisuals) visual.reset();
    for (visual in cableChainVisuals) visual.reset();
    cameras?.reset();
    presentMembers();
    presentationEpoch++;
    return true;
  }

  public function isRunning():Bool return running;

  /** Operator changes execute between ticks on their playback owner. */
  public function control(action:() -> Void):Void {
    if (!playbackActive) {
      action();
      return;
    }
    playbackState.withVoid(s -> s.commands.push(action));
  }

  /** Latch an emergency stop on every robot in this shared simulated cell. */
  public function emergencyStop():Bool {
    if (simulation == null || simulatedIds.length == 0) return false;
    for (id in simulatedIds) {
      emergencyStopRobot(id);
    }
    return true;
  }

  public function traceStatuses():Array<SessionTraceStatus>
    return [for (member in membersOf(MissionSessionProvider.ID)) member as? MissionPlayer
      ?? throw Exception("Expected MissionPlayer session member")];

  /** Emergency stop one simulated robot by its world ID. */
  public function emergencyStopRobot(id:RobotId):Bool {
    final robot = simulation == null || !simulatedIds.contains(id) ? null : world.robot(id);
    if (robot == null) return false;
    robot.stop(StopMode.Emergency);
    for (member in membersOf(MissionSessionProvider.ID)) {
      final program = member as? MissionPlayer ?? throw Exception("Expected MissionPlayer session member");
      if (program.robotId() == id) program.emergencyStopped();
    }
    return true;
  }

  /**
   * Restarts the project's G-code job at `line` after an operator stop: the machine's emergency stop or fault is
   * reset first, so the restart runs once the machine is ready.
   */
  public function restartToolpath(line:Int):Bool {
    final player = CncSessionProvider.toolpath(this);
    if (player == null || !player.canRestart() || !resetRobotSafety(player.robotId())) return false;
    return player.restartFromLine(line);
  }

  /** The occurrence ids of the cell's simulated air and oil supplies. */
  public function fluidSupplyIds():Array<String> return fluidSupplies?.supplies() ?? [];

  /**
   * Sets a simulated supply's gauge pressure, Pa (zero for a lost supply): every cylinder it feeds loses force in
   * proportion and its pressure switches see it after the next tick. A session reset restores the rated pressure.
   */
  public function setFluidSupplyPressure(supply:String, pressurePa:Float):Void {
    final supplies = fluidSupplies;
    if (supplies == null) throw "This simulation has no fluid supply";
    supplies.setPressure(supply, pressurePa);
  }

  @:borrowed public function simulatedCameras():Null<SimulatedCameras> return cameras;

  /** Runs on whichever thread owns the ticks, so it finds the robot here: `world` answers only its own thread. */
  function resetRobotSafety(id:RobotId):Bool {
    final index = simulation == null ? -1 : simulatedIds.indexOf(id);
    if (index < 0) return false;
    final robot = ownedRobots[index];
    final safety = robot.snapshot().safety;
    if (safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP) {
      robot.resetSafety();
    }
    return true;
  }

  function failedMembers():Array<SessionRetry>
    return [for (member in members) if ((member is SessionRetry) && member.failedRobot() != null) member];

  /** Whether `retryFailedStep` has one failed program to retry, whichever robot runs it. */
  public function canRetryFailedStep():Bool return simulation != null && failedMembers().length == 1;

  /** Reset only the robot whose step failed, then ask its member to retry that step. */
  public function retryFailedStep():Bool {
    final failed = failedMembers();
    if (failed.length != 1 || simulation == null) return false;
    final resume = playbackActive;
    if (resume) {
      stopPlayback();
      final active = space;
      active?.session?.stop();
    }
    final failedId = failed[0].failedRobot();
    if (failedId == null || !resetRobotSafety(failedId)) return false;
    final retried = failed[0].retryFailedStep();
    if (resume) start();
    return retried;
  }

  public function beltDisplayUpdates():Int return beltVisuals.fold(0, (count, visual) -> count + visual.updates);
  public function cableChainDisplayUpdates():Int
    return cableChainVisuals.fold(0, (count, visual) -> count + visual.updates);
  /** The drive of the project's wheeled assembly, for twist commands; null when it has none. */
  public function mobileBase():Null<MobileBase> return mobile;

  /**
   * Runs the realtime simulation from the owner's loop: the ticks that the
   * wall time since the last pump has made due, each fed to the session's
   * members before it runs. Members are fed on the simulation clock, one call
   * per tick, so a slow frame cannot starve them of motion.
   */
  public function pump():Void {
    if (retirementFrame != null) return;
    if (playbackActive) {
      final snapshot = playbackState.with(s -> {failure: s.failure, frame: s.frame});
      final failure = snapshot.failure;
      final frame = snapshot.frame;
      if (failure != null) {
        stop();
        error = failure;
        return;
      }
      if (frame != null && frame.revision != presentedPlaybackRevision) {
        // Logical-world events and subscribed streams remain on their UI owner.
        world.pump();
        for (robot in ownedRobots) robot.streams();
        world.pump();
        presentMembers(frame);
        presentedPlaybackRevision = frame.revision;
      }
      return;
    }
    try pumpOwner(true) catch (failure:Exception) {
      stop();
      error = "Physics playback stopped: " + '$failure';
    }
  }

  function pumpOwner(present:Bool):Void {
    final active = space;
    if (active == null || !running) return;
    final now = Clock.unixTime();
    final elapsed = pumpStamp < 0.0 ? 0.0 : Math.max(0.0, now - pumpStamp);
    pumpStamp = now;
    advanceMembers(elapsed);
    final due = active.session.dueTicks(Int64.fromFloat(elapsed * 1.0e9), MAX_TICKS_PER_PUMP);
    runOwnerTicks(due, present);
  }

  /**
   * Runs `count` realtime ticks and presents once, as a frame of the running simulation does. Separate from `pump`
   * so the cost of a frame can be measured without waiting on the wall clock.
   */
  public function runTicks(count:Int):Void {
    if (playbackActive) throw "Background playback owns the simulation ticks";
    runOwnerTicks(count, true, true);
  }

  function runOwnerTicks(count:Int, present:Bool, deterministic:Bool = false):Void {
    final active = space;
    if (active == null || !running) return;
    for (_ in 0...count) {
      if (deterministic) advanceMembers(active.session.fixedTimestep());
      feedMembers();
      stepSession(active.session, null, true);
    }
    if (present && count > 0) presentMembers();
  }

  #if !wasm
  function startPlayback():Void {
    final active = space;
    if (active == null) throw "Apply the pending simulation configuration first";
    final initialFrame = captureOwnerSnapshot();
    playbackState.withVoid(s -> {
      s.frame = initialFrame;
      s.stop = false;
      s.failure = null;
    });
    playbackDone = Semaphore();
    playbackActive = true;
    final done = playbackDone;
    Thread.spawn("SimulationRuntime", () -> {
      defer done.release();
      try {
        active.session.stop(); // Transfer the prepared world to the playback owner.
        var previous = -1;
        while (true) {
          final batch = playbackState.with(s -> {
            final out = {stop: s.stop, commands: s.commands};
            s.commands = [];
            out;
          });
          for (command in batch.commands) command();
          if (batch.stop) break;
          pumpOwner(false);
          final revision = Int64.toInt(active.session.stepIndex());
          if (revision != previous) {
            final frame = captureOwnerSnapshot();
            playbackState.withVoid(s -> s.frame = frame);
            previous = revision;
          }
          Clock.sleep(0.001);
        }
      } catch (failure:Exception) {
        playbackState.withVoid(s -> s.failure = '$failure');
      }
    });
  }
  #end

  function stopPlayback():Void {
    #if !wasm
    if (!playbackActive) return;
    playbackState.withVoid(s -> s.stop = true);
    final done = playbackDone;
    done?.acquire();
    playbackDone = null;
    playbackActive = false;
    playbackState.withVoid(s -> s.frame = null);
    presentedPlaybackRevision = -1;
    #end
  }

  function feedMembers():Void {
    var devices:Null<SessionVirtualDevices> = null;
    for (member in members) {
      if (devices == null && (member is SessionVirtualDevices)) {
        devices = member;
      }
    }
    final activeSimulation = simulation;
    if (virtualWelder && !virtualDevicePrepared && activeSimulation != null && devices != null
      && devices.welderRobot() >= 0) {
      virtualDevicePrepared = activeSimulation.virtualDeviceReady(devices.welderRobot());
    }
    if (virtualNutrunner && !virtualDevicePrepared && activeSimulation != null && devices != null
      && devices.nutrunnerRobot() >= 0) {
      virtualDevicePrepared = activeSimulation.virtualDeviceReady(devices.nutrunnerRobot());
    }
    for (member in members) {
      if ((virtualWelder || virtualNutrunner) && !virtualDevicePrepared
        && (member is SessionVirtualDeviceWait)) {
        continue;
      }
      // The editor's realtime run plans a program's first plan beside the simulation; a deterministic step waits for it.
      if ((member is SessionPlanAhead)) member.setPlanAhead(running);
      member.feed();
    }
  }

  /** Publishes every member's current state to the scene, once per presented frame. */
  function presentMembers(?frame:RuntimePresentationSnapshot):Void
    SimulationPresentationCollector.presentMembers(members, presentAssemblyPhysics, frame);

  /** True in both running and paused simulation modes. */
  public function isActive():Bool return simulation != null;

  /** Where physics has a robot's link, not where the robot's device reports its joints (a machine knows only its motors). */
  public function physicalLinkPosition(robotIndex:Int, linkIndex:Int):Array<Float> {
    if (simulation == null) throw "no simulation is running";
    return simulation.linkPose(robotIndex, linkIndex).position.copy();
  }

  /** The live session, for people and other participants that join it. */
  @:borrowed public function activeSession():Null<SimSession> return space?.session;

  public function environmentObject(id:String):Null<SimObject> {
    for (item in simulatedObjects) {
      if (item.id == id) return item.object;
    }
    return null;
  }

  public function simulatedRobotIds():ReadonlyArray<String> return simulatedIds;

  /** Robot world IDs that are present in `world` but not owned by this simulation. */
  public function readOnlyRobotIds():Array<String>
    return [for (id in world.robotIds()) if (!simulatedIds.contains(id)) id];

  /** Human-readable status label for the attached robot world. */
  public function worldStatusLabel():String return switch (world.status()) {
    case RobotStatus.Disconnected:
      "World Offline";
    case RobotStatus.Connecting:
      "World Connecting";
    case RobotStatus.Ready:
      "World Ready";
    case RobotStatus.Fault:
      "World Fault";
  };

  /** Closes the attached robot world. */
  public function closeWorld():Void world.close();

  /** Diagnostic snapshot of the attached robot world and its robots for launch telemetry. */
  public function worldDiagnostics():RobotWorldDiagnostic {
    final snapshot = world.snapshot();
    final robots:Array<RobotDiagnostic> = [];
    for (id in snapshot.robotIds()) {
      final instance = world.robot(id);
      final state = snapshot.robot(id);
      final fault = instance?.fault();
      robots.push({
        id: id,
        status: instance == null ? "missing" : '${instance.status()}',
        state: state == null ? null : {
          robotId: state.id,
          sequence: '${state.sourceSequence}',
          timestampNs: '${state.sourceTimestampNs}',
          q: state.positions.toArray(),
          dq: state.velocities.toArray(),
          effort: state.efforts.toArray(),
          mode: state.mode,
          fault: state.faultCode
        },
        fault: fault == null ? null : {
          robotId: fault.id,
          code: fault.code,
          message: fault.message,
          fatal: fault.fatal
        }
      });
    }
    return {
      status: '${world.status()}',
      sequence: snapshot.sequence,
      topologyRevision: snapshot.topologyRevision,
      timestampNs: '${snapshot.sourceTimestampNs}',
      robots: robots
    };
  }

  /** Captures physics poses once, then combines them with the matching sensor streams. */
  public function capturePresentationSnapshot():RuntimePresentationSnapshot {
    if (retirementFrame != null) return retirementFrame;
    if (playbackActive) {
      final frame = playbackState.with(s -> s.frame);
      if (frame != null) return frame;
    }
    return captureOwnerSnapshot();
  }

  function captureOwnerSnapshot():RuntimePresentationSnapshot {
    return SimulationPresentationCollector.capture({
      members: members,
      world: world,
      space: space,
      simulation: simulation,
      simulatedIds: simulatedIds,
      simulatedLinks: simulatedLinks,
      ownedRobots: ownedRobots,
      simulatedObjects: simulatedObjects,
      assemblyParts: assemblyParts,
      beltVisuals: beltVisuals,
      cableChainVisuals: cableChainVisuals,
      playbackActive: playbackActive,
      presentAssemblyPhysics: presentAssemblyPhysics,
      backend: backend,
      fidelity: fidelity,
      presentationEpoch: presentationEpoch,
      createSnapshot: createSnapshot
    });
  }

  /** Constructs a presentation frame; a host overrides it to publish its own snapshot type. */
  function createSnapshot(physics:Null<RuntimePhysicsFrame>, robots:Array<SimulationRobotVisual>,
      environment:Array<SimulationPoseVisual>, actual:SimulationFidelity,
      options:PresentationSnapshotOptions):RuntimePresentationSnapshot
    return RuntimePresentationSnapshot(physics, robots, environment, actual, options);

  /**
   * The scene objects' and assembly parts' live poses, as a presentation draws them, read from the physics now
   * without pumping the robots' streams: safe from inside a tick, as a camera exposing a frame needs.
   */
  public function livePoses():Array<SimulationPoseVisual>
    return SimulationPresentationCollector.captureLivePoses(space, simulation, simulatedObjects, assemblyParts);

  public function presentedSimulationTime():Float return capturePresentationSnapshot().simulationTime;

  /** Compatibility helper; frame consumers should share capturePresentationSnapshot(). */
  public function visualState():Array<SimulationRobotVisual> return capturePresentationSnapshot().robots;
  public function environmentVisualState():Array<SimulationPoseVisual> return capturePresentationSnapshot().environment;

  /** Freeze presentation before the shutdown worker takes ownership. */
  public function beginStop():Void retirementFrame = capturePresentationSnapshot();

  /** Joins playback and physics without touching UI-owned scene or RobotWorld state. */
  public function quiesceForStop():Void {
    stopPlayback();
    space?.session?.stop();
  }

  /** A failed retirement must not leave presentation frozen or native ownership on its worker. */
  public function recoverFailedStop():Void {
    retirementFrame = null;
    stop();
  }

  /** Scene/world changes stay on their owner; blocking releases can be deferred to a worker. */
  public function clear():Void clearWithReleases(null);

  public function clearWithReleases(releases:Null<Array<() -> Void>>):Void {
    final targetReleases = releases;
    function release(action:() -> Void):Void {
      final target = targetReleases;
      if (target == null) action();
      else target.push(action);
    }
    stop();
    SessionRetirement.retire(entries, SessionRetirementPoint.ClearBeforeParticipants);
    for (participant in participants) participant.leave();
    for (visual in beltVisuals) visual.reset();
    for (visual in cableChainVisuals) visual.reset();
    beltVisuals = [];
    cableChainVisuals = [];
    SessionRetirement.retire(entries, SessionRetirementPoint.ClearAfterParticipants, releases);
    entries = [];
    final authored = visualsScene;
    if (authored != null) {
      for (domain in domains) domain.showAuthored(authored, true);
    }
    domains = [];
    visualsScene = null;
    mobile = null;
    refreshMembers();
    // A mission's programs are planned on worker threads that finish the plan they are on after they are cancelled; the
    // world they plan for goes now, so wait for them (see ProgramPlanner).
    if (!preparationOnly) release(() -> ProgramPlanner.shutdown());
    if (detachedPreparedRobots != null) {
      for (robot in detachedPreparedRobots) release(() -> robot.close());
      detachedPreparedRobots = null;
    } else {
      for (id in simulatedIds) {
        final robot = world.detach(id);
        if (robot != null) {
          final detachedRobot = robot;
          release(() -> detachedRobot.close());
        }
      }
    }
    ownedRobots = [];
    simulatedIds = [];
    simulatedLinks.truncate(0);
    simulatedObjects.truncate(0);
    assemblyParts.truncate(0);
    collisionWarnings = [];
    presentAssemblyPhysics = false;
    final retiredSpace = space;
    final retiredSimulation = simulation;
    release(() -> SimulationEnvironmentBuilder.releaseSpace(retiredSpace, retiredSimulation));
    simulation = null;
    space = null;
    retirementFrame = null;
    for (zone in zoneMonitors) zone.dispose();
    zoneMonitors = [];
    cameras?.dispose();
    cameras = null;
    fluidSupplies = null;
    toolRuntimes = null;
    appliedDocumentRevision = -1;
    appliedEnvironmentRevision = -1;
    appliedBackend = -1;
    appliedTimestep = -1;
    appliedParticipantRevision = -1;
  }

  public function dispose():Void clear();
}
