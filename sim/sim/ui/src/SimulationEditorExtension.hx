package materia.sim.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.DocumentSessionSurface;
import app.core.ui.SceneSurface;
import app.core.ui.SimulationPlaybackHost;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.platform.event.EventPump;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.settings.SettingDefinition.SettingOptions;
import haxeon.ui.settings.SettingsRegistry;
import materia.machine.process.foam.WireCutContributor;
import materia.machine.process.foam.WireCutContributor.WireJobReader;
import materia.machine.process.pressbrake.PressBrakeContributor;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.runtime.SimulationRuntime;
import materia.sim.ui.EditorSimulationHostService.SimulationShellBridge;
import materia.sim.ui.EditorSimulationHostService.SimulationShellBridgeSlot;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationHostService.SimulationTransportHost;
import materia.sim.ui.SimulationSessionController.SimulationSessionHost;

/** Running machines, robots, and missions: the `simulation` workbench and the robot launch options. */
class SimulationEditorExtension implements EditorExtension {
  public static inline final COLLISION_DETAILS:String = "editors/3d/annotations/collision_details";
  public static inline final SENSOR_MOUNTS:String = "editors/3d/annotations/sensors";
  public static inline final SENSOR_READINGS:String = "editors/3d/annotations/readings";
  public static inline final LINK_FRAMES:String = "editors/3d/annotations/link_frames";
  public static inline final ANNOTATIONS_THROUGH_GEOMETRY:String = "editors/3d/annotations/through_geometry";
  /** Master visibility of viewport inspection aids and live mission overlays. */
  public static inline final SIMULATION_OVERLAYS:String = "editors/3d/simulation/show_overlays";
  /** Whether the viewport tints and joins objects that collide or come near while editing (COLLISION.md CL8b). */
  public static inline final COLLISIONS_VISIBLE:String = "editors/3d/collision/show";
  /** How close two objects count as near, in millimetres. */
  public static inline final COLLISION_NEAR:String = "editors/3d/collision/near_mm";

  public static function defineSettings(registry:SettingsRegistry):Void {
    final overlays = SettingOptions {
      label = "Show Viewport Overlays",
      tooltip = "Show enabled inspection annotations and live mission overlays."
    };
    registry.define(SIMULATION_OVERLAYS, PropertyType.Bool, PropertyValue.Bool(true), overlays);
    for (entry in [
      {
        path: COLLISION_DETAILS,
        label: "Collision details",
        tooltip: "Show closest-point markers for all collision and proximity pairs; selection reveals related pairs automatically."
      },
      {
        path: SENSOR_MOUNTS,
        label: "Sensors",
        tooltip: "Show all sensor mounts; the inspected sensor is shown automatically."
      },
      {path: SENSOR_READINGS, label: "Sensor readings", tooltip: "Show available sensor readings in the viewport."},
      {path: LINK_FRAMES, label: "Link frames", tooltip: "Show robot link origins and orientation axes."},
      {
        path: ANNOTATIONS_THROUGH_GEOMETRY,
        label: "Show annotations through geometry",
        tooltip: "Reveal inspection aids hidden behind machine geometry."
      }
    ]) {
      final option = SettingOptions {label = entry.label, tooltip = entry.tooltip};
      registry.define(entry.path, PropertyType.Bool, PropertyValue.Bool(false), option);
    }
    final collisions = SettingOptions {
      label = "Show Collisions",
      tooltip =
        "While editing, tint objects that collide red and objects nearer than the near distance amber, and join their closest points."
    };
    registry.define(COLLISIONS_VISIBLE, PropertyType.Bool, PropertyValue.Bool(true), collisions);
    final near = SettingOptions {
      label = "Near Distance",
      tooltip = "Objects closer than this are shown as near.",
      minimum = 0.0,
      maximum = 1000.0,
      step = 1.0,
      unit = "mm"
    };
    registry.define(COLLISION_NEAR, PropertyType.Float, PropertyValue.Float(10.0), near);
  }

  final domains:Array<SimulationDomainContributor>;

  public function new(?readWireJob:WireJobReader) {
    domains = [DeclarativeJobBridge(), PressBrakeContributor(), ScrewdrivingContributor()];
    if (readWireJob != null) domains.push(WireCutContributor(readWireJob));
  }

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.sim.ui", displayName: "Simulation");

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("simulation",
    contributed -> SimulationWorkbench.create(contributed, domains))
    .withLaunchContributor(RobotLaunchContributor())
    .withSettingsContributor(defineSettings)
    .withDocumentLifecycle(() -> SensorDocumentLifecycle());

  /** Creates a default `ApplicationSimulation` wired to `plugins` and MuJoCo backend. */
  public static function createSimulation(plugins:EditorPluginBundle,
      backend:Int = ApplicationSimulation.MUJOCO):ApplicationSimulation
    return ApplicationSimulation(SimulationRuntime.createDefaultWorld(), backend, plugins:);

  /** Attaches `SimulationProjectHost` onto the `session.extensions` of an assembly document. */
  public function onSessionInit(session:DocumentSessionSurface):Void {
    final assembly = session as? AssemblyDocumentSurface;
    if (assembly == null) return;
    session.extensions.set<SimulationProjectHost>(SimulationHostServices.PROJECT,
      EditorSimulationProjectHost(assembly));
  }

  /**
   * Ensures per-host simulation state and registers `HOST`, `TRANSPORT`, and `PLAYBACK` services
   * when the simulation runtime and shell bridge are present.
   */
  public function onHostInit(host:WorkbenchHost):Void {
    final simState = host.extensions.getOrCreate(SimulationHostServices.STATE, () -> SimulationHostState());
    final runtime = host.extensions.get(SimulationHostServices.RUNTIME);
    final bridge = SimulationShellBridgeSlot.of(host);
    if (runtime != null && bridge != null) {
      final service = EditorSimulationHostService(host, bridge, runtime, simState);
      host.extensions.set<SimulationHostService>(SimulationHostServices.HOST, service);
      host.extensions.set<SimulationTransportHost>(SimulationHostServices.TRANSPORT, service);
      if (!host.extensions.has(HostServices.PLAYBACK)) {
        final sessionHost = HostSimulationSessionHost(host, bridge, runtime, simState);
        host.extensions.set<SimulationPlaybackHost>(HostServices.PLAYBACK,
          SimulationPlaybackAdapter(runtime, simState, sessionHost));
      }
    }
  }
}

/** Exposes a `WorkbenchHost` and its `SimulationShellBridge` to `materia.sim.ui.SimulationSessionController`. */
private class HostSimulationSessionHost implements SimulationSessionHost {
  public function new(final host:WorkbenchHost,
      final bridge:SimulationShellBridge,
      final runtime:ApplicationSimulation,
      final state:SimulationHostState) {}

  public function workbenchHost():WorkbenchHost return host;
  @:borrowed public function simulationRuntime():ApplicationSimulation return runtime;
  public function simulationState():SimulationHostState return state;
  public function sensorConfiguration():SensorConfiguration return SensorConfiguration.of(host.documentSession);
  public function simulationScene():SimulationSceneHost
    return host.sceneSurface.extensions.get(SimulationHostServices.SCENE)
      ?? throw Exception("Scene is missing SimulationSceneHost");
  public function simulationProject():SimulationProjectHost
    return host.documentSession.extensions.get(SimulationHostServices.PROJECT)
      ?? throw Exception("Document session is missing SimulationProjectHost");
  public function sceneSurface():SceneSurface return host.sceneSurface;
  public function documentGeneration():Int return host.documentSession.generation;
  public function eventPump():Null<EventPump> return bridge.eventPump();
  public function leaveSimulationMode():Void bridge.leaveSimulationMode();
  public function closeGeometryPreview(?reason:String):Void bridge.closeGeometryPreview(reason);
  public function log(message:String):Void host.log(message);
  public function reportFailure(message:String):Void host.reportFailure(message);
  public function clearFailure():Void host.clearFailure();
  public function invalidateView():Void host.invalidateView();
  public function requestFrame():Void bridge.requestFrame();
  public function missionFailure():Null<String> return bridge.missionController().status()?.progress?.failure;
  public function updateWorkbenchFrame():Void host.documentSession.workbenches().updateFrame(host);
}
