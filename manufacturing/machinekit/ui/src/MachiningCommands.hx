package machinekit.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import machinekit.printing.KlipperConfig;
import machinekit.ui.CncWorkbench.PrinterHostState;
import machinekit.ui.ProcessJobCapabilities.PrintJobCapability;
import machinekit.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.project.FileAccess;

/** Host callbacks decoupling `MachiningCommands` from concrete editor application types. */
typedef MachiningCommandOptions = {
  ?canEditObjects:() -> Bool,
  ?canCreateStock:() -> Bool,
  ?createStockSimulation:() -> Bool,
  ?isBlocked:() -> Bool,
  ?session:() -> Null<MachineDocumentSurface>,
  ?printer:() -> Null<PrinterHostState>,
  ?printFileName:() -> String,
  ?printerEndpoint:() -> String,
  ?printerConfigPath:() -> String,
  ?openPrinterSettings:() -> Void,
  ?runSceneEdit:(String, () -> Bool) -> Void
}

/**
 * The CNC workbench's commands: stock to cut, and a printer running Klipper behind Moonraker, to connect to, send the
 * project's print or a Klipper config, and steer. What starts heaters, restarts the firmware or ends a print is only asked
 * for by its command (`PrinterLink.confirmation`), and done when the user agrees.
 */
class MachiningCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost,
      options:MachiningCommandOptions):Void {
    final createStock = options.createStockSimulation;
    if (createStock != null) {
      final canEditObjects = options.canEditObjects ?? host.canEditObjects;
      final canCreateStock = options.canCreateStock ?? (() -> true);
      final runSceneEdit = options.runSceneEdit ?? host.runSceneEdit;
      commands.register(Command("scene.create-stock-simulation", "Add stock simulation", () -> {
        runSceneEdit("Could not add stock simulation", createStock);
      }, null, () -> canEditObjects() && canCreateStock()));
    }
    final printerFn = options.printer;
    if (printerFn == null) return;
    final printer = printerFn();
    if (printer == null) return;
    registerPrinterCommands(commands, host, printer, options);
  }

  static function registerPrinterCommands(commands:CommandRegistry, host:WorkbenchHost, printer:PrinterHostState,
      options:MachiningCommandOptions):Void {
    final link = printer.link;
    final isBlocked = options.isBlocked ?? host.isDocumentBlocked;
    final sessionFn = options.session;
    final printFileNameFn = options.printFileName;
    final endpointFn = options.printerEndpoint;
    final configPathFn = options.printerConfigPath;
    final openSettingsFn = options.openPrinterSettings;
    function available():Bool return !isBlocked();
    function hasJob():Bool return sessionFn != null && PrintJobCapability.of(sessionFn()) != null;
    function guarded(action:() -> Void):() -> Void return () -> {
      try action() catch (error:Exception) host.reportFailure("Printer: " + error.message);
      host.invalidateView();
    };
    function configured():String {
      final endpoint = endpointFn == null ? "" : endpointFn().trim();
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
      final job = sessionFn == null ? null : PrintJobCapability.of(sessionFn());
      if (job == null) throw "The project has no print job";
      final where = address();
      final name = printFileNameFn == null ? "materia.gcode" : printFileNameFn();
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
      if (openSettingsFn != null) openSettingsFn();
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
      final path = configPathFn == null ? "" : configPathFn().trim();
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
