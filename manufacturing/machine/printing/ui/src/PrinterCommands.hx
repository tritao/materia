package materia.machine.printing.ui;

import app.core.workbench.HostServices;
import app.core.workbench.HostServices.HostConfirmationRequest;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.settings.SettingDefinition.SettingOptions;
import haxeon.ui.settings.SettingsRegistry;
import materia.machine.printing.KlipperConfig;
import materia.project.FileAccess;
import std.collections.ReadonlyArray;

/**
 * The commands for a printer running Klipper behind Moonraker: connect to it, send it the project's print or a Klipper
 * config, and steer. What starts heaters, restarts the firmware or ends a print is only asked for by its command
 * (`PrinterLink.confirmation`), and done when the user agrees.
 */
class PrinterCommands {
  /** The command ids `register` adds. */
  public static final IDS:ReadonlyArray<String> = [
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
  ];
  /** Where a Klipper printer's Moonraker listens, `host` or `host:port`; empty until one is set. */
  public static inline final PRINTER_ENDPOINT:String = "machine/printer/moonraker_endpoint";
  /** The Klipper `printer.cfg` that Install Klipper config sends (the printer example exports one); empty until one is set. */
  public static inline final PRINTER_CONFIG:String = "machine/printer/klipper_config_file";

  public static function defineSettings(registry:SettingsRegistry):Void {
    final printer = SettingOptions {
      label = "Moonraker Address",
      tooltip =
        "The host (and port, 7125 unless given) of the Klipper printer that Upload G-code and Upload and print… talk to."
    };
    registry.define(PRINTER_ENDPOINT, Text, PropertyValue.Text(""), printer);
    final config = SettingOptions {
      label = "Klipper Config File",
      tooltip =
        "The printer.cfg that Install Klipper config uploads to the printer, restarts Klipper on, and reads back."
    };
    registry.define(PRINTER_CONFIG, Text, PropertyValue.Text(""), config);
  }

  /** Registers the commands, and the dialog that asks before what cannot be undone, for a host with printer services. */
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    registerConfirmation(host);
    final printer = PrinterHostState.of(host);
    if (printer != null) registerPrinterCommands(commands, host, printer);
  }

  static function registerConfirmation(host:WorkbenchHost):Void {
    final dialogs = host.extensions.get(HostServices.CONFIRMATION);
    if (dialogs == null) return;
    dialogs.registerProvider("cnc.printer", () -> {
      final printer = PrinterHostState.existing(host);
      if (printer == null) return null;
      final _ = printer.revision;
      final asked = printer.link.confirmation;
      if (asked == null) return null;
      return HostConfirmationRequest(asked.title, asked.detail, asked.confirmLabel, "Go back", () -> {
        printer.link.confirm();
        printer.reportedConfirmation = printer.link.confirmation;
        printer.revision++;
        host.invalidateView();
      }, () -> {
        printer.link.dismissConfirmation();
        printer.reportedConfirmation = null;
        printer.revision++;
        host.invalidateView();
      });
    });
  }
  static function registerPrinterCommands(commands:CommandRegistry, host:WorkbenchHost,
      printer:PrinterHostState):Void {
    final link = printer.link;
    function available():Bool return !host.isDocumentBlocked();
    function hasJob():Bool return PrintJobCapability.of(printer.document) != null;
    function setting(key:String):String return host.preferences.store.getString(key).trim();
    function guarded(action:() -> Void):() -> Void return () -> {
      try action() catch (error:Exception) host.reportFailure("Printer: " + error.message);
      host.invalidateView();
    };
    function configured():String {
      final endpoint = setting(PRINTER_ENDPOINT);
      if (endpoint == "") throw "Set the printer's address under Editor Settings > Machine > Printer first";
      return endpoint;
    }
    function address():String return link.active() ? link.endpoint : configured();
    function connect(endpoint:String):Void {
      if (printer.mirrorPrinter) host.log(printer.stopMirror("the printer is being connected again"));
      link.connect(endpoint);
      host.log(link.note);
    }
    /** Runs `action` once the user agrees. `detail` also goes to the Console, for whoever answers from the palette. */
    function ask(title:String, detail:String, label:String, action:() -> Void):Void {
      link.ask(title, detail, label, guarded(action));
      host.log('$title $detail Run "Printer: Confirm" to go on, or "Printer: Do not confirm".');
    }
    function send(print:Bool):Void {
      final job = PrintJobCapability.of(printer.document);
      if (job == null) throw "The project has no print job";
      final where = address();
      final name = (printer.document.projectAssemblyDefinition?.id ?? "materia") + ".gcode";
      final source = job.source;
      function go():Void {
        if (!link.active()) connect(where);
        link.send(name, source, print);
        host.log(link.note);
      }
      if (!print) {
        go();
        return;
      }
      if (link.printing()) throw "The printer is already printing";
      ask("Upload and print?",
        '$name goes to the printer at $where, replacing a file of that name, and the print starts: ${heating(source)}. '
        + "Check that the bed is clear.",
        "Upload and print", go);
    }
    commands.register(Command("printer.connect",
      "Printer: Connect",
      guarded(() -> connect(configured())),
      null,
      () -> available() && !link.connected() && !link.connecting()));
    commands.register(Command("printer.settings", "Printer: Open printer settings", () -> {
      host.openSettings();
      host.settingsPanel?.select("machine/printer");
    }, null, available));
    commands.register(Command("printer.reconnect",
      "Printer: Reconnect",
      guarded(() -> link.reconnect()),
      null,
      () -> link.endpoint != "" && !link.connected() && !link.connecting()));
    commands.register(Command("printer.disconnect", "Printer: Disconnect", guarded(() -> {
      link.disconnect();
      if (printer.mirrorPrinter) host.log(printer.stopMirror("the printer is disconnected"));
      host.log("Disconnected from the printer");
    }), null, () -> link.active()));
    commands.register(Command("printer.upload",
      "Printer: Upload G-code",
      guarded(() -> send(false)),
      null,
      () -> available() && hasJob() && link.sendProgress() == null));
    commands.register(Command("printer.send",
      "Printer: Upload and print…",
      guarded(() -> send(true)),
      null,
      () -> available() && hasJob() && !link.connecting() && !link.printing() && link.sendProgress() == null));
    commands.register(Command("printer.install-config", "Printer: Install Klipper config…", guarded(() -> {
      final path = setting(PRINTER_CONFIG);
      if (path == "") throw "Set the Klipper config file under Editor Settings > Machine > Printer first";
      final text = FileAccess.readText(path);
      final expected = KlipperConfig.parse(text);
      final where = address();
      ask("Install the Klipper config?",
        '$path replaces printer.cfg on the printer at $where, and the firmware restarts. The present file is kept as a backup.',
        "Install and restart", () -> {
          if (!link.active()) connect(where);
          link.installConfig("printer.cfg", text, expected);
          host.log(link.note);
        });
    }), null, () -> available() && !link.printing() && !link.installing()));
    commands.register(Command("printer.pause",
      "Printer: Pause print",
      guarded(() -> link.pause()),
      null,
      () -> link.pauseBlocked() == null));
    commands.register(Command("printer.resume",
      "Printer: Resume print",
      guarded(() -> link.resume()),
      null,
      () -> link.resumeBlocked() == null));
    commands.register(Command("printer.cancel", "Printer: Cancel print…", guarded(() -> {
      final seen = link.status;
      final file = seen == null || seen.filename == "" ? "The print" : seen.filename;
      ask("Cancel the print?", '$file on the printer at ${link.endpoint} ends, and cannot be resumed.', "Cancel print",
        () -> link.cancel());
    }), null, () -> link.cancelBlocked() == null));
    commands.register(Command("printer.confirm",
      "Printer: Confirm",
      guarded(() -> link.confirm()),
      null,
      () -> link.confirmation != null));
    commands.register(Command("printer.dismiss-confirmation",
      "Printer: Do not confirm",
      guarded(() -> link.dismissConfirmation()),
      null,
      () -> link.confirmation != null));
    commands.register(Command("printer.dismiss-error",
      "Printer: Dismiss printer error",
      guarded(() -> link.clearError()),
      null,
      () -> link.dismissable()));
    commands.register(Command("printer.mirror", "Printer: Mirror the machine in the model", guarded(() -> {
      if (printer.mirrorPrinter) {
        host.log(printer.stopMirror());
        return;
      }
      printer.startMirror();
      host.log("The printer model follows the machine");
    }), null, () -> printer.mirrorPrinter || (available() && hasJob() && link.connected()),
      () -> printer.mirrorPrinter));
  }

  /** The highest temperatures `program` sets, for the user to check before it runs. */
  public static function heating(program:String):String {
    final hotend = highest(program, ["M104", "M109"]);
    final bed = highest(program, ["M140", "M190"]);
    if (hotend <= 0.0 && bed <= 0.0) return "the program sets no temperatures";
    final parts:Array<String> = [];
    if (hotend > 0.0) parts.push('hotend up to $hotend C');
    if (bed > 0.0) parts.push('bed up to $bed C');
    return parts.join(", ");
  }

  static function highest(program:String, words:Array<String>):Float {
    var top = 0.0;
    for (rawLine in program.lines()) {
      final code = rawLine.split(";")[0];
      for (word in words) {
        final prefix = word + " ";
        if (!code.startsWith(prefix)) continue;
        for (part in code.removePrefix(prefix).trim().split(" ")) {
          if (part.startsWith("S")) {
            top = Math.max(top, Float.parse(part.removePrefix("S").trim()).unwrapOr(0.0));
          }
        }
      }
    }
    return top;
  }
}
