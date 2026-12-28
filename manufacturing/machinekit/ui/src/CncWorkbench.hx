package machinekit.ui;

import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import machinekit.process.foam.WireCutSessionProvider;
import machinekit.process.guard.EnclosureGuardSessionProvider;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.pressbrake.SheetStockSessionProvider;
import machinekit.process.program.MachineDigitalProgramSessionProvider;
import machinekit.process.program.MachineProgramSessionProvider;
import machinekit.ui.CncHostService.CncHostServices;
import machinekit.ui.CncPanel.PrinterControls;
import processkit.moonraker.MoonrakerStatus;
import processkit.moonraker.PrinterLink;
import processkit.moonraker.PrinterLink.PrinterConfirmation;
import processkit.moonraker.PrinterLink.PrinterPhase;
import processkit.session.SessionProvider;
import simkit.ui.SessionProviderCapability;
import simkit.ui.SimulationControlSurface.MachineDocumentSurface;
import simkit.ui.SimulationControlSurface.MachineProcessReport;
import simkit.ui.SimulationHostService;
import simkit.ui.SimulationHostService.SimulationHostServices;
import std.Disposable;
import std.Observable;
import toolpathkit.motion.CncSessionProvider;
import toolpathkit.motion.PrintSessionProvider;

/** Per-host live Moonraker printer connection and digital-twin mirror state, stored in `WorkbenchHost.extensions`. */
class PrinterHostState implements Observable implements Disposable {
  public static final HOST_KEY = ExtensionKey<PrinterHostState>("cnc.printer-host-state",
    raw -> raw as? PrinterHostState);
  public static inline final PRINTER_MIRRORING = "Mirror is on: the model follows the real printer.";

  /** The document whose printer model follows the machine `link` is connected to, and its design pose. */
  public var mirrored:Null<PrinterMirror> = null;
  public var mirrorPrinter:Bool {
    get return mirrored != null;
  }
  /** Whether the model follows the real printer, or why it stopped; null when nothing is to be told. */
  public var mirrorNote:Null<String> = null;
  public var reportedSummary:String = "";
  public var revision:Int = 0;
  @:unobservable public var reportedConfirmation:Null<PrinterConfirmation> = null;
  @:unobservable public var reportedPhase:PrinterPhase = PrinterPhase.Disconnected;

  public final link:PrinterLink;
  /** The document in front, whose print job the commands send. */
  public var document:MachineDocumentSurface {
    get return machine.machineDocument;
  }

  public function new(final host:WorkbenchHost, final machine:SimulationHostService, final service:CncHostService) {
    link = PrinterLink(service.printerEventPump());
    link.onStatus = status -> follow(status);
    link.onEvent = (text, failed) -> reported(text, failed);
  }

  public function mirrorBlocked():Null<String>
    return PrinterMirror.blocked(document, host.isSimulationActive(), machine.isGeometryPreviewOpen());

  public function startMirror():Void {
    final why = mirrorBlocked();
    if (why != null) throw 'Cannot mirror the machine: $why';
    mirrored = PrinterMirror(document);
    mirrorNote = PRINTER_MIRRORING;
  }

  public function stopMirror(?why:String):String {
    final mirror = mirrored;
    mirrored = null;
    var note = why == null ? "Mirror is off." : 'Mirror stopped: $why.';
    // A closed tab has no model left to put back.
    if (mirror != null && service.isDocumentOpen(mirror.project)) {
      try {
        mirror.restore();
        note += " The model is back in its design pose.";
      } catch (error:Exception) note += ' The design pose could not be restored: ${error.message}';
    }
    mirrorNote = why == null ? null : note;
    return note;
  }

  /** The twin follows the machine: each state the machine reports moves the printer in the model there. */
  public function follow(status:MoonrakerStatus):Void {
    final mirror = mirrored;
    if (mirror == null) return;
    var why = document != mirror.project ? "another document is in front" : mirrorBlocked();
    if (why == null) {
      try {
        final limit = mirror.follow(status);
        if (limit != null) {
          mirrorNote = '$PRINTER_MIRRORING $limit';
          host.log(limit);
        }
      } catch (error:Exception) why = error.message;
    }
    if (why != null) host.reportFailure(stopMirror(why));
    host.invalidateView();
  }

  public function reported(text:String, failed:Bool):Void {
    if (failed) host.reportFailure("Printer: " + text);
    else host.log("Printer: " + text);
    host.invalidateView();
  }

  public function poll():Void {
    link.poll(std.time.Clock.unixTime());
    final summary = link.summary();
    final confirm = link.confirmation;
    final phase = link.phase();
    final changed = summary != reportedSummary || confirm != reportedConfirmation || phase != reportedPhase;
    if (summary != reportedSummary) reportedSummary = summary;
    if (phase != reportedPhase) {
      reportedPhase = phase;
      if (link.active() || link.error != null) host.log(summary);
    }
    if (confirm != reportedConfirmation) reportedConfirmation = confirm;
    if (changed) {
      revision++;
      host.invalidateView();
    }
  }

  public function dispose():Void link.disconnect();
}

/** Contributions to `CncWorkbench` from other kits. Host services come from `WorkbenchHost.extensions`. */
typedef CncWorkbenchOptions = {
  /** Extra providers inserted right before `EnclosureGuardSessionProvider` so they can register guarded state first. */
  ?extraSessionProviders:Array<SessionProvider>,
  ?capabilities:Array<WorkbenchCapability>,
  ?processReports:Array<() -> MachineProcessReport>,
  ?viewportHeader:(WorkbenchHost, Float) -> Null<View>
}

/** CNC / Machining workbench: stock cutting, printing, wire-cut, press-brake, and pluggable machine reports. */
class CncWorkbench {
  static final stockKind = StockSimulationKind();

  /** Registers native hardware display and LED drivers once per host startup. */
  public static function registerHardwareDrivers():Void {
    #if !wasm
    // The drivers for the live displays the editor knows how to fill (the web build has no native pendant core yet).
    machinekit.pendant.device.PendantDisplayDriver.register();
    machinekit.pendant.device.PendantLedDriver.register();
    #end
  }

  /** Returns the per-host `PrinterHostState` if it has already been created, without allocating one. */
  public static function existingPrinter(host:WorkbenchHost):Null<PrinterHostState>
    return host.extensions.get(PrinterHostState.HOST_KEY);

  /** Returns the per-host `PrinterHostState`, made on first access; null for a host without the printer's services. */
  public static function printerOf(host:WorkbenchHost):Null<PrinterHostState> {
    final machine = host.extensions.get(SimulationHostServices.HOST);
    final service = host.extensions.get(CncHostServices.HOST);
    if (machine == null || service == null) return null;
    return host.extensions.getOrCreate(PrinterHostState.HOST_KEY, () -> PrinterHostState(host, machine, service));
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

  /**
   * Default machining session providers in deterministic build order (sheets before tools, guarded processes
   * before `EnclosureGuardSessionProvider`).
   */
  public static function defaultSessionProviders(?extraBeforeGuard:Array<SessionProvider>):Array<SessionProvider> {
    final providers:Array<SessionProvider> = [
      SheetStockSessionProvider(),
      CncSessionProvider(),
      PressBrakeSessionProvider(),
      PrintSessionProvider(),
      WireCutSessionProvider(),
      MachineProgramSessionProvider(),
      MachineDigitalProgramSessionProvider()
    ];
    if (extraBeforeGuard != null) {
      for (provider in extraBeforeGuard) providers.push(provider);
    }
    providers.push(EnclosureGuardSessionProvider());
    return providers;
  }

  public static function create(?options:CncWorkbenchOptions):Workbench {
    registerHardwareDrivers();
    final processReports = options?.processReports;
    final capabilities:Array<WorkbenchCapability> = [
      SessionProviderCapability(defaultSessionProviders(options?.extraSessionProviders))
    ];
    final extraCapabilities = options?.capabilities;
    if (extraCapabilities != null) {
      for (capability in extraCapabilities) capabilities.push(capability);
    }

    function resolvePanel(host:WorkbenchHost):CncPanel {
      return panelFor(host, panel -> {
        if (processReports != null) {
          for (factory in processReports) panel.attachReport(factory());
        }
        final printer = printerOf(host);
        if (printer != null) {
          panel.printerControls = PrinterControls(printer.link, host.commands, () -> printer.mirrorNote);
        }
      });
    }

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
      capabilities: capabilities,
      panels: [DockPanelDescriptor("cnc", "CNC", true, true, IconName.Terminal)],
      registerPanels: (_workspace, contents, host) -> {
        contents.push(DockPanelContent.observing("cnc", _ -> {
          final simulation = host.extensions.get(SimulationHostServices.HOST)?.simulation;
          if (simulation == null) {
            return haxeon.ui.widgets.text.Text("CNC panel is unavailable for this host.");
          }
          final printer = printerOf(host);
          if (printer == null) return resolvePanel(host).build(simulation, host.themeTokens());
          final _ = printer.revision;
          final link = printer.link;
          final hasPrinter = link.active() || link.error != null || link.errorMessage() != null;
          return resolvePanel(host).build(simulation,
            host.themeTokens(),
            hasPrinter ? link.summary() : null,
            hasPrinter ? link : null,
            () -> {
              printer.revision++;
              host.invalidateView();
            });
        }));
      },
        viewportHeader: options?.viewportHeader,
        onFrameUpdate: host -> {
      if (!host.workspace.isOpen("cnc")) return;
      final machine = host.extensions.get(SimulationHostServices.HOST);
      if (machine != null) resolvePanel(host).update(machine.simulation, machine.machineDocument);
    }
    });
  }
}
