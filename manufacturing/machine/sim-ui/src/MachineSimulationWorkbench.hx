package materia.machine.sim.ui;

import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.EditorStyles;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchPanel;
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
import materia.machine.sim.ui.EnclosureGuardPanel.EnclosureGuardSection;
import materia.machine.sim.ui.MachineCapabilities.MachineControlCapability;
import materia.machine.sim.ui.MachineCapabilities.MachineGuardCapability;
import materia.machine.sim.ui.MachineControlPanel.MachineControlHosts;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import materia.machine.sim.ui.SensorPanel.SensorPanelHosts;
import materia.process.session.MissionSessionProvider;
import materia.process.session.RobotMotionSessionProvider;
import materia.process.session.SimulatedToolsSessionProvider;
import materia.sim.runtime.SessionMembers;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.ui.SessionProviderCapability;

/** Tracks per-host runtime diagnostics reported on frame updates. */
private class SimulationMonitor {
  public static final HOST_KEY = ExtensionKey<SimulationMonitor>("simulation.monitor",
    raw -> raw as? SimulationMonitor);
  public var reportedLaserFailure:Null<String> = null;

  public function new() {}
}

/** Robots, tools, missions, sensors and manual machine axis controls in the `simulation` workbench. */
class MachineSimulationWorkbench {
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

  /** The machine panel, with the controls and guard that extensions contribute to the simulation workbench. */
  static function resolveMachinePanel(host:WorkbenchHost):MachineControlPanel {
    return machineControlPanel(host, panel -> {
      final capabilities:Array<WorkbenchCapability> = [];
      for (workbench in host.documentSession.workbenches().all()) {
        if (workbench.descriptor().id != "simulation") continue;
        for (capability in workbench.capabilities()) capabilities.push(capability);
      }
      for (capability in capabilities) {
        final control = capability as? MachineControlCapability;
        if (control != null) panel.attachExtension(control.create());
      }
      for (capability in capabilities) {
        final guard = capability as? MachineGuardCapability;
        if (guard != null) panel.attachGuard(guard.create());
      }
    });
  }

  public static function contribution(domains:Array<SimulationDomainContributor>):WorkbenchContribution {
    final sensorPanel = SensorPanel();
    return WorkbenchContribution(capabilities: [
      SessionProviderCapability([
        RobotMotionSessionProvider(),
        SimulatedToolsSessionProvider(),
        MissionSessionProvider(),
        LaserProfileSessionProvider()
      ], domains),
      MachineGuardCapability(() -> EnclosureGuardSection())
    ],
      panels: [WorkbenchPanel(DockPanelDescriptor("machine-control", "Machine", true, true, IconName.Settings),
      host -> DockPanelContent.observing("machine-control", context -> {
        if (serviceOf(host)?.isGeometryPreviewOpen() == true) return machinePreviewLock(host, context);
        final machine = MachineControlHosts.of(host);
        if (machine == null) return Text("Machine controls are unavailable for this host.");
        return resolveMachinePanel(host).build(machine, context);
      }),
        PanelDockPlacement(defaultRegion: DockRegion.Right, defaultOrder: 10, simulateOrder: 40,
        showNeighbours: [
          "inspector",
          "sensors"
        ],
        menuCommandName: "machine", menuOrder: 70)),
        WorkbenchPanel(DockPanelDescriptor("sensors", "Sensors", false, true, IconName.Radar),
        host -> DockPanelContent.observing("sensors", context -> {
      final sensors = SensorPanelHosts.of(host);
      if (sensors == null) return Text("Sensor editing is unavailable for this host.");
      return serviceOf(host)?.isPartDocument() == true ? Text("Sensor editing is available in scene documents.")
        : sensorPanel.build(sensors, context);
    }),
      PanelDockPlacement(defaultRegion: DockRegion.Left, defaultOrder: 20, simulateOrder: 20,
      showNeighbours: [
        "hierarchy",
        "inspector",
        "machine-control"
      ], fallbackEdge: DockDropZone.Left, menuCommandName: "sensors", menuOrder: 60)),
      WorkbenchPanel(DockPanelDescriptor("mission", "Mission", true, true, IconName.Activity),
      host -> DockPanelContent.observing("mission", _ -> {
      final controller = serviceOf(host)?.missionController;
      if (controller == null) return Text("Mission monitor is unavailable for this host.");
      return MissionPanel.of(host).build(controller, host.themeTokens(), () -> {
        host.workspace.open("cnc", "inspector");
        host.workspace.activate("cnc");
        host.invalidateView();
      });
    }),
      PanelDockPlacement(simulateOrder: 10, showNeighbours: ["sensors", "inspector"]))],
      viewportOverlays: context -> {
      final layers:Array<ViewportOverlayLayer> = [];
      final scene = context.scene;
      if (scene != null) layers.push(RobotViewportOverlayLayer.forScene(scene));
      return layers;
    },
      onDocumentChanged: host -> {
      existingMachineControlPanel(host)?.cancelGesture();
    },
      onFrameUpdate: updateFrame);
  }

  static function updateFrame(host:WorkbenchHost):Void {
    final service = serviceOf(host);
    if (service != null) {
      final monitor = host.extensions.getOrCreate(SimulationMonitor.HOST_KEY, () -> SimulationMonitor());
      final laser = laserFailure(service.machineSimulation);
      if (laser != monitor.reportedLaserFailure) {
        monitor.reportedLaserFailure = laser;
        if (laser != null) host.reportFailure("Laser profiler: " + laser);
      }
      for (text in service.takeLiveDisplayNotices()) host.log(text);
      if (service.hasLiveDisplays()
        && service.advanceLiveDisplays(LiveControls(MachineControlModel.axes(service.machineDocument),
        host.isSimulationStopping() ? null : LiveControls.simulated(service.machineSimulation)))) {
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

  static function serviceOf(host:WorkbenchHost):Null<MachineSimulationHostService>
    return host.extensions.get(MachineSimulationServices.HOST);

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
