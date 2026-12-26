package app;

import materia.assembly.BeltCalibration.ResonanceMeasurement;
import processkit.moonraker.ConfigInstaller;
import processkit.moonraker.MoonrakerClient;
import processkit.moonraker.MoonrakerClient.MoonrakerRequest;
import processkit.moonraker.MoonrakerError;
import processkit.moonraker.MoonrakerError.MoonrakerErrors;
import processkit.moonraker.MoonrakerSocket;
import processkit.moonraker.MoonrakerStatus;

/** Something the printer is about to be told to do, waiting for the user to agree. */
class PrinterConfirmation {
  public final title:String;
  public final detail:String;
  /** The label of the button that agrees. */
  public final confirmLabel:String;
  final action:Void->Void;

  @:allow(app.PrinterLink)
  function new(title:String, detail:String, confirmLabel:String, action:Void->Void) {
    this.title = title;
    this.detail = detail;
    this.confirmLabel = confirmLabel;
    this.action = action;
  }
}

/** Where the link and the print stand, as far as the printer has told. */
enum PrinterPhase {
  Disconnected;
  /** Opening for the first time: the printer has not answered yet. */
  Connecting;
  /** A link that was up is down, and is being opened again. */
  Reconnecting;
  Ready;
  Printing;
  Paused;
  /** The link did not come up, Klipper stopped, or the print failed. */
  Failed;
}

private class Sending {
  public final name:String;
  public final print:Bool;
  public final request:MoonrakerRequest;
  public function new(name:String, print:Bool, request:MoonrakerRequest) {
    this.name = name;
    this.print = print;
    this.request = request;
  }
}

/**
 * The editor's link to a real printer running Klipper behind Moonraker. The machine's state arrives over Moonraker's
 * WebSocket subscription: each update is given to `onStatus`, which the editor uses to mirror the machine in the printer
 * assembly (the digital twin follows the nozzle) and to show its temperatures. HTTP requests send the print as a file,
 * relay pause, resume and cancel, and install a Klipper config. Everything is nonblocking and driven by `poll`.
 *
 * `summary` is the machine's state now. What came of an action is told once to `onEvent`, and kept for a while in
 * `actionNote`, or in `actionError` until it is dismissed or the next action begins.
 *
 * An action that fails does not end the link. A link that is lost after it was up is opened again until `disconnect`;
 * meanwhile it stays `active`, and pause and cancel are still sent. One that never came up ends with `error`.
 */
class PrinterLink {
  /** The port Moonraker listens on unless the endpoint names another. */
  public static inline var DEFAULT_PORT:Int = 7125;
  /** Seconds a question may take: a busy wireless link can need more than a moment. */
  public static inline var ANSWER_SECONDS:Float = 5.0;
  /** Seconds that `actionNote` is kept. */
  public static inline var NOTE_SECONDS:Float = 10.0;
  /** The longest wait between two attempts to reach a lost printer, seconds. */
  public static inline var RETRY_SECONDS:Float = 15.0;

  public var onStatus:Null<MoonrakerStatus->Void> = null;
  /** Told once what came of an action, or of the link itself: the text, and whether it is a failure. */
  public var onEvent:Null<(String, Bool) -> Void> = null;
  public private(set) var endpoint:String = "";
  /** The latest state the machine reported, and when (the clock `poll` is given). */
  public private(set) var status:Null<MoonrakerStatus> = null;
  public private(set) var statusAt:Float = Math.NEGATIVE_INFINITY;
  /** Why the link is down; null while it is up, and once dismissed. */
  public private(set) var error:Null<String> = null;
  /** What the link last did, for the log. */
  public private(set) var note:String = "";
  /** What the latest action achieved, for `NOTE_SECONDS`. */
  public private(set) var actionNote:Null<String> = null;
  /** Why the latest action failed. */
  public private(set) var actionError:Null<String> = null;
  /** What differed between the config last installed and the one Klipper runs; null until an install has finished on this link. */
  public private(set) var configMismatches:Null<Array<String>> = null;
  /** The action waiting for the user to agree; see `ask`. */
  public private(set) var confirmation:Null<PrinterConfirmation> = null;
  var target:Null<{host:String, port:Int}> = null;
  var client:Null<MoonrakerClient> = null;
  var socket:Null<MoonrakerSocket> = null;
  var installer:Null<ConfigInstaller> = null;
  var sending:Null<Sending> = null;
  /** The printer has answered since `connect`: a failure from now on is a lost link, not a wrong address. */
  var established = false;
  var lost = false;
  var attempts = 0;
  var retryAt = 0.0;
  /** An action went unanswered: ask whether the machine is still there. */
  var doubtful = false;
  var notedAt = 0.0;
  var clock = 0.0;

  final events:Null<haxeon.platform.event.EventPump>;

  public function new(?events:haxeon.platform.event.EventPump) {
    this.events = events;
  }

  /**
   * The host and port of an endpoint, `host` or `host:port`. An IPv6 literal is written in brackets with an optional port
   * (`[fe80::1]:7125`), or bare when it has no port (`::1`); the host comes back without its brackets.
   */
  public static function parse(endpoint:String):{host:String, port:Int} {
    var text = endpoint.trim();
    if (text == "") throw "The printer's address is empty";
    if (text.startsWith("[")) {
      var close = text.find("]");
      var rest = close == null ? "" : text.slice(text.indexAfter(close));
      final hostStart = text.indexAfter(text.startIndex());
      if (close == null || !hostStart.isBefore(close)
        || (rest != "" && !rest.startsWith(":"))) throw 'The printer address "$text" is not [ipv6] or [ipv6]:port';
      var number:Null<Int> = rest == "" ? DEFAULT_PORT : (switch Int.parse(rest.removePrefix(":").trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (number == null || number <= 0 || number > 65535) throw 'The printer address "$text" has no valid port';
      return {host: text.slice(hostStart, close), port: number};
    }
    final firstColon = text.find(":");
    final colon = text.findLast(":");
    if (firstColon == null || colon == null || !firstColon.equals(colon)) return {host: text, port: DEFAULT_PORT};
    var port = (switch Int.parse(text.slice(text.indexAfter(colon)).trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    if (colon.equals(text.startIndex())
      || port == null || port <= 0 || port > 65535) throw 'The printer address "$text" is not host or host:port';
    return {host: text.slice(text.startIndex(), colon), port: port};
  }

  /** The link is open and the printer has answered on it. */
  public function connected():Bool {
    var push = socket;
    return target != null && established && !lost && push != null && push.fault == null;
  }

  /** The link is opening for the first time, and the printer has not answered yet. */
  public function connecting():Bool return target != null && !established;

  /** The link was up, was lost, and is being opened again. */
  public function reconnecting():Bool return target != null && lost;

  public function phase():PrinterPhase {
    if (target == null) return error == null ? PrinterPhase.Disconnected : PrinterPhase.Failed;
    if (lost) return PrinterPhase.Reconnecting;
    if (!established) return PrinterPhase.Connecting;
    if (klipperProblem() != null) return PrinterPhase.Failed;
    var seen = status;
    return switch (seen == null ? "" : seen.state) {
      case "printing": PrinterPhase.Printing;
      case "paused": PrinterPhase.Paused;
      case "error": PrinterPhase.Failed;
      default: PrinterPhase.Ready;
    };
  }

  /** Why no order about a print can be given now, or null when the printer's state is known. */
  function orderBlocked():Null<String> {
    if (target == null) return "Not connected to a printer.";
    if (!established) return "The printer has not answered yet.";
    return klipperProblem();
  }

  /**
   * Why the print cannot be paused, or null when it can. While a lost link is opened again the printer's last known state
   * counts, since a pause is still sent then; so do `resumeBlocked` and `cancelBlocked`.
   */
  public function pauseBlocked():Null<String> {
    var blocked = orderBlocked(), state = status?.state;
    return blocked != null ? blocked : state == "printing" ? null : state == "paused" ? "The print is already paused."
      : "The printer is not printing.";
  }

  /** Why the print cannot be resumed, or null when it can. */
  public function resumeBlocked():Null<String> {
    var blocked = orderBlocked();
    return blocked != null ? blocked : status?.state == "paused" ? null : "No print is paused.";
  }

  /** Why there is nothing to cancel, or null when a print runs, is paused, or is being uploaded to start. */
  public function cancelBlocked():Null<String> {
    var current = sending;
    if (current != null && current.print) return null;
    var blocked = orderBlocked();
    return blocked != null ? blocked : printing() ? null : "The printer has no print to cancel.";
  }

  /** Between `connect` and `disconnect`, also while a lost link is being opened again. */
  public function active():Bool return target != null;

  /** Opens the connections to `endpoint` (closing any other) and subscribes to the machine's state. */
  public function connect(endpoint:String):Void {
    if (events == null) throw "Printer connection requires a NativeKit event pump";
    var where = parse(endpoint);
    disconnect();
    this.endpoint = endpoint;
    target = where;
    try {
      requests();
      openSocket();
    } catch (failure:Exception) {
      disconnect();
      error = failure.message;
      throw failure;
    }
    note = 'Connecting to $endpoint';
  }

  /** Tries a lost link again now, or connects again to the last printer. */
  public function reconnect():Void {
    if (target != null) {
      if (lost) retryAt = Math.NEGATIVE_INFINITY;
      return;
    }
    if (endpoint == "") throw "There is no printer to reconnect to";
    connect(endpoint);
  }

  public function disconnect():Void {
    end();
    error = null;
    actionNote = null;
    actionError = null;
    configMismatches = null;
    confirmation = null;
  }

  function end():Void {
    var web = client, push = socket;
    target = null;
    client = null;
    socket = null;
    if (web != null) web.close();
    if (push != null) push.close();
    installer = null;
    sending = null;
    status = null;
    statusAt = Math.NEGATIVE_INFINITY;
    established = false;
    lost = false;
    attempts = 0;
    doubtful = false;
  }

  /** The client that requests go through, also while the socket is down: each request makes its own connection. */
  @:borrowed function requests():MoonrakerClient {
    var where = target, pump = events;
    if (where == null || pump == null) throw "Not connected to a printer";
    var current = client;
    if (current != null && current.fault == null) return current;
    var made = new MoonrakerClient(where.host, where.port, pump, ANSWER_SECONDS);
    client = made;
    return made;
  }

  function openSocket():Void {
    var where = target, pump = events;
    if (where == null || pump == null) throw "Not connected to a printer";
    var opened = new MoonrakerSocket(where.host, where.port, pump, ANSWER_SECONDS);
    socket = opened;
    opened.onUpdate = reply -> {
      status = reply;
      statusAt = clock;
      var listener = onStatus;
      if (listener != null) listener(reply);
    };
    opened.subscribe();
  }

  /** Begins an action: what came of the one before is no longer shown. */
  function begin(text:String):Void {
    note = text;
    actionNote = null;
    actionError = null;
  }

  function report(text:String, failed:Bool = false):Void {
    note = text;
    if (failed) {
      actionError = text;
      actionNote = null;
    } else {
      actionNote = text;
      notedAt = clock;
    }
    var listener = onEvent;
    if (listener != null) listener(text, failed);
  }

  function refused(what:String):MoonrakerError->Void return error -> {
    switch error {
      case HttpError(_, _, _):
        report('$what was refused: ${MoonrakerErrors.format(error)}', true);
      case Timeout:
        doubtful = true;
        report('$what was not answered in time; the printer may still carry it out', true);
      case _:
        doubtful = true;
        report('$what failed: ${MoonrakerErrors.format(error)}', true);
    }
  }

  /** Whether the machine last reported a print under way. */
  public function printing():Bool {
    var seen = status;
    return seen != null && klipperProblem() == null && seen.busy();
  }

  /** The config is being installed. */
  public function installing():Bool return installer != null;

  /** The part of the program being sent that has gone out, 0 to 1; null when none is being sent. */
  public function sendProgress():Null<Float> {
    var current = sending;
    return current == null ? null : current.request.progress();
  }

  /** Uploads `program` as `name` and, with `print`, starts it. */
  public function send(name:String, program:String, print:Bool):Void {
    var current = sending;
    if (current != null) throw 'Still sending ${current.name}';
    if (installer != null) throw "Wait for the configuration install before sending a program";
    if (print && printing()) throw "The printer is already printing";
    var request = requests().upload(name, program, print, stored -> {
      sending = null;
      if (print && !stored.printStarted) report('Sent ${stored.path}, but the printer did not start it', true);
      else report(print ? 'Printing ${stored.path}' : 'Sent ${stored.path}');
    }, error -> {
      sending = null;
      refused('Sending $name')(error);
    });
    sending = new Sending(name, print, request);
    begin('Sending $name (${request.bodyBytes} bytes)');
  }

  /**
   * Installs a Klipper config: the file in place is kept under another name, `text` is uploaded as `name` to the config
   * root, the firmware restarts, and what Klipper runs is compared with `expected` (the same text as sections and keys).
   * Refused while the machine prints, which the installer asks the machine itself. `configMismatches` holds the
   * differences once the install is done (empty when Klipper runs what was sent).
   */
  public function installConfig(name:String, text:String, expected:Map<String, Map<String, String>>):Void {
    if (installer != null) throw "A config install is already running";
    if (sending != null) throw "Wait until the program has been sent";
    if (printing()) throw "The printer is printing; install the config when it has finished";
    var made = new ConfigInstaller(requests(), name, text, expected);
    made.start(clock);
    configMismatches = null;
    installer = made;
    begin('Installing $name (${text.byteLength()} bytes)');
  }

  function installed(made:ConfigInstaller):Void {
    installer = null;
    var mismatches = made.mismatches, failure = made.failure, backup = made.backup;
    configMismatches = mismatches;
    var kept = backup == null ? "" : '; the previous file is $backup';
    if (failure != null) report('Config install failed: $failure$kept', true);
    else if (mismatches.length == 0) report('Klipper runs the config that was sent$kept');
    else report('Klipper differs from the config that was sent in ${mismatches.length} places: ${mismatches[0]}$kept',
      true);
  }

  /** Import explicitly published measurement artifacts. The caller reviews and applies the returned model proposal. */
  public function readResonance(root:String,
      spectrum:String,
      decay:String,
      axis:String,
      start:Float,
      end:Float,
      complete:ResonanceMeasurement->Void):Void {
    if (installer != null) throw "Wait for the configuration install before importing resonance data";
    processkit.moonraker.ResonanceImport.read(requests(), root, spectrum, decay, axis, start, end, complete,
      refused("Reading the resonance measurement"));
    begin("Reading resonance measurement");
  }

  public function pause():Void {
    requests().pause(() -> report("Print paused"), refused("Pause"));
    begin("Pausing the print");
  }

  public function resume():Void {
    requests().resume(() -> report("Print resumed"), refused("Resume"));
    begin("Resuming the print");
  }

  /** Cancels the print, and drops a program still being sent that would start one. */
  public function cancel():Void {
    var web = requests(), current = sending;
    if (current != null && current.print) {
      web.abort(current.request);
      sending = null;
    }
    web.cancel(() -> report("Print cancelled"), refused("Cancel"));
    begin("Cancelling the print");
  }

  /** Holds `action` until the user agrees to it (`confirm`) or not (`dismissConfirmation`); it replaces one still waiting. */
  public function ask(title:String, detail:String, confirmLabel:String, action:Void->Void):Void {
    confirmation = new PrinterConfirmation(title, detail, confirmLabel, action);
  }

  /** Runs the action waiting for the user, once. */
  @:access(app.PrinterConfirmation)
  public function confirm():Void {
    var asked = confirmation;
    confirmation = null;
    if (asked != null) asked.action();
  }

  public function dismissConfirmation():Void {
    confirmation = null;
  }

  static function oneLine(text:String):String return [
    for (line in text.split("\n")) if (line.trim() != "") line.trim()
  ].join(" ");

  /** Why Klipper itself is not running, though the printer answers; null when it is. */
  function klipperProblem():Null<String> {
    var seen = status, push = socket;
    if (seen != null && seen.halted()) return 'Klipper stopped (${seen.klippyState})'
      + (seen.klippyMessage == "" ? "" : ": " + oneLine(seen.klippyMessage));
    return push == null ? null : push.klippyProblem;
  }

  /** The state in a line, for the log and the panel. */
  public function summary():String {
    var down = error;
    if (down != null) return lost ? 'Printer link lost: $down; reconnecting' : 'Printer link failed: $down';
    if (target == null) return "Not connected";
    if (lost) return 'Reconnecting to $endpoint';
    var problem = klipperProblem(), seen = status, current = sending;
    var parts:Array<String> = [];
    if (problem != null) parts.push(problem);
    if (seen != null) {
      // Once Klipper has stopped, the state of the print is only the last it had.
      if (problem == null)
        parts.push('${seen.state}${seen.filename == "" ? "" : " " + seen.filename} ${Math.round(seen.progress * 100)} %'
          + (seen.message == "" ? "" : ": " + oneLine(seen.message)));
      parts.push('hotend ${Math.round(seen.extruder.temperature)}/${Math.round(seen.extruder.target)} C');
      parts.push('bed ${Math.round(seen.bed.temperature)}/${Math.round(seen.bed.target)} C');
    } else if (problem == null) parts.push('Connecting to $endpoint');
    if (current != null) parts.push('sending ${current.name} ${Math.round(current.request.progress() * 100)} %');
    return parts.join(", ");
  }

  /** What is wrong, for the panel to show as an error: the link, Klipper, the print or the latest action. Null when nothing is. */
  public function errorMessage():Null<String> {
    if (error != null) return summary();
    var action = actionError;
    if (action != null) return action;
    var problem = klipperProblem(), seen = status;
    if (problem != null) return problem;
    if (seen == null || seen.state != "error") return null;
    return "The print failed" + (seen.message == "" ? "" : ": " + oneLine(seen.message));
  }

  public function isError():Bool return errorMessage() != null;

  /** Whether `clearError` has something to dismiss: the machine's own state is not dismissed. */
  public function dismissable():Bool return error != null || actionError != null;

  /** Dismisses the error of the link and of the latest action. A lost link is still opened again, without a word. */
  public function clearError():Void {
    error = null;
    actionError = null;
  }

  /** The link is down: ends it if it never came up, and otherwise sets when to try again. */
  function drop(why:String):Void {
    var push = socket;
    socket = null;
    if (push != null) push.close();
    if (!established) {
      end();
      error = why;
      return;
    }
    if (!lost) {
      lost = true;
      attempts = 0;
      error = why;
    } else if (error != null) error = why;
    retryAt = clock + Math.min(RETRY_SECONDS, Math.pow(2.0, attempts));
    attempts++;
  }

  /** Moves the conversations on, and opens a lost link again when it is time. */
  public function poll(now:Float):Void {
    clock = now;
    if (actionNote != null && now - notedAt >= NOTE_SECONDS) actionNote = null;
    var web = client;
    if (web != null) web.poll(now);
    var install = installer;
    if (install != null) {
      install.poll(now);
      if (install.done) installed(install);
    }
    // A callback may have ended the link.
    if (target == null) return;
    if (web != null && web.fault != null && client == web) {
      client = null;
      sending = null;
      if (!lost) {
        drop(web.fault);
        return;
      }
    }
    var push = socket;
    if (push == null) {
      if (now >= retryAt) try openSocket() catch (failure:Exception) drop(failure.message);
      return;
    }
    push.poll(now);
    if (socket != push) return;
    if (push.fault != null) {
      drop(push.fault);
      return;
    }
    if (push.answered()) {
      established = true;
      if (lost) {
        lost = false;
        error = null;
        report('Reconnected to $endpoint');
      }
    }
    if (doubtful && !lost && sending == null) {
      doubtful = false;
      requests().serverInfo(_ -> {});
    }
  }
}
