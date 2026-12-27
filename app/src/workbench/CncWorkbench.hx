package app.workbench;

import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchDescriptor;

import app.Main.ReferenceEditorApp;
import app.editor.commands.MachiningCommands;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import hobber.session.HobbingProgramPlayer;
import hobber.session.HobbingSessionProvider;
import hobber.ui.HobberCupControls;
import hobber.ui.HobberScenePanel;
import hobber.ui.HobbingGearReport;
import hobber.ui.HobbingReportData;
import machinekit.process.foam.WireCutSessionProvider;
import machinekit.process.guard.EnclosureGuardSessionProvider;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.pressbrake.SheetStockSessionProvider;
import machinekit.process.program.MachineDigitalProgramSessionProvider;
import machinekit.process.program.MachineProgramSessionProvider;
import machinekit.ui.CncPanel;
import machinekit.ui.MachineControlPanel.MachineControlExtension;
import machinekit.ui.SimulationControlSurface.MachineProcessReport;
import machinekit.ui.StockSimulationKind;
import processkit.session.SessionMembers;
import toolpathkit.motion.CncSessionProvider;
import toolpathkit.motion.PrintSessionProvider;

/** Built-in CNC / Machining workbench: stock cutting, printing, wire-cut, press-brake, and hobbing providers. */
class CncWorkbench {
  static final stockKind = StockSimulationKind();

  /** Creates a `MachineProcessReport` presenting live gear-hobbing telemetry inside `CncPanel`. */
  public static function hobbingReport():MachineProcessReport return HobbingProcessReport();

  /** Creates a `MachineControlExtension` presenting flexspline cup controls inside `MachineControlPanel`. */
  public static function hobberCupControls():MachineControlExtension return HobberCupControls();

  /** Returns the per-host `CncPanel`, creating and wiring its hobbing report and printer controls on first access. */
  public static function panelFor(host:ReferenceEditorApp):CncPanel {
    return host.extensions.getOrCreate(CncPanel.HOST_KEY, () -> {
      final panel = CncPanel();
      panel.attachReport(hobbingReport());
      panel.printerControls = CncPanel.PrinterControls(host.printerLink, host.commands);
      return panel;
    });
  }

  public static function create():Workbench {
    return DeclaredWorkbench(WorkbenchDescriptor("cnc", "CNC", Machining,
      "Run machining programs and prints, and cut stock", true, [
        "scene.create-stock-simulation",
        "printer.connect",
        "printer.settings",
        "printer.reconnect",
        "printer.disconnect",
        "printer.upload",
        "printer.send",
        "printer.install-config",
        "printer.pause",
        "printer.resume",
        "printer.cancel",
        "printer.confirm",
        "printer.dismiss-confirmation",
        "printer.dismiss-error",
        "printer.mirror"
      ], [
        Cad,
        Assembly
      ]), MachiningCommands.register, {kinds: [stockKind],
      providers: [
        SheetStockSessionProvider(),
        CncSessionProvider(),
        PressBrakeSessionProvider(),
        PrintSessionProvider(),
        WireCutSessionProvider(),
        MachineProgramSessionProvider(),
        MachineDigitalProgramSessionProvider(),
        HobbingSessionProvider(),
        EnclosureGuardSessionProvider()
      ],
      panels: [DockPanelDescriptor("cnc", "CNC", true, true, IconName.Terminal)],
      registerPanels: (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("cnc", _ -> {
            final _ = host.printerRevision;
            final hasPrinter = host.printerLink.active() || host.printerLink.error != null
              || host.printerLink.errorMessage() != null;
            return panelFor(host).build(host.simulation,
              host.appearance.theme.tokens,
              hasPrinter ? host.printerLink.summary() : null,
              hasPrinter ? host.printerLink : null,
              () -> {
                host.printerRevision++;
                host.invalidateView();
              });
          }));
        }
      },
        viewportHeader: (host, availableWidth) -> host is ReferenceEditorApp
        ? HobberScenePanel.build(host, host.simulation, host.session, availableWidth) : null,
        onFrameUpdate: host -> {
      if (host is ReferenceEditorApp && host.workspace.isOpen("cnc")) {
        panelFor(host).update(host.simulation, host.session);
      }
    }
    });
  }
}

private class HobbingProcessReport implements MachineProcessReport {
  final report = HobbingReportData();
  final nextReport = HobbingReportData();

  public function new() {}

  public function update(members:SessionMembers):Bool {
    final player = HobbingSessionProvider.player(members);
    if (player == null) return false;
    populate(player, nextReport);
    final mask = std.Diff.mask(report.telemetry, nextReport.telemetry);
    if (report.measurement != nextReport.measurement) report.measurement = nextReport.measurement;
    if (mask != 0) report.telemetry = nextReport.telemetry;
    return true;
  }

  public function build():View return HobbingGearReport(report);

  static function populate(player:HobbingProgramPlayer, data:HobbingReportData):Void {
    final stock = player.stock;
    final telemetry = data.telemetry;
    telemetry.complete = player.completed;
    telemetry.failure = player.failure;
    telemetry.status = if (player.failure != null) "Stopped" else if (player.handling != null) player.handling.phase
      else if (player.completed) "Cycle complete" else "Cutting";
    telemetry.seconds = player.elapsed;
    telemetry.syncArcsec = player.syncError * 648000 / Math.PI;
    telemetry.contacts = stock.collisions;
    telemetry.windows = stock.stream.passes;
    telemetry.poses = stock.stream.poses;
    telemetry.buffered = stock.stream.peakFrames;
    telemetry.stockKiB = Math.round(stock.maxBytes / 1024);
    telemetry.cutting = stock.forces.maxTangential;
    telemetry.radial = stock.forces.maxRadial;
    telemetry.power = stock.forces.maxPower;
    telemetry.hobTorque = stock.forces.maxHobTorque;
    telemetry.tableTorque = stock.forces.maxTableTorqueBound;
    telemetry.materialBasis = stock.forces.material.basis;
    data.measurement = stock.measurement;
    telemetry.inspectionFailure = stock.measurementFailure;
    data.telemetry = telemetry;
  }
}
