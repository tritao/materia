package machinekit.ui;

import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import machinekit.ui.CncPanel.PrinterControls;
import processkit.moonraker.MoonrakerStatus;
import processkit.moonraker.PrinterLink;
import processkit.moonraker.PrinterLink.PrinterConfirmation;
import processkit.moonraker.PrinterLink.PrinterPhase;
import simkit.ui.MachineControlPanel.MachineControlHost;
import simkit.ui.SimulationControlSurface;
import simkit.ui.SimulationControlSurface.MachineDocumentSurface;
import simkit.ui.SimulationControlSurface.MachineProcessReport;
import std.Disposable;
import std.Observable;

/** Host callbacks decoupling `PrinterHostState` from concrete editor application types. */
typedef PrinterHostHooks = {
  final activeDocument:() -> MachineDocumentSurface;
  final isSimulationActive:() -> Bool;
  final isKinematicPreview:() -> Bool;
  final isDocumentOpen:(MachineDocumentSurface) -> Bool;
  final setMirrorNote:(Null<String>) -> Void;
  final log:(String) -> Void;
  final reportFailure:(String) -> Void;
  final invalidateView:() -> Void;
}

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
  public var reportedSummary:String = "";
  public var revision:Int = 0;
  @:unobservable public var reportedConfirmation:Null<PrinterConfirmation> = null;
  @:unobservable public var reportedPhase:PrinterPhase = PrinterPhase.Disconnected;

  public function new(public final link:PrinterLink, final hooks:PrinterHostHooks) {
    link.onStatus = status -> follow(status);
    link.onEvent = (text, failed) -> reported(text, failed);
  }

  public function mirrorBlocked():Null<String>
    return PrinterMirror.blocked(hooks.activeDocument(), hooks.isSimulationActive(), hooks.isKinematicPreview());

  public function startMirror():Void {
    final why = mirrorBlocked();
    if (why != null) throw 'Cannot mirror the machine: $why';
    mirrored = PrinterMirror(hooks.activeDocument());
    hooks.setMirrorNote(PRINTER_MIRRORING);
  }

  public function stopMirror(?why:String):String {
    final mirror = mirrored;
    mirrored = null;
    var note = why == null ? "Mirror is off." : 'Mirror stopped: $why.';
    // A closed tab has no model left to put back.
    if (mirror != null && hooks.isDocumentOpen(mirror.project)) {
      try {
        mirror.restore();
        note += " The model is back in its design pose.";
      } catch (error:Exception) note += ' The design pose could not be restored: ${error.message}';
    }
    hooks.setMirrorNote(why == null ? null : note);
    return note;
  }

  /** The twin follows the machine: each state the machine reports moves the printer in the model there. */
  public function follow(status:MoonrakerStatus):Void {
    final mirror = mirrored;
    if (mirror == null) return;
    var why = hooks.activeDocument() != mirror.project ? "another document is in front" : mirrorBlocked();
    if (why == null) {
      try {
        final limit = mirror.follow(status);
        if (limit != null) {
          hooks.setMirrorNote('$PRINTER_MIRRORING $limit');
          hooks.log(limit);
        }
      } catch (error:Exception) why = error.message;
    }
    if (why != null) hooks.reportFailure(stopMirror(why));
    hooks.invalidateView();
  }

  public function reported(text:String, failed:Bool):Void {
    if (failed) hooks.reportFailure("Printer: " + text);
    else hooks.log("Printer: " + text);
    hooks.invalidateView();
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
      if (link.active() || link.error != null) hooks.log(summary);
    }
    if (confirm != reportedConfirmation) reportedConfirmation = confirm;
    if (changed) {
      revision++;
      hooks.invalidateView();
    }
  }

  public function dispose():Void link.disconnect();
}

/** Optional host-side extensions wired into `CncWorkbench` (commands, providers, reports, printer, viewport header). */
typedef CncWorkbenchOptions = {
  ?registerCommands:(CommandRegistry, WorkbenchHost) -> Void,
  ?capabilities:Array<WorkbenchCapability>,
  ?processReports:Array<() -> MachineProcessReport>,
  ?printerHost:(WorkbenchHost) -> PrinterHostState,
  ?simulation:(WorkbenchHost) -> Null<SimulationControlSurface>,
  ?document:(WorkbenchHost) -> Null<MachineDocumentSurface>,
  ?viewportHeader:(WorkbenchHost, Float) -> Null<View>,
  ?panelOpen:(WorkbenchHost, String) -> Bool
}

/** CNC / Machining workbench: stock cutting, printing, wire-cut, press-brake, and pluggable machine reports. */
class CncWorkbench {
  static final stockKind = StockSimulationKind();

  /** Returns the per-host `PrinterHostState` if it has already been created, without allocating one. */
  public static function existingPrinter(host:WorkbenchHost):Null<PrinterHostState>
    return host.extensions.get(PrinterHostState.HOST_KEY);

  /** Returns the per-host `PrinterHostState`, creating it via `create` on first access. */
  public static function printerOf(host:WorkbenchHost, escaping create:() -> PrinterHostState):PrinterHostState
    return host.extensions.getOrCreate(PrinterHostState.HOST_KEY, create);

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

  public static function create(?options:CncWorkbenchOptions):Workbench {
    final registerCommands = options?.registerCommands;
    final processReports = options?.processReports;
    final printerHost = options?.printerHost;
    final simulationFn = options?.simulation;
    final documentFn = options?.document;
    final viewportHeaderFn = options?.viewportHeader;
    final panelOpenFn = options?.panelOpen;

    function resolveSimulation(host:WorkbenchHost):Null<SimulationControlSurface> {
      if (simulationFn != null) return simulationFn(host);
      return host is MachineControlHost ? host.machineSimulation : null;
    }

    function resolveDocument(host:WorkbenchHost):Null<MachineDocumentSurface> {
      if (documentFn != null) return documentFn(host);
      return host is MachineControlHost ? host.machineSession : null;
    }

    function resolvePanel(host:WorkbenchHost):CncPanel {
      return panelFor(host, panel -> {
        if (processReports != null) {
          for (factory in processReports) panel.attachReport(factory());
        }
        if (printerHost != null) {
          panel.printerControls = PrinterControls(printerHost(host).link, host.commands);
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
      ]), (commands, host) -> {
        if (registerCommands != null) registerCommands(commands, host);
      }, {kinds: [stockKind],
        capabilities: options?.capabilities ?? [],
        panels: [DockPanelDescriptor("cnc", "CNC", true, true, IconName.Terminal)],
        registerPanels: (_workspace, contents, host) -> {
          contents.push(DockPanelContent.observing("cnc", _ -> {
            final simulation = resolveSimulation(host);
            if (simulation == null) {
              return haxeon.ui.widgets.text.Text("CNC panel is unavailable for this host.");
            }
            if (printerHost == null) {
              return resolvePanel(host).build(simulation, host.themeTokens());
            }
            final printer = printerHost(host);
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
          viewportHeader: (host, availableWidth) -> viewportHeaderFn == null
          ? null : viewportHeaderFn(host, availableWidth),
          onFrameUpdate: host -> {
      final isOpen = panelOpenFn != null ? panelOpenFn(host, "cnc") : host.workspace.isOpen("cnc");
      if (!isOpen) return;
      final simulation = resolveSimulation(host);
      if (simulation != null) resolvePanel(host).update(simulation, resolveDocument(host));
    }
    });
  }
}
