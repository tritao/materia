package app.editor;

import app.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import machinekit.printing.KlipperConfig;

/**
 * The CNC workbench's commands: stock to cut, and a printer running Klipper behind Moonraker, to connect to, send the
 * project's print or a Klipper config, and steer.
 */
class MachiningCommands {
  /** The name a print goes to the printer under: the printer assembly's own. */
  static function printFileName(host:WorkbenchHost):String
    return (host.session.projectAssemblyDefinition?.id ?? "materia") + ".gcode";

  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    commands.register(new Command("scene.create-stock-simulation", "Add stock simulation", () -> {
      host.runSceneEdit("Could not add stock simulation", () -> host.scene.createStockSimulation());
    }, null, () -> host.canEditObjects() && host.scene.canCreate()));
    var link = host.printerLink;
    function available():Bool return !host.documents.blocked();
    function hasJob():Bool return host.session.printJob != null;
    function connect():Bool {
      var endpoint = host.preferences.store.getString(AppSettings.PRINTER_ENDPOINT);
      if (endpoint.trim().length == 0) {
        host.log("Set the printer's address under Editor Settings > Machine > Printer first");
        return false;
      }
      try link.connect(endpoint) catch (error:Exception) {
        host.log("Printer connection rejected: " + '$error');
        return false;
      }
      host.log(link.note);
      return true;
    }
    function guarded(action:Void->Void):Void->Void return () -> {
      try action() catch (error:Exception) host.log("Printer command rejected: " + '$error');

      host.invalidateView();
    };
    commands.register(new Command("printer.connect",
      "Printer: Connect",
      guarded(() -> connect()),
      null,
      () -> available() && !link.connected()));
    commands.register(new Command("printer.disconnect", "Printer: Disconnect", guarded(() -> {
      link.disconnect();
      host.log("Disconnected from the printer");
    }), null, () -> link.connected()));
    commands.register(new Command("printer.send", "Printer: Send to printer", guarded(() -> {
      var job = host.session.printJob;
      if (job == null) throw "The project has no print job";
      if (!link.connected() && !connect()) return;
      link.send(printFileName(host), job.source, true);
      host.log(link.note);
    }), null, () -> available() && hasJob()));
    commands.register(new Command("printer.install-config", "Printer: Install Klipper config", guarded(() -> {
      var path = host.preferences.store.getString(AppSettings.PRINTER_CONFIG).trim();
      if (path.length == 0) throw "Set the Klipper config file under Editor Settings > Machine > Printer first";
      var text = std.fs.Files.readText(path).unwrap();
      var expected = KlipperConfig.parse(text);
      if (!link.connected() && !connect()) return;
      link.installConfig("printer.cfg", text, expected);
      host.log(link.note);
    }), null, () -> available()));
    commands.register(new Command("printer.pause",
      "Printer: Pause print",
      guarded(() -> link.pause()),
      null,
      () -> link.connected()));
    commands.register(new Command("printer.resume",
      "Printer: Resume print",
      guarded(() -> link.resume()),
      null,
      () -> link.connected()));
    commands.register(new Command("printer.cancel",
      "Printer: Cancel print",
      guarded(() -> link.cancel()),
      null,
      () -> link.connected()));
    commands.register(new Command("printer.mirror", "Printer: Mirror the machine in the model", guarded(() -> {
      host.mirrorPrinter = !host.mirrorPrinter;
      host.log(host.mirrorPrinter
        ? "The printer model follows the machine" : "The printer model no longer follows the machine");
    }), null, () -> available() && hasJob(), () -> host.mirrorPrinter));
  }
}
