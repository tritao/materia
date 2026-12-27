package app.workbench;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;

import app.Main.ReferenceEditorApp;
import app.editor.commands.MachiningCommands;
import haxeon.platform.event.EventPump;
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
import machinekit.ui.PrinterMirror;
import machinekit.ui.SimulationControlSurface.MachineProcessReport;
import machinekit.ui.StockSimulationKind;
import processkit.moonraker.MoonrakerStatus;
import processkit.moonraker.PrinterLink;
import processkit.moonraker.PrinterLink.PrinterConfirmation;
import processkit.moonraker.PrinterLink.PrinterPhase;
import processkit.session.SessionMembers;
import std.Disposable;
import std.Observable;
import toolpathkit.motion.CncSessionProvider;
import toolpathkit.motion.PrintSessionProvider;

/** Per-host live Moonraker printer connection and digital-twin mirror state, stored in `WorkbenchHost.extensions`. */
class PrinterHostState implements Observable implements Disposable {
  public static final HOST_KEY = ExtensionKey<PrinterHostState>("cnc.printer-host-state",
    raw -> raw as? PrinterHostState);
  public static inline final PRINTER_MIRRORING = "Mirror is on: the model follows the real printer.";

  public final link:PrinterLink;
  /** The document whose printer model follows the machine `link` is connected to, and its design pose. */
  public var mirrored:Null<PrinterMirror> = null;
  public var mirrorPrinter:Bool {
    get return mirrored != null;
  }
  public var reportedSummary:String = "";
  public var revision:Int = 0;
  @:unobservable public var reportedConfirmation:Null<PrinterConfirmation> = null;
  @:unobservable public var reportedPhase:PrinterPhase = PrinterPhase.Disconnected;

  public function new(?events:EventPump) {
    link = PrinterLink(events);
  }

  public function mirrorBlocked(app:ReferenceEditorApp):Null<String>
    return PrinterMirror.blocked(app.session, app.simulation.isActive(), app.kinematicPreview != null);

  public function startMirror(app:ReferenceEditorApp):Void {
    final why = mirrorBlocked(app);
    if (why != null) throw 'Cannot mirror the machine: $why';
    mirrored = PrinterMirror(app.session);
    CncWorkbench.panelFor(app).mirrorNote = PRINTER_MIRRORING;
  }

  public function stopMirror(app:ReferenceEditorApp, ?why:String):String {
    final mirror = mirrored;
    mirrored = null;
    var note = why == null ? "Mirror is off." : 'Mirror stopped: $why.';
    // A closed tab has no model left to put back.
    if (mirror != null) {
      for (tab in app.tabs.openTabs) {
        if (tab.session == mirror.project) {
          try {
            mirror.restore();
            note += " The model is back in its design pose.";
          } catch (error:Exception) note += ' The design pose could not be restored: ${error.message}';
        }
      }
    }
    CncWorkbench.panelFor(app).mirrorNote = why == null ? null : note;
    return note;
  }

  /** The twin follows the machine: each state the machine reports moves the printer in the model there. */
  public function follow(app:ReferenceEditorApp, status:MoonrakerStatus):Void {
    final mirror = mirrored;
    if (mirror == null) return;
    var why = app.session != mirror.project ? "another document is in front" : mirrorBlocked(app);
    if (why == null) {
      try {
        final limit = mirror.follow(status);
        if (limit != null) {
          CncWorkbench.panelFor(app).mirrorNote = '$PRINTER_MIRRORING $limit';
          app.log(limit);
        }
      } catch (error:Exception) why = error.message;
    }
    if (why != null) app.reportFailure(stopMirror(app, why));
    app.invalidateView();
  }

  public function reported(app:ReferenceEditorApp, text:String, failed:Bool):Void {
    if (failed) app.reportFailure("Printer: " + text);
    else app.log("Printer: " + text);
    app.invalidateView();
  }

  public function poll(app:ReferenceEditorApp):Void {
    link.poll(std.time.Clock.unixTime());
    final summary = link.summary();
    final confirm = link.confirmation;
    final phase = link.phase();
    final changed = summary != reportedSummary || confirm != reportedConfirmation || phase != reportedPhase;
    if (summary != reportedSummary) reportedSummary = summary;
    if (phase != reportedPhase) {
      reportedPhase = phase;
      if (link.active() || link.error != null) app.log(summary);
    }
    if (confirm != reportedConfirmation) reportedConfirmation = confirm;
    if (changed) {
      revision++;
      app.invalidateView();
    }
  }

  public function dispose():Void link.disconnect();
}

/** Built-in CNC / Machining workbench: stock cutting, printing, wire-cut, press-brake, and hobbing providers. */
class CncWorkbench {
  static final stockKind = StockSimulationKind();

  /** Creates a `MachineProcessReport` presenting live gear-hobbing telemetry inside `CncPanel`. */
  public static function hobbingReport():MachineProcessReport return HobbingProcessReport();

  /** Creates a `MachineControlExtension` presenting flexspline cup controls inside `MachineControlPanel`. */
  public static function hobberCupControls():MachineControlExtension return HobberCupControls();

  /** Returns the per-host `PrinterHostState`, creating and wiring its Moonraker link callbacks on first access. */
  public static function printerOf(host:ReferenceEditorApp):PrinterHostState {
    return host.extensions.getOrCreate(PrinterHostState.HOST_KEY, () -> {
      final state = PrinterHostState(host.hostContext?.events);
      state.link.onStatus = status -> state.follow(host, status);
      state.link.onEvent = (text, failed) -> state.reported(host, text, failed);
      return state;
    });
  }

  /** Returns the per-host `PrinterHostState` if it has already been created, without allocating one. */
  public static function existingPrinter(host:WorkbenchHost):Null<PrinterHostState>
    return host.extensions.get(PrinterHostState.HOST_KEY);

  /** Returns the per-host `CncPanel`, creating and wiring its hobbing report and printer controls on first access. */
  public static function panelFor(host:ReferenceEditorApp):CncPanel {
    return host.extensions.getOrCreate(CncPanel.HOST_KEY, () -> {
      final panel = CncPanel();
      panel.attachReport(hobbingReport());
      panel.printerControls = CncPanel.PrinterControls(printerOf(host).link, host.commands);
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
            final printer = printerOf(host);
            final _ = printer.revision;
            final link = printer.link;
            final hasPrinter = link.active() || link.error != null || link.errorMessage() != null;
            return panelFor(host).build(host.simulation,
              host.appearance.theme.tokens,
              hasPrinter ? link.summary() : null,
              hasPrinter ? link : null,
              () -> {
                printer.revision++;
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
