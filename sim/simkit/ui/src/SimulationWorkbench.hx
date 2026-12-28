package simkit.ui;

import app.core.editor.ObjectKindProvider;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import simkit.ui.MachineControlPanel.MachineControlExtension;
import simkit.ui.MachineControlPanel.MachineControlHost;
import simkit.ui.MachineControlPanel.MachineGuardSection;
import simkit.ui.SensorPanel.SensorPanelHost;
import simkit.ui.SimulationControlSurface.SimulationFrameSummary;

/** Optional host-side extensions wired into `SimulationWorkbench` (commands, kinds, providers, inspection camera). */
typedef SimulationWorkbenchOptions = {
  ?registerCommands:(CommandRegistry, WorkbenchHost) -> Void,
  ?extraKinds:Array<ObjectKindProvider>,
  ?capabilities:Array<WorkbenchCapability>,
  ?machineExtensions:Array<() -> MachineControlExtension>,
  ?machineGuard:() -> MachineGuardSection,
  ?extraPanels:Array<DockPanelDescriptor>,
  ?registerExtraPanels:(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void,
  ?viewportHudLayers:(WorkbenchHost, Float) -> Array<StackChild>,
  ?isKinematicPreview:(WorkbenchHost) -> Bool,
  ?machinePreviewLock:(WorkbenchHost, BuildContext) -> View,
  ?isScenePart:(WorkbenchHost) -> Bool,
  ?simulation:(WorkbenchHost) -> Null<SimulationControlSurface>,
  ?missionController:(WorkbenchHost) -> Null<MissionController>,
  ?demoContent:(WorkbenchHost) -> Bool,
  ?framePresentation:(WorkbenchHost) -> Null<SimulationFrameSummary>,
  ?onFrameUpdate:(WorkbenchHost) -> Void,
  ?onPresentationTick:(WorkbenchHost, Float) -> Void,
  ?onDispose:(WorkbenchHost) -> Void
}

/** Simulation workbench: robots, tools, missions, sensors, telemetry, and manual machine axis controls. */
class SimulationWorkbench {
  /** Returns the per-host `MachineControlPanel`, creating and optionally configuring it on first access. */
  public static function machineControlPanel(host:WorkbenchHost,
      escaping ?configure:(MachineControlPanel) -> Void):MachineControlPanel {
    return host.extensions.getOrCreate(MachineControlPanel.HOST_KEY, () -> {
      final panel = MachineControlPanel();
      if (configure != null) configure(panel);
      return panel;
    });
  }

  /** Returns the per-host `MachineControlPanel` if it has already been created, without allocating one. */
  public static function existingMachineControlPanel(host:WorkbenchHost):Null<MachineControlPanel>
    return host.extensions.get(MachineControlPanel.HOST_KEY);

  public static function create(?options:SimulationWorkbenchOptions):Workbench {
    var telemetry:Null<TelemetryPanel> = null;
    final sensorPanel = SensorPanel();
    final registerCommands = options?.registerCommands;
    final machineExtensions = options?.machineExtensions;
    final machineGuard = options?.machineGuard;
    final registerExtraPanels = options?.registerExtraPanels;
    final viewportHudLayersFn = options?.viewportHudLayers;
    final isKinematicPreview = options?.isKinematicPreview;
    final machinePreviewLock = options?.machinePreviewLock;
    final isScenePart = options?.isScenePart;
    final simulationFn = options?.simulation;
    final missionControllerFn = options?.missionController;
    final demoContentFn = options?.demoContent;
    final framePresentationFn = options?.framePresentation;
    final onFrameUpdateFn = options?.onFrameUpdate;
    final onPresentationTickFn = options?.onPresentationTick;
    final onDisposeFn = options?.onDispose;

    final panels:Array<DockPanelDescriptor> = [
      DockPanelDescriptor("machine-control", "Machine", true, true, IconName.Settings)
    ];
    final extraPanels = options?.extraPanels;
    if (extraPanels != null) {
      for (descriptor in extraPanels) panels.push(descriptor);
    }
    panels.push(DockPanelDescriptor("sensors", "Sensors", false, true, IconName.Radar));
    panels.push(DockPanelDescriptor("telemetry", "Telemetry", true, true, IconName.Activity));
    panels.push(DockPanelDescriptor("mission", "Mission", true, true, IconName.Activity));

    function resolveSimulation(host:WorkbenchHost):Null<SimulationControlSurface> {
      if (simulationFn != null) return simulationFn(host);
      return host is MachineControlHost ? host.machineSimulation : null;
    }

    function resolveMachinePanel(host:WorkbenchHost):MachineControlPanel {
      return machineControlPanel(host, panel -> {
        if (machineExtensions != null) {
          for (factory in machineExtensions) panel.attachExtension(factory());
        }
        if (machineGuard != null) panel.attachGuard(machineGuard());
      });
    }

    return DeclaredWorkbench(WorkbenchDescriptor("simulation", "Simulation", Simulation,
      "Run the scene's machines, robots and workers", true, [
        "sim.play",
        "sim.preview",
        "sim.pause",
        "sim.toggle",
        "sim.step",
        "sim.stop",
        "sim.reset",
        "sim.rebuild",
        "sim.retry-mission",
        "sim.emergency-stop",
        "scene.create-worker",
        "scene.worker-add-step",
        "scene.worker-remove-step",
        "scene.worker-step-up",
        "scene.worker-step-down"
      ], [
        Cad,
        Assembly
      ]), (commands, host) -> {
        if (registerCommands != null) registerCommands(commands, host);
      }, {kinds: options?.extraKinds ?? [],
        capabilities: options?.capabilities ?? [],
        panels: panels,
        registerPanels: (workspace, contents, host) -> {
          contents.push(DockPanelContent.observing("machine-control", context -> {
            if (isKinematicPreview != null && isKinematicPreview(host)) {
              return machinePreviewLock != null ? machinePreviewLock(host, context)
                : Text("Axis controls are locked during a geometry preview.");
            }
            if (!(host is MachineControlHost)) return Text("Machine controls are unavailable for this host.");
            return resolveMachinePanel(host).build(host, context);
          }));
          if (registerExtraPanels != null) registerExtraPanels(workspace, contents, host);
          contents.push(DockPanelContent.observing("sensors", context -> {
            if (!(host is SensorPanelHost)) return Text("Sensor editing is unavailable for this host.");
            final hasPart = isScenePart != null && isScenePart(host);
            return hasPart ? Text("Sensor editing is available in scene documents.")
              : sensorPanel.build(host, context);
          }));
          contents.push(DockPanelContent.observing("telemetry", _ -> {
            var active = telemetry;
            if (active == null) {
              active = TelemetryPanel(demoContentFn != null && demoContentFn(host));
              telemetry = active;
            }
            final tokens = host.themeTokens();
            final frame = () -> framePresentationFn == null ? null : framePresentationFn(host);
            return active.build(frame, tokens.surface, tokens.textSecondary, resolveSimulation(host));
          }));
          contents.push(DockPanelContent.observing("mission", _ -> {
            final controller = missionControllerFn == null ? null : missionControllerFn(host);
            if (controller == null) return Text("Mission monitor is unavailable for this host.");
            return MissionPanel.of(host).build(controller, host.themeTokens(), () -> {
              host.workspace.open("cnc", "inspector");
              host.workspace.activate("cnc");
              host.invalidateView();
            });
          }));
        },
          viewportHudLayers: (host, availableWidth) -> viewportHudLayersFn == null
          ? [] : viewportHudLayersFn(host, availableWidth),
          onDocumentChanged: host -> {
      existingMachineControlPanel(host)?.cancelGesture();
    },
      onFrameUpdate: host -> {
      if (host is MachineControlHost) {
        final machineOpen = host.workspace.isOpen("machine-control");
        if (machineOpen) resolveMachinePanel(host).update(host);
        else existingMachineControlPanel(host)?.cancelGesture();
        existingMachineControlPanel(host)?.updateLive(host, machineOpen);
      }
      if (host.workspace.isOpen("mission")) {
        final controller = missionControllerFn == null ? null : missionControllerFn(host);
        if (controller != null) MissionPanel.of(host).update(controller);
      }
      if (onFrameUpdateFn != null) onFrameUpdateFn(host);
    },
      onPresentationTick: (host, deltaSeconds) -> {
      if (onPresentationTickFn != null) onPresentationTickFn(host, deltaSeconds);
    },
      onDispose: host -> {
      if (onDisposeFn != null) onDisposeFn(host);
    }
    });
  }
}
