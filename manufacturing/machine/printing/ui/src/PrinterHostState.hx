package materia.machine.printing.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.HostServices;
import app.core.workbench.HostServices.DocumentTabsHostService;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.machine.sim.ui.MachineSimulationHostService;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.process.moonraker.MoonrakerStatus;
import materia.process.moonraker.PrinterLink;
import materia.process.moonraker.PrinterLink.PrinterConfirmation;
import materia.process.moonraker.PrinterLink.PrinterPhase;
import std.Disposable;
import std.Observable;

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

  /** The host's printer state if it has been made, without making one. */
  public static function existing(host:WorkbenchHost):Null<PrinterHostState> return host.extensions.get(HOST_KEY);

  /** The host's printer state, made on first access; null for a host without the printer's services. */
  public static function of(host:WorkbenchHost):Null<PrinterHostState> {
    final machine = host.extensions.get(MachineSimulationServices.HOST);
    final service = host.extensions.get(HostServices.TABS);
    if (machine == null || service == null) return null;
    return host.extensions.getOrCreate(HOST_KEY, () -> PrinterHostState(host, machine, service));
  }

  public final link:PrinterLink;
  /** The document in front, whose print job the commands send. */
  public var document:MachineDocumentSurface {
    get return machine.machineDocument;
  }

  public function new(final host:WorkbenchHost, final machine:MachineSimulationHostService,
      final service:DocumentTabsHostService) {
    link = PrinterLink(service.eventPump());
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
    if (mirror != null && service.isDocumentSurfaceOpen(mirror.project)) {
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
