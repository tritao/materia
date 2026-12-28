package simkit.ui;

import app.core.editor.ObjectKindProvider;
import app.core.ui.EditorStyles;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import machinekit.process.perception.LaserProfileSessionProvider;
import processkit.session.MissionSessionProvider;
import processkit.session.RobotMotionSessionProvider;
import processkit.session.SessionMembers;
import processkit.session.SessionProvider;
import processkit.session.SimulatedToolsSessionProvider;
import simkit.ui.MachineControlPanel.MachineControlExtension;
import simkit.ui.MachineControlPanel.MachineControlHost;
import simkit.ui.MachineControlPanel.MachineGuardSection;
import simkit.ui.SensorPanel.SensorPanelHost;
import simkit.ui.SimulationHostService.SimulationHostServices;

/** Contributions to `SimulationWorkbench` from other kits. Host services come from `WorkbenchHost.extensions`. */
typedef SimulationWorkbenchOptions = {
  ?registerExtraCommands:(CommandRegistry, WorkbenchHost) -> Void,
  ?extraKinds:Array<ObjectKindProvider>,
  ?extraSessionProviders:Array<SessionProvider>,
  ?capabilities:Array<WorkbenchCapability>,
  ?machineExtensions:Array<() -> MachineControlExtension>,
  ?machineGuard:() -> MachineGuardSection,
  ?extraPanels:Array<DockPanelDescriptor>,
  ?registerExtraPanels:(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void,
  ?viewportHudLayers:(WorkbenchHost, Float) -> Array<StackChild>,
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

  /** Returns the active laser profiler failure message for a simulation session, or null. */
  public static function laserFailure(members:SessionMembers):Null<String>
    return LaserProfileSessionProvider.host(members)?.failure;

  /** Default simulation session providers, with optional kit-contributed providers appended after them. */
  public static function defaultSessionProviders(?extraProviders:Array<SessionProvider>):Array<SessionProvider> {
    final providers:Array<SessionProvider> = [
      RobotMotionSessionProvider(),
      SimulatedToolsSessionProvider(),
      MissionSessionProvider(),
      LaserProfileSessionProvider()
    ];
    if (extraProviders != null) {
      for (provider in extraProviders) providers.push(provider);
    }
    return providers;
  }

  public static function create(?options:SimulationWorkbenchOptions):Workbench {
    var telemetry:Null<TelemetryPanel> = null;
    final sensorPanel = SensorPanel();
    final registerExtraCommands = options?.registerExtraCommands;
    final machineExtensions = options?.machineExtensions;
    final machineGuard = options?.machineGuard;
    final registerExtraPanels = options?.registerExtraPanels;
    final onFrameUpdate = options?.onFrameUpdate;
    final capabilities:Array<WorkbenchCapability> = [
      SessionProviderCapability(defaultSessionProviders(options?.extraSessionProviders))
    ];
    final extraCapabilities = options?.capabilities;
    if (extraCapabilities != null) {
      for (capability in extraCapabilities) capabilities.push(capability);
    }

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
        if (registerExtraCommands != null) registerExtraCommands(commands, host);
        SimulationCommands.register(commands, host);
      }, {kinds: options?.extraKinds ?? [],
        capabilities: capabilities,
        panels: panels,
        registerPanels: (workspace, contents, host) -> {
          contents.push(DockPanelContent.observing("machine-control", context -> {
            if (serviceOf(host)?.isGeometryPreviewOpen() == true) return machinePreviewLock(host, context);
            if (!(host is MachineControlHost)) return Text("Machine controls are unavailable for this host.");
            return resolveMachinePanel(host).build(host, context);
          }));
          if (registerExtraPanels != null) registerExtraPanels(workspace, contents, host);
          contents.push(DockPanelContent.observing("sensors", context -> {
            if (!(host is SensorPanelHost)) return Text("Sensor editing is unavailable for this host.");
            return serviceOf(host)?.isPartDocument() == true ? Text("Sensor editing is available in scene documents.")
              : sensorPanel.build(host, context);
          }));
          contents.push(DockPanelContent.observing("telemetry", _ -> {
            final service = serviceOf(host);
            var active = telemetry;
            if (active == null) {
              active = TelemetryPanel(service?.isDemoDocument() == true);
              telemetry = active;
            }
            final tokens = host.themeTokens();
            return active.build(() -> service?.framePresentation(), tokens.surface, tokens.textSecondary,
              service?.simulation);
          }));
          contents.push(DockPanelContent.observing("mission", _ -> {
            final controller = serviceOf(host)?.missionController;
            if (controller == null) return Text("Mission monitor is unavailable for this host.");
            return MissionPanel.of(host).build(controller, host.themeTokens(), () -> {
              host.workspace.open("cnc", "inspector");
              host.workspace.activate("cnc");
              host.invalidateView();
            });
          }));
        },
          viewportHudLayers: options?.viewportHudLayers,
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
        final controller = serviceOf(host)?.missionController;
        if (controller != null) MissionPanel.of(host).update(controller);
      }
      if (onFrameUpdate != null) onFrameUpdate(host);
    },
      onPresentationTick: options?.onPresentationTick,
      onDispose: options?.onDispose});
  }

  static function serviceOf(host:WorkbenchHost):Null<SimulationHostService>
    return host.extensions.get(SimulationHostServices.HOST);

  static function machinePreviewLock(host:WorkbenchHost, context:BuildContext):View {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 8.0,
      padding = Insets(12.0, 12.0, 12.0, 12.0)
    };
    return Column([
      Keyed("heading", EditorStyles.sectionHeading("MACHINE CONTROL", host.themeTokens())),
      Keyed("reason", Text("Axis controls are locked during a geometry preview.")),
      Keyed("lock", EditorStyles.simulationLockHint(host.commands, host.themeTokens(), context))
    ], style);
  }
}
