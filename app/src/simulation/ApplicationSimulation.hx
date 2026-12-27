package app.simulation;

import machinekit.ui.MachineControlModel;
import machinekit.ui.ProcessJobCapabilities.CncJobCapability;
import machinekit.ui.ProcessJobCapabilities.PrintJobCapability;
import machinekit.ui.ProcessJobCapabilities.WireCutJobCapability;
import machinekit.ui.SensorConfiguration;

import machinekit.process.assembly.BeltVisuals;
import machinekit.process.assembly.CableChainVisuals;

import machinekit.process.pressbrake.SheetStockPresentation;

import humankit.sim.WorkforceSessionProvider;
import machinekit.process.foam.WireCutSessionProvider;
import machinekit.process.pressbrake.SheetStockSessionProvider;
import machinekit.process.pressbrake.SimulatedSheetStock;
import machinekit.ui.SimulationControlSurface;
import toolpathkit.motion.CncSessionProvider;

import RobotKitRuntime;
import app.project.ProjectDocumentSession;
import app.project.ProjectSessionBuildContext;
import app.ui.EditorScene;
import app.workbench.BuiltinWorkbenches;
import machinekit.process.AssemblyToolRuntimes;
import machinekit.process.SimulationContactSurfaces;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyFrames;
import motionkit.event.EventValue;
import nativekit.sim.MotionType;
import nativekit.sim.SimContactFilter;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import processkit.session.AssemblyRobot;
import processkit.session.AssemblyRobot.AssemblyPart;
import processkit.session.CellSignals;
import processkit.session.MissionPlayer;
import processkit.session.MissionSessionProvider;
import processkit.session.ServoGravityFeedforward;
import processkit.session.SessionBuild;
import processkit.session.SessionBuild.SessionEntry;
import processkit.session.SessionCapabilities.SessionOwnerThread;
import processkit.session.SessionCapabilities.SessionPhysicsPresentation;
import processkit.session.SessionCapabilities.SessionPlanAhead;
import processkit.session.SessionCapabilities.SessionRetry;
import processkit.session.SessionCapabilities.SessionRunState;
import processkit.session.SessionCapabilities.SessionStopSafety;
import processkit.session.SessionCapabilities.SessionTimestep;
import processkit.session.SessionCapabilities.SessionVirtualDeviceWait;
import processkit.session.SessionCapabilities.SessionVirtualDevices;
import processkit.session.SessionCapabilities.SessionWallClock;
import processkit.session.SessionCapabilities.SessionWorldBinding;
import processkit.session.SessionClaim.SessionClaimKind;
import processkit.session.SessionController;
import processkit.session.SessionMember;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionParticipant;
import processkit.session.SimulatedTools;
import processkit.session.SimulatedToolsSessionProvider;
import processkit.session.SimulationAssemblyParts;
import projectkit.scene.ProjectLoadControl;
import projectkit.scene.SceneObjectData;
import robotkit.core.Robot;
import robotkit.core.SensorFrame;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedFluidSupplies;
import robotkit.simulation.SimulatedPresenceInputAdapter;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulatedRobotZoneAdapter;
import robotkit.simulation.Simulation;
import robotkit.simulation.SimulationPresentationSnapshot;
import robotkit.simulation.SimulationSpace;
import robotkit.world.RobotWorld;
import robotkit.world.WorldSnapshot;
import spatialkit.Transform3;
import std.Int64;
import std.Observable;
import std.collections.ReadonlyArray;
import std.thread.Guarded;
#if !wasm
import std.thread.Semaphore;
import std.thread.Thread;
#end

private class SimulationPlaybackState {
  public var stop = false;
  public var commands:Array<() -> Void> = [];
  public var failure:Null<String> = null;
  public var frame:Null<ApplicationPresentationSnapshot> = null;

  public function new() {}
}

typedef SimulationRobotVisual = {
  var id:String;
  var position:Array<Float>;
  var rotation:Array<Float>;
  var sensors:Array<SensorFrame>;
  var links:Array<SimulationPoseVisual>;
}
typedef SimulationPoseVisual = {
  var id:String;
  var position:Array<Float>;
  var rotation:Array<Float>;
}

/** Geometry-centred part frame, prepared once for the active simulation configuration. */
private typedef AssemblyVisual = {
  var id:String;
  var robotIndex:Int;
  var linkIndex:Int;
  var offset:materia.assembly.AssemblyRecord.AssemblyFrame;
}

/**
 * Owns the one shared editable-scene simulation attached to the application
 * world: a SimKit session in which the robots, the environment props, and any
 * people take part.
 */
class ApplicationSimulation implements Observable implements SimulationControlSurface implements SessionMembers implements std.Disposable {
  /**
   * Compound cut surfaces can legitimately generate tens of thousands of
   * contacts. Keep their solver workspace explicit and bounded.
   */
  static inline final WIRE_SOLVER_WORKSPACE_BYTES = 256 * 1024 * 1024;
  public static inline final DETERMINISTIC:Int = 0;
  public static inline final MUJOCO:Int = 1;
  static inline final SIGNALS_ID = "signals";
  static inline final TOOL_RUNTIMES_ID = "tool-runtimes";
  public final world:RobotWorld;
  /** Supply selection belongs to the cell, while its authored mission stays unchanged. */
  public var virtualWelder:Bool = false;
  public var virtualNutrunner:Bool = false;
  var virtualDevicePrepared:Bool = false;
  public var welderSupplyFactory:Null<(processkit.simulation.SimulatedWelder) -> processkit.simulation.SimulationWelderSupply>
    = null;
  /** The host provides a live GPU renderer; each simulation epoch owns its scene executor. */
  public var laserRendererFactory:Null<() -> nativekit.scene.SceneRenderer> = null;
  public private(set) var appliedRevision:Int = 0;
  public private(set) var appliedDocumentRevision:Int = -1;
  public private(set) var appliedEnvironmentRevision:Int = -1;
  public private(set) var backend:Int;
  public private(set) var appliedBackend:Int = -1;
  public private(set) var fidelity:nativekit.sim.SimulationFidelity = nativekit.sim.SimulationFidelity.Physical;
  public private(set) var appliedFidelity:nativekit.sim.SimulationFidelity = nativekit.sim.SimulationFidelity.Physical;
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
  var mobile:Null<robotkit.autonomy.mobile.MobileBase> = null;
  /** The editor scene the live session was built from, whose worker objects it hides while it is live. */
  var visualsScene:Null<EditorScene> = null;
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
  var retirementFrame:Null<ApplicationPresentationSnapshot>;
  var presentedPlaybackRevision = -1;
  #if !wasm
  var playbackDone:Null<Semaphore>;
  #end
  /** Wall-clock stamp of the previous pump, or negative when pacing restarts. */
  var pumpStamp:Float = -1.0;
  /** Most ticks one pump runs; a slower owner loses simulation time instead of bursting. */
  static inline final MAX_TICKS_PER_PUMP:Int = 5;
  var presentAssemblyPhysics:Bool = false;
  var presentationEpoch:Int = 0;
  final participants:Array<SessionParticipant> = [];
  var participantRevision:Int = 0;
  var appliedParticipantRevision:Int = -1;

  public function new(world:RobotWorld, backend:Int = DETERMINISTIC) {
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

  public function setFidelity(value:nativekit.sim.SimulationFidelity):Bool {
    if (value != nativekit.sim.SimulationFidelity.Physical && value != nativekit.sim.SimulationFidelity.Ideal)
      throw "Dynamics preview requires Physical or Ideal";
    if (fidelity == value) return false;
    fidelity = value;
    return true;
  }

  /** Why the open project cannot be previewed at `level`, or null when it can. */
  public function previewBlock(level:nativekit.sim.SimulationFidelity, session:ProjectDocumentSession):Null<String> {
    if (level != nativekit.sim.SimulationFidelity.Kinematic)
      return backend == MUJOCO ? null : "it needs the MuJoCo backend; the Test backend is only diagnostic";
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
  static function hasMovingClosure(definition:materia.assembly.AssemblyDefinition):Bool {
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

  public function fidelityLabel():String {
    final active = activeSession();
    return if (active != null) nativekit.sim.SimulationCheck.label(active.fidelity) else if (backend == DETERMINISTIC)
      "Test" else nativekit.sim.SimulationCheck.label(fidelity);
  }

  public function pending(configuration:SensorConfiguration, scene:EditorScene):Bool return appliedDocumentRevision
    != configuration.document.revision || appliedEnvironmentRevision != scene.environmentRevision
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
      if ((member is SessionOwnerThread)
        && member.needsOwnerThread()) {
        return true;
      }
    }
    return false;
  }

  function advanceMembers(seconds:Float):Void for (member in wallClocks) member.advance(seconds);

  /** The cell's wired controller signals in the live session, or null when it has none. */
  public function signalBus():Null<CellSignals> {
    for (member in membersOf(SIGNALS_ID)) {
      return member as? CellSignals
        ?? throw Exception("Expected CellSignals session member");
    }
    return null;
  }

  /** The live session's members provider `id` added, in feed order. */
  public function membersOf(id:String):Array<SessionMember> return [for (entry in entries) if (entry.id == id)
    entry.member];

  /** Retires the members of the kinds in `orders`, kind by kind in that order. */
  static function retire(retired:Array<SessionEntry>, orders:Array<Int>, ?releases:Array<() -> Void>):Void {
    for (order in orders) {
      for (entry in retired) {
        if (entry.order == order) entry.member.dispose(releases);
      }
    }
  }

  /** Builds the complete candidate before changing any live world adapter. */
  public function rebuild(configuration:SensorConfiguration,
      scene:EditorScene,
      ?session:ProjectDocumentSession,
      publishVisuals:Bool = true,
      ?control:ProjectLoadControl,
      ?preparedModels:Array<{
        id:String,
        model:robotkit.model.RobotModel,
        profile:robotkit.profile.RobotProfile,
        position:Array<Float>,
        rotation:Array<Float>
      }>):Bool {
    final workbenches = session?.workbenches() ?? BuiltinWorkbenches.standard();
    final providers = app.workbench.WorkbenchCapabilities.WorkbenchSessionProviders.collect(workbenches);
    var candidateSpace:Null<SimulationSpace> = null;
    // The session whose one topology batch is open; closing it compiles the physics model once for everything in it.
    var openTopology:Null<SimSession> = null;
    function closeTopology():Void {
      final batched = openTopology;
      if (batched == null) return;
      openTopology = null;
      batched.endTopologyUpdate();
    }
    var candidate:Null<Simulation> = null;
    final candidateRobots:Array<SimulatedRobot> = [];
    final candidateLinks:Array<Array<String>> = [];
    final candidateRobotModels:Array<robotkit.model.RobotModel> = [];
    final candidateRuntimes:Array<RobotRuntime> = [];
    final candidateBlueprints:Array<RobotRuntimeBlueprint> = [];
    final candidateZones:Array<SimulatedRobotZoneAdapter> = [];
    var candidateSupplies:Null<SimulatedFluidSupplies> = null;
    var candidateCameras:Null<SimulatedCameras> = null;
    final candidateObjects:Array<{id:String, object:SimObject}> = [];
    final candidateSheets:Array<SimulatedSheetStock> = [];
    var sheetsRegistered = false;
    final candidateAssemblyParts:Array<AssemblyVisual> = [];
    final candidateWarnings:Array<String> = [];
    final candidateBelts:Array<BeltVisuals> = [];
    final candidateChains:Array<CableChainVisuals> = [];
    var candidateBuild:Null<SessionBuild> = null;
    var candidateMobile:Null<robotkit.autonomy.mobile.MobileBase> = null;
    var candidateSignals:Null<CellSignals> = null;
    var candidateToolRuntimes:Null<AssemblyToolRuntimes> = null;
    final candidateByController = Map<String, AssemblyRobot>();
    final indexByController = Map<String, Int>();
    final heldBoxes:Array<processkit.session.MissionPlayer.FloorObstacle> = [];
    try {
      if (control != null) {
        control.throwIfCancelled();
        control.phase("Building controllers");
      }
      final models = preparedModels ?? configuration.robotModels();
      var hasWorkers = false;
      for (record in scene.records()) {
        if (record.type == "human-worker") {
          hasWorkers = true;
          break;
        }
      }
      final assembly = session?.projectAssemblyDefinition;
      final missions = session?.missions;
      if (assembly != null && session != null && missions != null
        && [for (program in missions) if (program.toolChanger != null) program].length > 0) {
        candidateToolRuntimes = AssemblyToolRuntimes(assembly, session.projectAssemblyState, missions);
      }
      final buildContext = session == null ? null : ProjectSessionBuildContext(session);
      final restContactGroup = Int64.ofInt(1); // This session contains one generated assembly.
      if (models.length == 0
        && assembly == null && participants.length == 0 && !hasWorkers) {
        throw "Nothing to simulate";
      }
      for (configured in models) {
        final id = configured.id;
        final existing = world.robot(id);
        if (existing != null && !simulatedIds.contains(id)) throw 'Robot "$id" is remote and read-only';
      }
      for (provider in providers) {
        if ((provider is SessionTimestep)) {
          final rate = provider.timestep(buildContext);
          if (rate != null) timestep = rate;
        }
      }
      // Compound wire-cut surfaces can legitimately generate thousands of
      // contacts on curved/twisted offcuts; the dual no-slip pass allocates an
      // O(nefc^2) dense AR matrix, whereas primal Newton stays O(nefc) within
      // WIRE_SOLVER_WORKSPACE_BYTES and hot-wire cutting applies no lateral
      // mechanical cutting load.
      final cutsWire = session != null && WireCutJobCapability.of(session) != null;
      final solver:Null<nativekit.sim.SimWorldOptions> = if (backend != MUJOCO) null else if (cutsWire) {
        fidelity: fidelity,
        arenaMemoryBytes: WIRE_SOLVER_WORKSPACE_BYTES,
        noslipIterations: 0
      } else {fidelity: fidelity};
      final createdSpace = SimulationSpace.create(backend, timestep, 1, solver);
      candidateSpace = createdSpace;
      candidate = Simulation.inSpace(createdSpace);
      if (session != null && session.signals.length > 0) {
        var measuredChangerInput:Null<(String,
          String) -> Null<processkit.session.CellSignals.CellSignalInputOverride>> =
          null;
        if (candidateToolRuntimes != null) {
          final changer:AssemblyToolRuntimes = candidateToolRuntimes;
          measuredChangerInput = (controller, channel) -> changer.input(controller, channel);
        }
        candidateSignals = CellSignals(session.signals, () -> createdSpace.session.simulationTime(), (controller,
          channel) -> {
            final source = candidateByController.get(controller);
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
          final target = candidateByController.get(controller);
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
          final source = candidateByController.get(controller);
          if (source == null) throw 'Signal source controller "$controller" has no runtime';
          final output = switch value {
            case Digital(on):
              robotkit.execution.ProcessEventValue.Digital(on);
            case Analog(number):
              robotkit.execution.ProcessEventValue.Analog(number);
            case Process(_, _):
              throw 'Signal "$channel" is not a controller output';
          };
          source.runtime.writeOutput(channel, output);
        }, measuredChangerInput);
      }
      final build = SessionBuild(buildContext,
        world,
        candidate,
        createdSpace.session,
        timestep,
        {
          geometry: scene,
          signals: candidateSignals,
          virtualWelder: virtualWelder,
          virtualNutrunner: virtualNutrunner,
          welderSupplyFactory: welderSupplyFactory
        });
      candidateBuild = build;
      if (candidateToolRuntimes != null) build.add(TOOL_RUNTIMES_ID, candidateToolRuntimes, SessionOrder.TOOL_RUNTIMES);
      if (candidateSignals != null) build.add(SIGNALS_ID, candidateSignals, SessionOrder.SIGNALS);
      final plant = candidate;
      final plantPoses = () -> {
        final result:Array<SimulationPoseVisual> = [];
        for (part in candidateAssemblyParts) {
          final link = plant.linkPose(part.robotIndex, part.linkIndex);
          final placed = AssemblyRobot.composeComponents(link.position, link.rotation, part.offset);
          result.push({id: part.id, position: placed.position, rotation: placed.rotation});
        }
        for (entry in candidateObjects) {
          final placed = plant.objectPose(entry.object);
          result.push({
            id: entry.id,
            position: [placed.x, placed.y, placed.z],
            rotation: [placed.qx, placed.qy, placed.qz, placed.qw]
          });
        }
        return result;
      };
      AppSessionProviders.prepare(build, scene, session, laserRendererFactory, plantPoses);
      // The robots, the environment and the programs' contact exclusions all join this batch.
      createdSpace.session.beginTopologyUpdate();
      openTopology = createdSpace.session;
      for (index in 0...models.length) {
        control?.throwIfCancelled();
        final editable = models[index];
        final blueprint = RobotRuntimeCompiler.compile(editable.model, editable.profile, appliedRevision + 1);
        final runtime = candidate.addRobotAtPose(blueprint, editable.position, editable.rotation);
        final id = editable.id;
        candidateRobots.push(SimulatedRobot(id,
          runtime,
          editable.model.name,
          [for (link in editable.model.links) link.id],
          [for (joint in editable.model.joints) joint.id]));
        candidateLinks.push([for (link in editable.model.links) link.id]);
        candidateRobotModels.push(editable.model);
        build.robotIds.push(id);
        build.robotModels.push(editable.model);
        candidateRuntimes.push(runtime);
        candidateBlueprints.push(blueprint);
      }
      if (assembly != null && session != null) {
        final controls:Array<Null<materia.project.SceneArtifact.SceneArtifactCellController>> =
          session.controllers.length
          == 0 ? [null] : [for (sessionControl in session.controllers) sessionControl];
        for (sessionControl in controls) {
          final id = AssemblyRobot.idFor(assembly,
            sessionControl == null || session.controllers.length == 1 ? null : sessionControl.id);
          if (world.robot(id) != null && !simulatedIds.contains(id)) throw 'Robot "$id" is remote and read-only';
          final robotIndex = candidateRobots.length;
          final controller = SessionController(sessionControl, id, robotIndex, session.controllers.length);
          for (provider in providers) provider.channels(build, controller);
          final processChannels = build.channelsFor(controller);
          final built = AssemblyRobotBuilder.add(candidate,
            scene,
            session,
            candidateToolRuntimes?.partition?.armDefinition ?? assembly, {
              supportsClosures: backend == MUJOCO,
              revision: appliedRevision + 1,
              robotIndex: robotIndex,
              channels: processChannels,
              virtualWelder: virtualWelder,
              control: sessionControl,
              restContactGroup: restContactGroup,
              virtualNutrunner: virtualNutrunner,
              savedState: candidateToolRuntimes?.partition?.armState
            });
          candidateRobots.push(built.robot);
          final holding = ServoGravityFeedforward.of(candidate, robotIndex, built.runtime, built.model,
            built.blueprint);
          if (holding != null) build.add("gravity", holding, SessionOrder.GRAVITY);
          candidateLinks.push([for (link in built.model.links) link.id]);
          candidateRobotModels.push(built.model);
          build.robotIds.push(built.robot.id());
          build.robotModels.push(built.model);
          candidateRuntimes.push(built.runtime);
          candidateBlueprints.push(built.blueprint);
          for (part in built.parts) candidateAssemblyParts.push(prepareAssemblyVisual(part));
          for (warning in built.warnings) candidateWarnings.push(warning);
          if (sessionControl != null) {
            candidateByController.set(sessionControl.id, built);
            indexByController.set(sessionControl.id, robotIndex);
          }
          if (built.mobile != null) candidateMobile = built.mobile;
          build.controllerReady(controller, built);
          for (provider in providers) provider.controllerBuilt(build, controller, built);
          final machine = session.machineMotion;
          if (machine != null && buildContext != null) {
            final jointIds = [for (joint in built.model.joints) joint.id];
            final ownedBelts = [for (belt in machine.belts) if (jointIds.contains(belt.driverJoint)) belt];
            if (ownedBelts.length > 0) candidateBelts.push(BeltVisuals(buildContext, built, candidate, ownedBelts));
            if (machine.cableChains != null) {
              final ownedChains = [for (chain in machine.cableChains) if (jointIds.contains(chain.axisJoint)) chain];
              if (ownedChains.length > 0) {
                candidateChains.push(CableChainVisuals(buildContext,
                  built,
                  candidate,
                  ownedChains));
              }
            }
          }
        }
        if (candidateToolRuntimes != null) {
          final toolRobots = Map<String, {robot:AssemblyRobot, index:Int}>();
          for (entry in candidateToolRuntimes.tools) {
            final owner = entry.program.controllerId == null ? null : [
              for (controller in session.controllers) if (controller.id == entry.program.controllerId) controller
            ][0];
            final robotIndex = candidateRobots.length;
            final built = AssemblyRobotBuilder.add(candidate,
              scene,
              session,
              entry.source.definition, {
                supportsClosures: backend == MUJOCO,
                revision: appliedRevision + 1,
                robotIndex: robotIndex,
                virtualWelder: virtualWelder,
                control: owner,
                restContactGroup: restContactGroup,
                virtualNutrunner: virtualNutrunner,
                floating: entry.source
              });
            if (world.robot(built.robot.id()) != null
              && !simulatedIds.contains(built.robot.id())) {
              throw 'Robot "${built.robot.id()}" is remote and read-only';
            }
            entry.robot = built;
            entry.robotIndex = robotIndex;
            toolRobots.set(entry.tool.channel, {robot: built, index: robotIndex});
            build.addAssemblyRobot(built);
            candidateRobots.push(built.robot);
            candidateLinks.push([for (link in built.model.links) link.id]);
            candidateRobotModels.push(built.model);
            build.robotIds.push(built.robot.id());
            build.robotModels.push(built.model);
            candidateRuntimes.push(built.runtime);
            candidateBlueprints.push(built.blueprint);
            for (part in built.parts) candidateAssemblyParts.push(prepareAssemblyVisual(part));
            for (warning in built.warnings) candidateWarnings.push(warning);
          }
          build.put(SimulatedToolsSessionProvider.TOOL_ROBOTS, toolRobots);
        }
      }
      final environmentRecords = scene.records();
      if (control != null) {
        control.throwIfCancelled();
        control.phase("Building environment");
      }
      environmentRecords.sort((a, b) -> std.Comparison.compare(a.id, b.id));
      final customMaterials = session?.customMaterials;
      final assemblyOwned = Map<String, Bool>();
      for (part in candidateAssemblyParts) assemblyOwned.set(part.id, true);
      final pendingSheets:Array<{record:materia.project.SceneArtifactSheet, object:SceneObjectData}> = [];
      for (object in environmentRecords) {
        if ((object.collisionEnabled
          || object.dynamicBody) && !assemblyOwned.exists(object.id) && scene.hasCollisionBody(object.id)) {
          control?.throwIfCancelled();
          final authoredSheets = session == null ? [] : [for (stock in session.sheets)
            if (object.id == session.assemblySceneId(stock.occurrence)) stock];
          if (authoredSheets.length > 0) {
            if (authoredSheets.length != 1) throw "Physical sheet stock has duplicate scene records";
            // Sheet stock builds its bodies in its own topology batches, after this one closes.
            pendingSheets.push({record: authoredSheets[0], object: object});
            continue;
          }
          var centerX = object.x, centerY = object.y, centerZ = object.z;
          var halfX = object.width / 2.0, halfY = object.height / 2.0, halfZ = object.depth / 2.0;
          var shape = SimShape.box(halfX, halfY, halfZ);
          var inertial:Null<nativekit.sim.SimInertialProperties> = null;
          if (scene.isCadPart(object.id)) {
            final bounds = scene.cadSession(object.id).collisionBounds;
            if (bounds == null) throw "CAD collision bounds are unavailable for: " + object.id;
            final offset = rotateOffset(bounds.center.x, bounds.center.y, bounds.center.z, object.rotation);
            centerX += offset[0];
            centerY += offset[1];
            centerZ += offset[2];
            halfX = bounds.halfExtents.x;
            halfY = bounds.halfExtents.y;
            halfZ = bounds.halfExtents.z;
            var hull:Null<Array<Float>> = null;
            final definition = session?.projectAssemblyDefinition;
            final physical = session?.projectPhysical;
            if (session != null
              && definition != null && physical != null) {
              for (occurrence in definition.occurrences) {
                if (object.id
                  == session.assemblySceneId(occurrence.id)) {
                  for (part in physical.parts) {
                    if (part.id
                      == occurrence.definition) {
                      final vertices = part.collisionHull;
                      if (vertices == null) throw "Environment part has no physical collision hull: " + object.id;
                      final centre = session.assemblyPreviewCenter(occurrence.definition);
                      if (centre == null) throw "Environment part has no preview centre: " + object.id;
                      hull = [for (i in 0...vertices.length)(vertices[i] - centre[i % 3]) * physical.metresPerUnit];
                    }
                  }
                }
              }
            }
            if (hull == null) {
              final derived = scene.cadSession(object.id).collisionHull();
              hull = derived.vertices;
              if (derived.warning != null) candidateWarnings.push(object.id + ": " + derived.warning);
            }
            shape = SimShape.convex(hull);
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
          final surface = !object.dynamicBody ? SimulationContactSurfaces.environmentPart(friction)
            : SimulationContactSurfaces.workpiece(friction,
            object.collisionEnabled ? SimContactFilter.Layers : SimContactFilter.PairsAndEnvironment);
          final created = createdSpace.session.createObject(object.dynamicBody ? MotionType.Dynamic : MotionType.Static,
            shape,
            Transform3(centerX, centerY, centerZ, rotation[0], rotation[1], rotation[2], rotation[3]),
            object.dynamicBody ? object.mass : 0.0,
            (!object.dynamicBody && session != null && assembly != null && [for (part in assembly.occurrences)
            if (object.id == session.assemblySceneId(part.id)) part].length == 1) ? restContactGroup : null,
            surface,
            inertial);
          candidateObjects.push({id: object.id, object: created});
          if (!object.dynamicBody) {
            heldBoxes.push({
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
      }
      // Sheet stock and mounted tools read the compiled bodies and edit the topology in batches of their own, so they
      // need this one closed.
      if (pendingSheets.length > 0 || candidateToolRuntimes != null) closeTopology();
      if (session != null && buildContext != null && pendingSheets.length > 0) {
        for (pending in pendingSheets) {
          final stock = SimulatedSheetStock(pending.record, pending.object, buildContext, createdSpace.session, scene);
          candidateSheets.push(stock);
          candidateObjects.push({id: pending.object.id, object: stock.sheet.root});
        }
        build.put(SheetStockSessionProvider.STOCKS, candidateSheets);
      }
      if (candidateToolRuntimes != null && assembly != null && session != null) {
        final previewSession = session;
        final supports = Map<String, SimObject>();
        for (entry in candidateObjects) supports.set(entry.id, entry.object);
        final flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(assembly);
        final physical = previewSession.projectPhysical;
        if (physical == null) throw "Tool runtimes require CAD physical properties";
        candidateToolRuntimes.attachInitial(candidate,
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
      final candidateTools = SimulatedTools([for (entry in candidateObjects) {
        id: entry.id, object: entry.object
      }], candidate);
      build.environmentReady(candidateObjects, candidateTools, heldBoxes);
      if (control != null) {
        control.throwIfCancelled();
        control.phase("Preparing programs and mission");
      }
      for (provider in providers) {
        provider.environmentBuilt(build);
        if (provider.id() == SheetStockSessionProvider.ID) sheetsRegistered = true;
      }

      final freeObjects = [for (entry in candidateObjects) entry.object];
      for (index in 0...candidateBlueprints.length) {
        var hasPresenceInput = false;
        for (sensor in candidateBlueprints[index].externalSensorLayout()) {
          if (sensor.kind
            == "presence_input") {
            hasPresenceInput = true;
          }
        }
        if (hasPresenceInput) {
          candidate.addStepObserver(SimulatedPresenceInputAdapter(candidate,
            candidateRuntimes[index],
            candidateBlueprints[index],
            index,
            freeObjects));
        }
        var hasZone = false;
        for (sensor in candidateBlueprints[index].externalSensorLayout()) {
          if (sensor.kind
            == "zone_input") {
            hasZone = true;
          }
        }
        // A machine's robot zone watches every other robot's simulated links and the parts they carry.
        if (hasZone) {
          final zone = SimulatedRobotZoneAdapter(candidate, candidateRuntimes[index],
            candidateBlueprints[index], index, {
              mechanisms: [for (other in 0...candidateBlueprints.length) if (other != index) {
                robotIndex: other, shapes: candidateBlueprints[other].linkCollisionShapes
              }],
              objects: freeObjects,
              margin: robotkit.collision.CollisionClearance.MARGIN,
              makeWorld: () -> collisionkit.native.NativeCollisionWorld(),
              grippers: candidateTools.grippers
            });
          candidateZones.push(zone);
          candidate.addStepObserver(zone);
        }
      }
      // Cameras image the scene as it is drawn, at their robots' live poses.
      if (session != null) {
        final built = SimulatedCameras(this, scene, candidate, candidateRuntimes, candidateBlueprints,
          session.robotSensors);
        if (built.empty()) {
          built.dispose();
        }
        else {
          candidateCameras = built;
          candidate.addStepObserver(built);
        }
      }
      var supplied = false;
      for (blueprint in candidateBlueprints) {
        if (blueprint.cylinderDrives.length > 0) supplied = true;
      }
      if (supplied) {
        final supplies = SimulatedFluidSupplies(candidate, createdSpace.session, [
          for (index in 0...candidateBlueprints.length) {
            runtime: candidateRuntimes[index],
            blueprint: candidateBlueprints[index]
          }
        ]);
        candidate.addStepObserver(supplies);
        candidateSupplies = supplies;
      }
      for (provider in providers) {
        // People are actors, and creating an actor is a topology batch of its own.
        if (hasWorkers && provider.id() == WorkforceSessionProvider.ID) closeTopology();
        provider.sessionBuilt(build);
      }
      closeTopology();
      for (warning in build.warnings) candidateWarnings.push(warning);

      final previousSimulation = simulation;
      control?.throwIfCancelled();
      final previousSpace = space;
      // Finish the old mission's planning before retiring its native worlds.
      final previousEntries = entries;
      retire(previousEntries, SessionOrder.REPLACE_BEFORE_WORLD);
      final previousIds = simulatedIds.copy();
      final previousRobots:Array<Robot> = [];
      for (id in previousIds) {
        final detached = world.detach(id);
        if (detached != null) previousRobots.push(detached);
      }
      final attached:Array<String> = [];
      try {
        for (robot in candidateRobots) {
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
      for (participant in participants) participant.join(createdSpace.session);
      pumpStamp = -1.0;
      simulation = candidate;
      virtualDevicePrepared = false;
      space = candidateSpace;
      simulatedIds = [for (robot in candidateRobots) robot.id()];
      ownedRobots = [for (robot in candidateRobots)(robot:Robot)];
      simulatedLinks = candidateLinks;
      simulatedObjects = candidateObjects;
      visualsScene = scene;
      for (visual in beltVisuals) visual.reset();
      for (visual in cableChainVisuals) visual.reset();
      beltVisuals = candidateBelts;
      cableChainVisuals = candidateChains;
      retire(previousEntries, SessionOrder.REPLACE_AFTER_INSTALL);
      entries = build.members();
      final previousZones = zoneMonitors;
      zoneMonitors = candidateZones;
      cameras?.dispose();
      cameras = candidateCameras;
      final cellCameras = cameras;
      for (member in membersOf(MissionSessionProvider.ID)) {
        final program = member as? MissionPlayer ?? throw Exception("Expected MissionPlayer session member");
        program.perception.trigger = cellCameras?.trigger;
      }
      fluidSupplies = candidateSupplies;
      toolRuntimes = candidateToolRuntimes;
      mobile = candidateMobile;
      refreshMembers();
      assemblyParts = candidateAssemblyParts;
      appliedRevision++;
      appliedDocumentRevision = configuration.document.revision;
      appliedEnvironmentRevision = scene.environmentRevision;
      appliedBackend = backend;
      appliedFidelity = fidelity;
      appliedTimestep = timestep;
      appliedParticipantRevision = participantRevision;
      error = null;
      collisionWarnings = candidateWarnings;
      presentAssemblyPhysics = running;
      presentationEpoch++;
      if (publishVisuals) scene.setWorkerVisualsVisible(false);
      retire(previousEntries, SessionOrder.REPLACE_AFTER_VISUALS);
      releaseSpace(previousSpace, previousSimulation);
      for (zone in previousZones) zone.dispose();
      for (robot in previousRobots) robot.close();
      return true;
    } catch (failure:Exception) {
      error = '$failure';
      try closeTopology() catch (_:Exception) {
        // `failure` is what is reported.
      }
      if (!sheetsRegistered) {
        for (stock in candidateSheets) stock.dispose();
      }
      if (candidateBuild != null) retire(candidateBuild.members(), SessionOrder.FAILED_BUILD);
      if (candidateCameras != null && candidateCameras != cameras) candidateCameras.dispose();
      if (candidateSpace != null && candidateSpace != space) releaseSpace(candidateSpace, candidate);
      for (zone in candidateZones) zone.dispose();
      return false;
    }
  }

  /** Custom participants, character visuals, and GPU laser profilers retain their owner-thread lifecycle. */
  public function supportsBackgroundBuild(scene:EditorScene, ?session:ProjectDocumentSession):Bool {
    if (participants.length > 0) return false;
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

  /** Prepare in a separate world, preserving the live simulation until installation. */
  public function preparationTarget():ApplicationSimulation {
    final target = ApplicationSimulation(RobotWorld(), backend);
    target.setTimestep(timestep);
    target.setFidelity(fidelity);
    target.appliedRevision = appliedRevision;
    target.preparationOnly = true;
    target.virtualWelder = virtualWelder;
    target.virtualNutrunner = virtualNutrunner;
    target.welderSupplyFactory = welderSupplyFactory;
    target.laserRendererFactory = laserRendererFactory;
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
  public function installPrepared(prepared:ApplicationSimulation, scene:EditorScene):Void {
    for (id in prepared.simulatedIds) {
      if (world.robot(id) != null
        && !simulatedIds.contains(id)) {
        throw 'Robot "$id" is remote and read-only';
      }
    }
    final readySpace = prepared.space;
    if (readySpace == null) throw "Prepared simulation has no native world";
    readySpace.session.stop(); // Return the prepared native world to this thread.
    final robots = prepared.detachedPreparedRobots;
    if (robots == null
      || robots.length != prepared.simulatedIds.length) {
      throw "Prepared robots were not released by their builder";
    }
    clear();
    for (robot in robots) world.attach(robot);
    fidelity = prepared.fidelity;
    appliedFidelity = prepared.appliedFidelity;
    space = prepared.space;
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
      (entry.member is SessionWorldBinding) ? SessionEntry(entry.id,
        entry.member
        .inWorld(world), entry.order) : entry;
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
    scene.setWorkerVisualsVisible(false);
    prepared.space = null;
    prepared.simulation = null;
    prepared.simulatedIds = [];
    prepared.entries = [];
    prepared.refreshMembers();
    prepared.detachedPreparedRobots = null;
  }

  /** Stops a space, removes its robots, then releases the space itself. */
  static function releaseSpace(released:Null<SimulationSpace>, robots:Null<Simulation>):Void {
    if (released != null) {
      released.session.stop();
      // Never ended: the world goes with everything in it, so its model is not compiled again without its robots.
      if (!released.session.isUpdatingTopology()) released.session.beginTopologyUpdate();
    }
    robots?.dispose();
    released?.dispose();
  }

  /**
   * A CAD part's mass properties in its free body's frame: the part frame, translated to the preview centre the body's
   * hull is built around. The tensor is centroidal, from the resolved kg m^2 inertia or the unit-density one, scaled
   * to the body's mass.
   */
  static function projectInertial(session:Null<ProjectDocumentSession>,
      id:String, mass:Float):Null<nativekit.sim.SimInertialProperties> {
    final definition = session?.projectAssemblyDefinition;
    final physical = session?.projectPhysical;
    if (session == null || definition == null || physical == null) return null;
    for (occurrence in definition.occurrences) {
      if (id
        == session.assemblySceneId(occurrence.id)) {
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

  static function cadInertial(part:materia.assembly.AssemblyPhysical.AssemblyPhysicalPart,
      centre:Array<Float>,
      metresPerUnit:Float,
      mass:Float):nativekit.sim.SimInertialProperties {
    if (!Math.isFinite(mass) || mass <= 0) throw 'Dynamic CAD part "${part.id}" needs a positive mass';
    final center = [for (axis in 0...3)(part.centerOfMass[axis] - centre[axis]) * metresPerUnit];
    final resolved = part.physicalInertiaKgM2;
    final resolvedMass = part.physicalMassKg;
    var tensor:Array<Float>;
    if (resolved != null && resolvedMass != null) {
      tensor = [for (value in resolved) value * mass / resolvedMass];
    }
    else {
      final baseMass = part.volume * part.density * Math.pow(metresPerUnit, 3);
      final factor = part.density * Math.pow(metresPerUnit, 5) * mass / baseMass;
      tensor = [for (value in part.inertia) value * factor];
    }
    return nativekit.sim.SimInertialProperties(center, tensor);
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

  static function prepareAssemblyVisual(part:AssemblyPart):AssemblyVisual {
    return {
      id: part.id,
      robotIndex: part.robotIndex,
      linkIndex: part.linkIndex,
      offset: AssemblyFrames.compose(part.offset,
        AssemblyFrames.translation(part.center[0], part.center[1], part.center[2]))
    };
  }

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
    if (backgroundPacing && !playbackActive && !membersNeedOwnerThread()
      && participants.length == 0) {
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
      if ((member is SessionPhysicsPresentation))
        member.presentPhysics(false);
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

  /** Emergency stop one simulated robot by its world ID. */
  public function emergencyStopRobot(id:robotkit.core.RobotId):Bool {
    final robot = simulation == null || !simulatedIds.contains(id) ? null : world.robot(id);
    if (robot == null) return false;
    robot.stop(robotkit.core.StopMode.Emergency);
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
  function resetRobotSafety(id:robotkit.core.RobotId):Bool {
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

  function failedMembers():Array<SessionRetry> return [for (member in members) if ((member is SessionRetry)
    && member.failedRobot() != null) member];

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

  public function beltDisplayUpdates():Int {
    var count = 0;
    for (visual in beltVisuals) count += visual.updates;
    return count;
  }
  public function cableChainDisplayUpdates():Int {
    var count = 0;
    for (visual in cableChainVisuals) count += visual.updates;
    return count;
  }
  /** The drive of the project's wheeled assembly, for twist commands; null when it has none. */
  public function mobileBase():Null<robotkit.autonomy.mobile.MobileBase> return mobile;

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
    final now = std.time.Clock.unixTime();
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
    Thread.spawn("ApplicationSimulation", () -> {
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
          std.time.Clock.sleep(0.001);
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
      if (devices == null
        && (member is SessionVirtualDevices)) {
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
  function presentMembers(?frame:ApplicationPresentationSnapshot):Void {
    for (member in members) {
      if (frame != null && (member is SimulatedSheetStock)) {
        final snapshots = [for (sheet in frame.sheets) if (sheet.id == member.id) sheet];
        if (snapshots.length != 1) throw "Playback frame lost its physical sheet presentation";
        member.presentSnapshot(snapshots[0]);
      } else if ((member is SessionPhysicsPresentation))
        member.presentPhysics(presentAssemblyPhysics);
      else member.present();
    }
  }

  /** True in both running and paused simulation modes. */
  public function isActive():Bool return simulation != null;
  /** Where physics has a robot's link, not where the robot's device reports its joints (a machine knows only its motors). */
  public function physicalLinkPosition(robotIndex:Int, linkIndex:Int):Array<Float> {
    if (simulation == null) throw "no simulation is running";
    return simulation.linkPose(robotIndex, linkIndex).position.copy();
  }
  /** The live session, for people and other participants that join it. */
  @:borrowed public function activeSession():Null<SimSession> {
    final active = space;
    return active?.session;
  }
  public function environmentObject(id:String):Null<SimObject> {
    for (item in simulatedObjects) {
      if (item.id == id) return item.object;
    }
    return null;
  }
  public function simulatedRobotIds():ReadonlyArray<String> return simulatedIds;
  /** Captures physics poses once, then combines them with the matching sensor streams. */
  public function capturePresentationSnapshot():ApplicationPresentationSnapshot {
    if (retirementFrame != null) return retirementFrame;
    if (playbackActive) {
      final frame = playbackState.with(s -> s.frame);
      if (frame != null) return frame;
    }
    return captureOwnerSnapshot();
  }

  function captureOwnerSnapshot():ApplicationPresentationSnapshot {
    final active = space;
    final robotsInSession = simulation;
    final wire = WireCutSessionProvider.player(this);
    // Preview snapshots may publish the last buffered material slabs. Match
    // their geometry/mass before capturing any of the bodies they split.
    if (active != null && wire != null) wire.prepareMaterialPreview();
    final frame = active?.session?.capture();
    final physics = frame == null || robotsInSession == null ? null : robotsInSession.presentFrame(frame);
    try {
      for (visual in beltVisuals) visual.present(physics);
      for (visual in cableChainVisuals) visual.present(physics);
      if (wire != null && physics != null && frame != null) wire.preparePresentation(physics, frame);
    } catch (error:Exception) {
      physics?.dispose();
      frame?.dispose();
      throw error;
    }
    final robotSensorFrames:Array<Null<Array<SensorFrame>>> = [];
    for (_ in 0...simulatedIds.length) robotSensorFrames.push(null);
    try {
      // Poll every attached robot as before, but avoid constructing a WorldSnapshot that this
      // presentation never reads. Streams already observe the runtime snapshot and return the
      // immutable frames needed by the viewport.
      if (!playbackActive) world.pump();
      final observedRobots = playbackActive ? ownedRobots : world.robots();
      for (robot in observedRobots) {
        final id = robot.id();
        final frames = robot.streams().latestFrames();
        final index = simulatedIds.indexOf(id);
        if (index >= 0) robotSensorFrames[index] = frames;
      }
      if (!playbackActive) world.pump();
    } catch (error:Exception) {
      physics?.dispose();
      frame?.dispose();
      throw error;
    }
    final robots:Array<SimulationRobotVisual> = [];
    for (index in 0...simulatedIds.length) {
      final id = simulatedIds[index];
      final sensorFrames = robotSensorFrames[index];
      robots.push({
        id: id,
        position: [0.0, 0.0, 0.0],
        rotation: [0.0, 0.0,
          0.0, 1.0],
        sensors: sensorFrames ?? [],
        links: [for (linkId in simulatedLinks[index]) {
          id: linkId, position: [0.0, 0.0, 0.0], rotation: [
            0.0,
            0.0,
            0.0,
            1.0
          ]
        }]
      });
    }
    if (physics != null) {
      for (pose in physics.poses) {
        switch pose.kind {
          case SimulationPresentationSnapshot.ROBOT_BASE:
            if (pose.robotIndex < robots.length) {
              final current = robots[pose.robotIndex];
              robots[pose.robotIndex] = {
                id: current.id,
                position: pose.position,
                rotation: pose.rotation,
                sensors: current.sensors,
                links: current.links
              };
            }
          case SimulationPresentationSnapshot.ROBOT_LINK:
            if (pose.robotIndex < robots.length && pose.linkIndex < robots[pose.robotIndex].links.length) {
              final link = robots[pose.robotIndex].links[pose.linkIndex];
              robots[pose.robotIndex].links[pose.linkIndex] = {
                id: link.id,
                position: pose.position,
                rotation: pose.rotation
              };
            }
          default:
        }
      }
    }
    final orderedEnvironment:Array<SimulationPoseVisual> = [];
    final sheetStocks = SheetStockSessionProvider.stocks(this);
    if (frame != null) {
      for (object in simulatedObjects) {
        final pose = frame.objectPose(object.object);
        final stocks = [for (stock in sheetStocks) if (stock.id == object.id) stock];
        final visual = stocks.length == 1 ? stocks[0].visualPose(pose) : {
          position: [pose.x, pose.y, pose.z],
          rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
        };
        orderedEnvironment.push({
          id: object.id,
          position: visual.position,
          rotation: visual.rotation
        });
      }
      frame.dispose();
    }
    if (presentAssemblyPhysics) {
      for (part in assemblyParts) {
        // The fixed geometry-centred frame is already expressed on the body's link.
        final link = robots[part.robotIndex].links[part.linkIndex];
        final pose = AssemblyRobot.composeComponents(link.position, link.rotation, part.offset);
        orderedEnvironment.push({id: part.id, position: pose.position, rotation: pose.rotation});
      }
    }
    var sheets:Array<SheetStockPresentation>;
    try sheets = [for (stock in sheetStocks) stock.capturePresentation()]
    catch (error:Exception) {
      physics?.dispose();
      throw error;
    }
    return ApplicationPresentationSnapshot(physics,
      robots,
      orderedEnvironment,
      if (active == null)(if (backend == DETERMINISTIC) nativekit.sim.SimulationFidelity.Test else fidelity)
      else active.session.fidelity, {presentationEpoch: presentationEpoch, sheets: sheets});
  }

  /**
   * The scene objects' and assembly parts' live poses, as a presentation draws them, read from the physics now
   * without pumping the robots' streams: safe from inside a tick, as a camera exposing a frame needs.
   */
  public function livePoses():Array<SimulationPoseVisual> {
    final active = space;
    final robotsInSession = simulation;
    final result:Array<SimulationPoseVisual> = [];
    if (active == null || robotsInSession == null) return result;
    final frame = active.session.capture();
    {
      defer frame.dispose();
      for (object in simulatedObjects) {
        final pose = frame.objectPose(object.object);
        result.push({
          id: object.id,
          position: [pose.x, pose.y, pose.z],
          rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
        });
      }
    }
    // A sensor sees the physics whether or not a presentation is showing it.
    for (part in assemblyParts) {
      final link = robotsInSession.linkPose(part.robotIndex, part.linkIndex);
      final pose = AssemblyRobot.composeComponents(link.position, link.rotation, part.offset);
      result.push({id: part.id, position: pose.position, rotation: pose.rotation});
    }
    return result;
  }

  /** Compatibility helper; frame consumers should share capturePresentationSnapshot(). */
  public function visualState():Array<SimulationRobotVisual> {
    final snapshot = capturePresentationSnapshot();
    final result = snapshot.robots;
    return result;
  }
  public function environmentVisualState():Array<SimulationPoseVisual> {
    final snapshot = capturePresentationSnapshot();
    final result = snapshot.environment;
    return result;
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
    final source = materia.assembly.AssemblyPhysical.collisionPieces(occurrence.id, component, null);
    final pieces = [for (vertices in source) [for (i in 0...vertices.length)(vertices[i]
      - center[i % 3]) * physical.metresPerUnit]];
    return pieces.length == 1 ? SimShape.convex(pieces[0]) : SimShape.compoundConvex(pieces);
  }

  /** Freeze presentation before the shutdown worker takes ownership. */
  public function beginStop():Void {
    retirementFrame = capturePresentationSnapshot();
  }

  /** Joins playback and physics without touching UI-owned scene or RobotWorld state. */
  public function quiesceForStop():Void {
    stopPlayback();
    final active = space;
    active?.session?.stop();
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
    retire(entries, SessionOrder.CLEAR_FIRST);
    for (participant in participants) participant.leave();
    for (visual in beltVisuals) visual.reset();
    for (visual in cableChainVisuals) visual.reset();
    beltVisuals = [];
    cableChainVisuals = [];
    retire(entries, SessionOrder.CLEAR_AFTER, releases);
    entries = [];
    visualsScene?.setWorkerVisualsVisible(true);
    visualsScene = null;
    mobile = null;
    refreshMembers();
    // A mission's programs are planned on worker threads that finish the plan they are on after they are cancelled; the
    // world they plan for goes now, so wait for them (see ProgramPlanner).
    if (!preparationOnly) release(() -> motionkit.robot.ProgramPlanner.shutdown());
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
    release(() -> releaseSpace(retiredSpace, retiredSimulation));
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
