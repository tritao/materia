package processkit.moonraker;

import processkit.moonraker.MoonrakerError;
import processkit.moonraker.MoonrakerError.MoonrakerErrors;
import std.bytes.Bytes;
import std.time.DateTime;

/**
 * Puts a `printer.cfg` on a machine and finds out what Klipper made of it. It asks the machine whether it is printing, and
 * refuses if it is; keeps the file that is there under another name (`backup`); uploads the new one to Moonraker's config
 * root; restarts the firmware (`printer/firmware_restart`); waits for Klippy to come back; reads the configuration it is
 * running and compares that with the file (see `ConfigReadback`). Polled with the client by whoever owns the clock;
 * `mismatches` is set when `done`.
 */
class ConfigInstaller {
  public var done(default, null) = false;
  /** What differs between the file and the running configuration, or `failure`; empty when they agree. */
  public var mismatches(default, null):Array<String> = [];
  /** Why the install did not get as far as comparing; null when it did. */
  public var failure(default, null):Null<String> = null;
  /** The name in the config root that the replaced file was kept under; null when there was none or it was the same. */
  public var backup(default, null):Null<String> = null;
  /** Whether the file on the machine is now the one that was sent. */
  public var written(default, null) = false;
  /** Seconds between asks after the restart, and how long Klippy has to be ready again. */
  public final interval:Float;
  public final readyTimeout:Float;
  final client:MoonrakerClient;
  final filename:String;
  final content:Bytes;
  final expected:Map<String, Map<String, String>>;
  var started = false;
  var restarted = false;
  var ready = false;
  var asked = Math.NEGATIVE_INFINITY;
  var restartedAt = Math.NEGATIVE_INFINITY;
  var inFlight = false;
  var lastRefusal:Null<String> = null;

  /** `expected` is the file as sections and keys (the caller's own parser reads it). */
  public function new(client:MoonrakerClient,
      filename:String,
      text:String,
      expected:Map<String, Map<String, String>>,
      interval:Float = 0.25,
      readyTimeout:Float = 30.0) {
    this.client = client;
    this.filename = filename;
    this.content = Bytes.ofString(text);
    this.expected = expected;
    this.interval = interval;
    this.readyTimeout = readyTimeout;
  }

  function finish(problems:Array<String>):Void {
    mismatches = problems;
    done = true;
  }

  function stop(why:String):Void {
    if (done) return;
    failure = why;
    finish([why]);
  }

  /** The handler of a request the install cannot go on without. */
  function needs(what:String):MoonrakerError->Void return error -> {
    if (client.fault != null) stop('Moonraker connection failed: ${client.fault}');
    else stop('$what: ${MoonrakerErrors.format(error)}');
  }

  /** Begins: the first question goes out with the client's next turn. */
  public function start(now:Float):Void {
    if (started) throw "The config install has started";
    started = true;
    var unknown = needs("Could not check whether the printer is printing");
    client.serverInfo(info -> {
      var state = info == null ? null : info.string("klippy_state");
      // Klippy that is not running prints nothing, and often is what the new file is to repair.
      if (state == "error" || state == "shutdown" || state == "disconnected") keepPrevious();
      else client.status(status -> {
        if (status.busy()) stop('The printer is ${status.state}; $filename was not changed');
        else keepPrevious();
      }, unknown);
    }, unknown);
  }

  function keepPrevious():Void {
    var unread = needs('Could not read the present $filename, so it was not replaced');
    client.downloadBytes("config", filename, previous -> {
      if (same(previous, content)) {
        write();
        return;
      }
      // Not named *.cfg, which a configuration that includes a pattern would read.
      var name = filename + "." + stamp() + ".bak";
      client.uploadTo("config", name, previous, false, stored -> {
        backup = stored.path;
        write();
      }, needs('Could not back up the present $filename, so it was not replaced'));
    }, error -> switch error {
      case HttpError(404, _, _): write();
      case _: unread(error);
    });
  }

  static function same(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (index in 0...a.length) if (a.get(index) != b.get(index)) return false;
    return true;
  }

  static function stamp():String {
    var at = DateTime.now();
    function two(value:Int):String return value < 10 ? '0$value' : '$value';
    return '${at.year()}${two(at.month())}${two(at.day())}_${two(at.hour())}${two(at.minute())}${two(at.second())}';
  }

  function write():Void {
    client.uploadTo("config", filename, content, false, _ -> {
      written = true;
      client.firmwareRestart(() -> restarted = true,
        needs('$filename was replaced, but the firmware did not restart'));
    }, needs('Could not send $filename'));
  }

  public function poll(now:Float):Void {
    if (done || !started) return;
    // A lost connection ends the install at any step.
    if (client.fault != null) {
      stop('Moonraker connection failed: ${client.fault}');
      return;
    }
    if (!restarted) return;
    if (restartedAt == Math.NEGATIVE_INFINITY) restartedAt = now;
    if (inFlight || now - asked < interval) return;
    if (now - restartedAt > readyTimeout) {
      stop("Klippy did not come back after the restart" + (lastRefusal == null ? "" : ': $lastRefusal'));
      return;
    }
    asked = now;
    inFlight = true;
    // While Klippy starts, Moonraker may refuse to ask it anything: ask again until the time is up.
    function refused(error:MoonrakerError):Void {
      inFlight = false;
      ready = false;
      lastRefusal = MoonrakerErrors.format(error);
    }
    if (!ready) client.serverInfo(info -> {
      inFlight = false;
      var state = info == null ? null : info.string("klippy_state");
      if (state == "ready") ready = true;
      else if (state == "error" || state == "shutdown") {
        var why = info == null ? null : info.string("state_message");
        stop('Klippy did not start ($state): ${why == null ? "no message" : why}');
      }
    }, refused);
    else client.runningConfig(running -> {
      inFlight = false;
      finish(ConfigReadback.compare(expected, running.settings, running.warnings));
    }, refused);
  }
}
