package materia.sim.ui;

import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchContributions;
import app.core.workbench.WorkbenchDescriptor;
import haxeon.ui.docking.DockNode.DockDropZone;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import materia.sim.ui.SimulationCapabilities.TelemetrySectionCapability;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/**
 * Simulation workbench: transport commands and telemetry. Extensions contribute what is simulated and its panels
 * through `EditorPluginBundle.withWorkbenchContribution("simulation", ...)`.
 */
class SimulationWorkbench {
  public static function create(?contributed:WorkbenchContributions):Workbench {
    var telemetry:Null<TelemetryPanel> = null;
    final sections = contributed?.capabilitiesMatching(cap -> cap as? TelemetrySectionCapability) ?? [];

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
      panels: [
        DockPanelDescriptor("telemetry", "Telemetry", true, true, IconName.Activity)
      ],
      placements: [
        "telemetry" => PanelDockPlacement(defaultRegion: DockRegion.Bottom, defaultOrder: 10,
          showNeighbours: ["console"],
          fallbackEdge: DockDropZone.Bottom, menuCommandName: "telemetry", menuOrder: 100)
      ],
      registerPanels: (_workspace, contents, host) -> {
        contents.push(DockPanelContent.observing("telemetry", _ -> {
          final service = serviceOf(host);
          var active = telemetry;
          if (active == null) {
            active = TelemetryPanel(service?.isDemoDocument() == true, [for (section in sections) section.create()]);
            telemetry = active;
          }
          final tokens = host.themeTokens();
          return active.build(() -> service?.framePresentation(), tokens.surface, tokens.textSecondary,
            service?.simulation);
        }));
      }
    });
  }

  static function serviceOf(host:WorkbenchHost):Null<SimulationHostService>
    return host.extensions.get(SimulationHostServices.HOST);
}
