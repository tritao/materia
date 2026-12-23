package app.editor;

import app.Main.ReferenceEditorApp;
import app.PrinterMirror;
import app.editor.CncPanel.PrinterControls;
import haxeon.ui.core.Command;
import machinekit.printing.KlipperConfig;

/**
 * Commands for a printer running Klipper behind Moonraker: connect to it, send it the project's print or a Klipper config,
 * steer the print. What starts heaters, restarts the firmware or ends a print is only asked for by its command
 * (`PrinterLink.confirmation`), and done when the user agrees.
 */
@:access(app.Main.ReferenceEditorApp) class PrinterCommands {
  static inline final MIRRORING = "Mirror is on: the model follows the real printer.";

  public static function install(app:ReferenceEditorApp):Void {
    var link = app.printerLink;
    app.cncPanel.printerControls = new PrinterControls(link, app.commands);
    /** The document that follows the machine while `app.mirrorPrinter` is on, and its design pose. */
    var mirrored:Null<PrinterMirror> = null;
    function mirrorBlocked():Null<String> return PrinterMirror.blocked(app.session, app.simulation.isActive(),
      app.kinematicPreview != null);
    /** Ends the mirror and puts the model back in its design pose; `why` is null when the user turned it off. */
    function stopMirror(why:Null<String>):String {
      var mirror = mirrored;
      app.mirrorPrinter = false;
      mirrored = null;
      var note = why == null ? "Mirror is off." : 'Mirror stopped: $why.';
      // A closed tab has no model left to put back.
      if (mirror != null) for (tab in app.openTabs) if (tab.session == mirror.project) {
        try {
          mirror.restore();
          note += " The model is back in its design pose.";
        } catch (error:Exception) note += ' The design pose could not be restored: ${error.message}';
      }
      app.cncPanel.mirrorNote = why == null ? null : note;
      return note;
    }
    // The twin follows the machine: each state the machine reports moves the printer in the model there.
    link.onStatus = status -> {
      var mirror = mirrored;
      if (!app.mirrorPrinter || mirror == null) return;
      var why = app.session != mirror.project ? "another document is in front" : mirrorBlocked();
      if (why == null) try {
        var limit = mirror.follow(status);
        if (limit != null) {
          app.cncPanel.mirrorNote = '$MIRRORING $limit';
          app.log(limit);
        }
      } catch (error:Exception) why = error.message;
      if (why != null) app.reportFailure(stopMirror(why));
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
      try action() catch (error:Exception) app.reportFailure("Printer: " + error.message);
      app.invalidateView();
    };
    function configured():String {
      var endpoint = app.preferences.store.getString(AppSettings.PRINTER_ENDPOINT).trim();
      if (endpoint.length == 0) throw "Set the printer's address under Editor Settings > Machine > Printer first";
      return endpoint;
    }
    function address():String return link.active() ? link.endpoint : configured();
    function connect(endpoint:String):Void {
      if (app.mirrorPrinter) app.log(stopMirror("the printer is being connected again"));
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
      () -> available() && !link.connected() && !link.connecting()));
    app.commands.register(new Command("printer.settings", "Printer: Open printer settings", () -> {
      app.openSettings();
      app.settingsPanel?.select("machine/printer");
    }, null, available));
    app.commands.register(new Command("printer.reconnect",
      "Printer: Reconnect",
      guarded(() -> link.reconnect()),
      null,
      () -> link.endpoint.length > 0 && !link.connected() && !link.connecting()));
    app.commands.register(new Command("printer.disconnect", "Printer: Disconnect", guarded(() -> {
      link.disconnect();
      if (app.mirrorPrinter) app.log(stopMirror("the printer is disconnected"));
      app.log("Disconnected from the printer");
    }), null, () -> link.active()));
    app.commands.register(new Command("printer.upload",
      "Printer: Upload G-code",
      guarded(() -> send(false)),
      null,
      () -> available() && hasJob() && link.sendProgress() == null));
    app.commands.register(new Command("printer.send",
      "Printer: Upload and print…",
      guarded(() -> send(true)),
      null,
      () -> available() && hasJob() && !link.connecting() && !link.printing() && link.sendProgress() == null));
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
      () -> link.pauseBlocked() == null));
    app.commands.register(new Command("printer.resume",
      "Printer: Resume print",
      guarded(() -> link.resume()),
      null,
      () -> link.resumeBlocked() == null));
    app.commands.register(new Command("printer.cancel", "Printer: Cancel print…", guarded(() -> {
      var seen = link.status;
      var file = seen == null || seen.filename.length == 0 ? "The print" : seen.filename;
      ask("Cancel the print?", '$file on the printer at ${link.endpoint} ends, and cannot be resumed.', "Cancel print",
        () -> link.cancel());
    }), null, () -> link.cancelBlocked() == null));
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
      if (app.mirrorPrinter) {
        app.log(stopMirror(null));
        return;
      }
      var why = mirrorBlocked();
      if (why != null) throw 'Cannot mirror the machine: $why';
      mirrored = new PrinterMirror(app.session);
      app.mirrorPrinter = true;
      app.cncPanel.mirrorNote = MIRRORING;
      app.log("The printer model follows the machine");
    }), null, () -> app.mirrorPrinter || available() && hasJob() && link.connected(), () -> app.mirrorPrinter));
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
