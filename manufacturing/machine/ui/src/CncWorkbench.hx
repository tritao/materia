package materia.machine.ui;

import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchContributions;
import app.core.workbench.WorkbenchDescriptor;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import materia.machine.process.guard.EnclosureGuardSessionProvider;
import materia.machine.process.program.MachineDigitalProgramSessionProvider;
import materia.machine.process.program.MachineProgramSessionProvider;
import materia.machine.ui.CncCapabilities.CncProcessCapability;
import materia.machine.ui.CncCapabilities.PrinterControlsCapability;
import materia.machine.sim.ui.MachineCapabilities.ProcessReportCapability;
import materia.machine.stock.ui.StockSimulationKind;
import materia.sim.ui.SessionProviderCapability;
import materia.toolpath.motion.CncSessionProvider;

/** CNC / Machining workbench: stock cutting and machining programs, to which processes add their sessions and panels. */
class CncWorkbench {
  static final stockKind = StockSimulationKind();

  /** Registers native hardware display/LED drivers once per host startup. */
  public static function registerHardwareDrivers():Void {
    #if !wasm
    // The drivers for the live displays the editor knows how to fill (the web build has no native pendant core yet).
    materia.machine.pendant.device.PendantDisplayDriver.register();
    materia.machine.pendant.device.PendantLedDriver.register();
    #end
  }

  /** Returns the per-host `CncPanel` if it has already been created, without allocating one. */
  public static function existingPanel(host:WorkbenchHost):Null<CncPanel>
    return host.extensions.get(CncPanel.HOST_KEY);

  /** Returns the per-host `CncPanel`, creating and optionally configuring it on first access. */
  public static function panelFor(host:WorkbenchHost, escaping ?configure:(CncPanel) -> Void):CncPanel {
    return host.extensions.getOrCreate(CncPanel.HOST_KEY, () -> {
      final panel = CncPanel();
      if (configure != null) configure(panel);
      return panel;
    });
  }

  public static function create(?contributed:WorkbenchContributions):Workbench {
    registerHardwareDrivers();
    final reports = contributed?.capabilitiesMatching(cap -> cap as? ProcessReportCapability) ?? [];
    final printers = contributed?.capabilitiesMatching(cap -> cap as? PrinterControlsCapability) ?? [];
    final processes = contributed?.capabilitiesMatching(cap -> cap as? CncProcessCapability) ?? [];

    function resolvePanel(host:WorkbenchHost):CncPanel {
      return panelFor(host, panel -> {
        for (report in reports) panel.attachReport(report.create());
        for (printer in printers) panel.printerSection = printer.create(host);
      });
    }

    return DeclaredWorkbench(WorkbenchDescriptor("cnc", "CNC", Machining,
      "Run machining programs and prints, and cut stock", true, [
        "scene.create-stock-simulation",
        "cam.load-job-simulation",
        "cam.add-face-operation"
      ], [
        Cad,
        Assembly
      ]), (commands, host) -> {
        MachiningCommands.register(commands, host);
      }, {contributed: contributed,
        kinds: [stockKind],
        // In build order: sheets before tools.
        capabilities: [
          SessionProviderCapability([for (process in processes) for (provider in process.stocks) provider]
            .concat([CncSessionProvider()])
            .concat([for (process in processes) for (provider in process.processes) provider])
            .concat([MachineProgramSessionProvider(), MachineDigitalProgramSessionProvider()]))
        ],
        // The guard follows every process it may guard, so that they have registered their state.
        closingCapabilities: [SessionProviderCapability([EnclosureGuardSessionProvider()])],
        panels: [DockPanelDescriptor("cnc", "CNC", true, true, IconName.Terminal)],
        placements: [
          "cnc" => PanelDockPlacement(simulateOrder: 30,
            showNeighbours: ["mission", "machine-control", "inspector", "sensors"], menuCommandName: "cnc",
            menuOrder: 80)
        ],
        registerPanels: (_workspace, contents, host) -> {
          contents.push(DockPanelContent.observing("cnc", _ -> {
            final simulation = host.extensions.get(MachineSimulationServices.HOST)?.machineSimulation;
            if (simulation == null) {
              return haxeon.ui.widgets.text.Text("CNC panel is unavailable for this host.");
            }
            final panel = resolvePanel(host);
            // Reading the revision makes the dock follow what the printer tells.
            final _ = panel.printerSection?.revision();
            return panel.build(simulation, host.themeTokens());
          }));
        },
          onFrameUpdate: host -> {
      if (!host.workspace.isOpen("cnc")) return;
      final machine = host.extensions.get(MachineSimulationServices.HOST);
      if (machine != null) resolvePanel(host).update(machine.machineSimulation, machine.machineDocument);
    }
    });
  }
}
