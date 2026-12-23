package app.editor;

import app.Main.ReferenceEditorApp;
import app.PrinterMirror;
import haxeon.ui.core.Command;
import machinekit.printing.KlipperConfig;

/**
 * Commands for a printer running Klipper behind Moonraker: connect to it, send it the project's print or a Klipper config,
 * steer the print. What starts heaters, restarts the firmware or ends a print is only asked for by its command
 * (`PrinterLink.confirmation`), and done when the user agrees.
 */
@:access(app.Main.ReferenceEditorApp) class PrinterCommands {
  public static function install(app:ReferenceEditorApp):Void {
    var link = app.printerLink;
    // The twin follows the machine: each state the machine reports moves the printer in the model there.
    link.onStatus = status -> {
      if (!app.mirrorPrinter || app.session.printJob == null) return;
      try PrinterMirror.follow(app.session, status) catch (error:Exception) {
        app.mirrorPrinter = false;
        app.log("Printer mirror stopped: " + '$error');
      }
      app.invalidateView();
    };
    link.onEvent = (text, failed) -> {
      if (failed) app.reportFailure("Printer: " + text);
      else app.log("Printer: " + text);
      app.invalidateView();
    };
    function available():Bool return !app.documents.blocked();
    function hasJob():Bool return app.session.printJob != null;
    function guarded(action:Void->Void):Void->Void return () -> {
      try action() catch (error:Exception) app.log("Printer command rejected: " + '$error');

      app.invalidateView();
    };
    function configured():String {
      var endpoint = app.preferences.store.getString(AppSettings.PRINTER_ENDPOINT).trim();
      if (endpoint.length == 0) throw "Set the printer's address under Editor Settings > Machine > Printer first";
      return endpoint;
    }
    function address():String return link.active() ? link.endpoint : configured();
    function connect(endpoint:String):Void {
      link.connect(endpoint);
      app.log(link.note);
    }
    /** Runs `action` once the user agrees. `detail` also goes to the Console, for whoever answers from the palette. */
    function ask(title:String, detail:String, label:String, action:Void->Void):Void {
      link.ask(title, detail, label, guarded(action));
      app.log('$title $detail Run "Printer: Confirm" to go on, or "Printer: Do not confirm".');
    }
    function send(print:Bool):Void {
      var job = app.session.printJob;
      if (job == null) throw "The project has no print job";
      var where = address(), name = app.printFileName(), source = job.source;
      function go():Void {
        if (!link.active()) connect(where);
        link.send(name, source, print);
        app.log(link.note);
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
    app.commands.register(new Command("printer.connect",
      "Printer: Connect",
      guarded(() -> connect(configured())),
      null,
      () -> available() && !link.connected()));
    app.commands.register(new Command("printer.reconnect",
      "Printer: Reconnect",
      guarded(() -> link.reconnect()),
      null,
      () -> link.endpoint.length > 0 && !link.connected()));
    app.commands.register(new Command("printer.disconnect", "Printer: Disconnect", guarded(() -> {
      link.disconnect();
      app.log("Disconnected from the printer");
    }), null, () -> link.active()));
    app.commands.register(new Command("printer.upload",
      "Printer: Upload G-code",
      guarded(() -> send(false)),
      null,
      () -> available() && hasJob()));
    app.commands.register(new Command("printer.send",
      "Printer: Upload and print…",
      guarded(() -> send(true)),
      null,
      () -> available() && hasJob() && !link.printing()));
    app.commands.register(new Command("printer.install-config", "Printer: Install Klipper config…", guarded(() -> {
      var path = app.preferences.store.getString(AppSettings.PRINTER_CONFIG).trim();
      if (path.length == 0) throw "Set the Klipper config file under Editor Settings > Machine > Printer first";
      var text = std.fs.Files.readText(path).unwrap();
      var expected = KlipperConfig.parse(text);
      var where = address();
      ask("Install the Klipper config?",
        '$path replaces printer.cfg on the printer at $where, and the firmware restarts. The present file is kept as a backup.',
        "Install and restart", () -> {
          if (!link.active()) connect(where);
          link.installConfig("printer.cfg", text, expected);
          app.log(link.note);
        });
    }), null, () -> available() && !link.printing() && !link.installing()));
    app.commands.register(new Command("printer.pause",
      "Printer: Pause print",
      guarded(() -> link.pause()),
      null,
      () -> link.active()));
    app.commands.register(new Command("printer.resume",
      "Printer: Resume print",
      guarded(() -> link.resume()),
      null,
      () -> link.active()));
    app.commands.register(new Command("printer.cancel", "Printer: Cancel print…", guarded(() -> {
      var seen = link.status;
      var file = seen == null || seen.filename.length == 0 ? "The print" : seen.filename;
      ask("Cancel the print?", '$file on the printer at ${link.endpoint} ends, and cannot be resumed.', "Cancel print",
        () -> link.cancel());
    }), null, () -> link.active()));
    app.commands.register(new Command("printer.confirm",
      "Printer: Confirm",
      guarded(() -> link.confirm()),
      null,
      () -> link.confirmation != null));
    app.commands.register(new Command("printer.dismiss-confirmation",
      "Printer: Do not confirm",
      guarded(() -> link.dismissConfirmation()),
      null,
      () -> link.confirmation != null));
    app.commands.register(new Command("printer.dismiss-error",
      "Printer: Dismiss printer error",
      guarded(() -> link.clearError()),
      null,
      () -> link.dismissable()));
    app.commands.register(new Command("printer.mirror", "Printer: Mirror the machine in the model", guarded(() -> {
      app.mirrorPrinter = !app.mirrorPrinter;
      app.log(app.mirrorPrinter
        ? "The printer model follows the machine" : "The printer model no longer follows the machine");
    }), null, () -> available() && hasJob(), () -> app.mirrorPrinter));
  }

  /** The highest temperatures `program` sets, for the user to check before it runs. */
  public static function heating(program:String):String {
    var hotend = highest(program, ["M104", "M109"]), bed = highest(program, ["M140", "M190"]);
    if (hotend <= 0.0 && bed <= 0.0) return "the program sets no temperatures";
    var parts:Array<String> = [];
    if (hotend > 0.0) parts.push('hotend up to $hotend C');
    if (bed > 0.0) parts.push('bed up to $bed C');
    return parts.join(", ");
  }

  static function highest(program:String, words:Array<String>):Float {
    var top = 0.0;
    for (word in words) {
      var at = program.indexOf(word);
      while (at >= 0) {
        var end = program.indexOf("\n", at);
        var next = at + word.length;
        if ((at == 0 || program.charAt(at - 1) == "\n") && program.charAt(next) == " ") {
          var line = program.substring(next, end < 0 ? program.length : end).split(";")[0];
          for (part in line.trim().split(" ")) if (part.charAt(0) == "S")
            top = Math.max(top, Float.parse(part.substr(1).trim()).unwrapOr(0.0));
        }
        at = program.indexOf(word, next);
      }
    }
    return top;
  }
}
