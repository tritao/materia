package materia.sim.ui;

import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.EditorStyles;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchContributions;
import app.core.workbench.WorkbenchDescriptor;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockDropZone;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.text.Text;
import materia.machine.process.perception.LaserProfileSessionProvider;
import materia.process.session.MissionSessionProvider;
import materia.process.session.RobotMotionSessionProvider;
import materia.process.session.SessionMembers;
import materia.process.session.SimulatedToolsSessionProvider;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.ui.MachineCapabilities.MachineControlCapability;
import materia.sim.ui.MachineCapabilities.MachineGuardCapability;
import materia.sim.ui.MachineControlPanel.MachineControlHosts;
import materia.sim.ui.SensorPanel.SensorPanelHosts;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** Tracks per-host runtime diagnostics reported by `SimulationWorkbench.onFrameUpdate`. */
private class SimulationMonitor {
  public static final HOST_KEY = ExtensionKey<SimulationMonitor>("simulation.monitor",
    raw -> raw as? SimulationMonitor);
  public var reportedLaserFailure:Null<String> = null;

  public function new() {}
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

  public static function create(?contributed:WorkbenchContributions,
      ?domains:Array<SimulationDomainContributor>):Workbench {
    var telemetry:Null<TelemetryPanel> = null;
    final sensorPanel = SensorPanel();
    final controls = contributed?.capabilitiesMatching(cap -> cap as? MachineControlCapability) ?? [];
    final guards = contributed?.capabilitiesMatching(cap -> cap as? MachineGuardCapability) ?? [];

    function resolveMachinePanel(host:WorkbenchHost):MachineControlPanel {
      return machineControlPanel(host, panel -> {
        for (control in controls) panel.attachExtension(control.create());
        for (guard in guards) panel.attachGuard(guard.create());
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
        "sim.emergency-stop"
      ], [
        Cad,
        Assembly
      ]), SimulationCommands.register, {contributed: contributed,
      capabilities: [
        SessionProviderCapability([
          RobotMotionSessionProvider(),
          SimulatedToolsSessionProvider(),
          MissionSessionProvider(),
          LaserProfileSessionProvider()
        ], domains)
      ],
      panels: [
        DockPanelDescriptor("machine-control", "Machine", true, true, IconName.Settings),
        DockPanelDescriptor("sensors", "Sensors", false, true, IconName.Radar),
        DockPanelDescriptor("telemetry", "Telemetry", true, true, IconName.Activity),
        DockPanelDescriptor("mission", "Mission", true, true, IconName.Activity)
      ],
      placements: [
        "machine-control" => PanelDockPlacement(defaultRegion: DockRegion.Right, defaultOrder: 10, simulateOrder: 40,
          showNeighbours: [
            "inspector",
            "sensors"
          ],
          menuCommandName: "machine", menuOrder: 70),
        "sensors" => PanelDockPlacement(defaultRegion: DockRegion.Left, defaultOrder: 20, simulateOrder: 20,
          showNeighbours: [
            "hierarchy",
            "inspector",
            "machine-control"
          ], fallbackEdge: DockDropZone.Left, menuCommandName: "sensors", menuOrder: 60),
        "telemetry" => PanelDockPlacement(defaultRegion: DockRegion.Bottom, defaultOrder: 10,
          showNeighbours: ["console"],
          fallbackEdge: DockDropZone.Bottom, menuCommandName: "telemetry", menuOrder: 100),
        "mission" => PanelDockPlacement(simulateOrder: 10, showNeighbours: ["sensors", "inspector"])
      ],
      registerPanels: (_workspace, contents, host) -> {
        contents.push(DockPanelContent.observing("machine-control", context -> {
          if (serviceOf(host)?.isGeometryPreviewOpen() == true) return machinePreviewLock(host, context);
          final machine = MachineControlHosts.of(host);
          if (machine == null) return Text("Machine controls are unavailable for this host.");
          return resolveMachinePanel(host).build(machine, context);
        }));
        contents.push(DockPanelContent.observing("sensors", context -> {
          final sensors = SensorPanelHosts.of(host);
          if (sensors == null) return Text("Sensor editing is unavailable for this host.");
          return serviceOf(host)?.isPartDocument() == true ? Text("Sensor editing is available in scene documents.")
            : sensorPanel.build(sensors, context);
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
        viewportOverlays: context -> {
      final layers:Array<ViewportOverlayLayer> = [];
      final scene = context.scene;
      if (scene != null) layers.push(RobotViewportOverlayLayer.forScene(scene));
      return layers;
    },
      onDocumentChanged: host -> {
      existingMachineControlPanel(host)?.cancelGesture();
    },
      onFrameUpdate: host -> {
      final service = serviceOf(host);
      if (service != null) {
        final monitor = host.extensions.getOrCreate(SimulationMonitor.HOST_KEY, () -> SimulationMonitor());
        final laser = laserFailure(service.simulation);
        if (laser != monitor.reportedLaserFailure) {
          monitor.reportedLaserFailure = laser;
          if (laser != null) host.reportFailure("Laser profiler: " + laser);
        }
        for (text in service.takeLiveDisplayNotices()) host.log(text);
        if (service.hasLiveDisplays()
          && service.advanceLiveDisplays(LiveControls(MachineControlModel.axes(service.machineDocument),
          host.isSimulationStopping() ? null : LiveControls.simulated(service.simulation)))) {
          service.requestFrame();
        }
        final jogs = service.takeLiveJogs();
        if (jogs.length > 0) service.applyLiveJogs(jogs);
      }
      final machine = MachineControlHosts.of(host);
      if (machine != null) {
        final machineOpen = host.workspace.isOpen("machine-control");
        if (machineOpen) resolveMachinePanel(host).update(machine);
        else existingMachineControlPanel(host)?.cancelGesture();
        existingMachineControlPanel(host)?.updateLive(machine, machineOpen);
      }
      if (host.workspace.isOpen("mission")) {
        final controller = service?.missionController;
        if (controller != null) MissionPanel.of(host).update(controller);
      }
    }
    });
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
