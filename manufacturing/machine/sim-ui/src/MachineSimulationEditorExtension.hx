package materia.machine.sim.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.DocumentSessionSurface;
import app.core.ui.SimulationPlaybackHost;
import app.core.ui.SimulationShellBridge.SimulationShellBridgeSlot;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.machine.process.foam.WireCutContributor;
import materia.machine.process.foam.WireCutContributor.WireJobReader;
import materia.machine.process.pressbrake.PressBrakeContributor;
import materia.machine.sim.runtime.SimulationRuntime;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.ui.SimulationHostService;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationHostService.SimulationTransportHost;
import materia.sim.ui.SimulationHostState;
import materia.sim.ui.SimulationPlaybackAdapter;
import materia.sim.ui.SimulationSessionController.BridgeSimulationSessionHost;

/**
 * Running machines, robots, and missions: their panels in the `simulation` workbench, the runtime services behind
 * them, and the robot launch options.
 */
class MachineSimulationEditorExtension implements EditorExtension {
  final domains:Array<SimulationDomainContributor>;

  public function new(?readWireJob:WireJobReader) {
    domains = [DeclarativeJobBridge(), PressBrakeContributor(), ScrewdrivingContributor()];
    if (readWireJob != null) domains.push(WireCutContributor(readWireJob));
  }

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.sim.ui", displayName: "Machine simulation",
      dependsOn: ["materia.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("simulation", () -> MachineSimulationWorkbench.contribution(domains))
      .withLaunchContributor(RobotLaunchContributor())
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

  /** Registers the host, transport and playback services when the simulation runtime and shell bridge are present. */
  public function onHostInit(host:WorkbenchHost):Void {
    final state = host.extensions.getOrCreate(SimulationHostServices.STATE, () -> SimulationHostState());
    final runtime = host.extensions.get(MachineSimulationServices.RUNTIME);
    final bridge = SimulationShellBridgeSlot.of(host);
    if (runtime == null || bridge == null) return;
    final playback = EditorPlaybackRuntime(runtime, host);
    final service = EditorSimulationHostService(host, bridge, runtime, playback, state);
    host.extensions.set<SimulationHostService>(SimulationHostServices.HOST, service);
    host.extensions.set<MachineSimulationHostService>(MachineSimulationServices.HOST, service);
    host.extensions.set<SimulationTransportHost>(SimulationHostServices.TRANSPORT, service);
    if (!host.extensions.has(HostServices.PLAYBACK)) {
      final sessionHost = BridgeSimulationSessionHost(host, bridge, playback, state,
        () -> MachineSimulationWorkbench.existingMachineControlPanel(host)?.commitGesture());
      host.extensions.set<SimulationPlaybackHost>(HostServices.PLAYBACK,
        SimulationPlaybackAdapter(playback, state, sessionHost));
    }
  }
}
