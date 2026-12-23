package processkit.screwdriving.openprotocol;

import processkit.screwdriving.openprotocol.OpenProtocolError;
import processkit.screwdriving.openprotocol.OpenProtocolError.OpenProtocolErrors;

private class Command {
  public final frame:OpenProtocolFrame;
  public final complete:Void->Void;
  public function new(frame:OpenProtocolFrame, complete:Void->Void) {
    this.frame = frame;
    this.complete = complete;
  }
}

/** Polled revision-1 client with one acknowledged command in flight.
    Specification 2.16.0: 5.2 (0001/0002, 0004/0005), 5.3.9 (0018),
    5.6 (0042/0043), 5.8 (0060/0061/0062), 5.28.1 (9999).
    https://asutp.org/Atlas_Copco/OpenProtocol_Specification_R_2.16.0.pdf
    This is a commissioned single-station profile, not automatic revision negotiation.
    For example MTFocus6000 requires communication-start revision 6, outside this profile.
    Enable only unlocks the tool; start/reverse belong to commissioned machine I/O. */
class OpenProtocolClient implements std.Disposable {
  final transport:OpenProtocolTransport;
  final timeout:Float;
  final stream = new OpenProtocolStream();
  final queue:Array<Command> = [];
  final results:Array<OpenProtocolResult> = [];
  public var initialized(default, null) = false;
  public var selectedProgram(default, null) = 0;
  public var enabled(default, null) = false;
  public var fault(default, null):Null<String> = null;
  public var faultError(default, null):Null<OpenProtocolError> = null;
  var pending:Null<Command> = null;
  var lastResult:Null<OpenProtocolResult> = null;
  var deadline = 0.0;
  var lastNow = -1.0;
  var lastTraffic = 0.0;
  var heartbeatDeadline = 0.0;
  var heartbeatPending = false;
  var disabledAcknowledged = false;
  var closed = false;

  public function new(transport:OpenProtocolTransport, timeout:Float = 0.5) {
    if (transport == null) throw "Open Protocol needs a transport";
    this.transport = transport;
    this.timeout = checkedTimeout(timeout);
    enqueue(1, "", () -> {
      enqueue(42, "", () -> {
        disabledAcknowledged = true;
        enqueue(60, "", () -> initialized = true);
      });
    });
  }
  static function checkedTimeout(value:Float):Float {
    if (!Math.isFinite(value)
      || value <= 0 || value >= 10) throw "Open Protocol needs a positive response timeout below ten seconds";
    return value;
  }
  public static function tryConnect(host:String, port:Int,
      timeout:Float = 0.5):Result<OpenProtocolClient, OpenProtocolError> {
    if (!Math.isFinite(timeout) || timeout <= 0 || valueTooLarge(timeout))
      return Err(InvalidConfig("Open Protocol needs a positive response timeout below ten seconds"));
    try {
      return Ok(new OpenProtocolClient(new OpenProtocolTcp(host, port), timeout));
    } catch (error:Exception) {
      return Err(Transport(error.message));
    }
  }
  static function valueTooLarge(value:Float):Bool return value >= 10;
  public static function connect(host:String, port:Int, timeout:Float = 0.5):OpenProtocolClient {
    // Reject invalid configuration before constructing an owned socket.
    var responseTimeout = checkedTimeout(timeout);
    return new OpenProtocolClient(new OpenProtocolTcp(host, port), responseTimeout);
  }
  function tryEnqueue(mid:Int, data:String, complete:Void->Void):Result<Bool, OpenProtocolError> {
    if (closed || fault != null) return Err(Disconnected);
    if (queue.length >= 64) return Err(BacklogFull);
    queue.push(new Command(new OpenProtocolFrame(mid, data), complete));
    return Ok(true);
  }
  function enqueue(mid:Int, data:String, complete:Void->Void):Void {
    switch tryEnqueue(mid, data, complete) {
      case Ok(_):
      case Err(error): throw OpenProtocolErrors.format(error);
    }
  }
  public function idle():Bool return pending == null && queue.length == 0;
  public function ready():Bool return initialized
    && enabled && selectedProgram > 0 && idle() && fault == null && !closed;
  public function trySelectProgram(slot:Int):Result<Bool, OpenProtocolError> {
    if (!initialized || !idle() || enabled)
      return Err(InvalidState("Open Protocol selection requires an initialized, idle, disabled tool"));
    if (slot < 1 || slot > 999) return Err(InvalidConfig("Open Protocol parameter set must be in 1..999"));
    selectedProgram = 0;
    return tryEnqueue(18, OpenProtocolFrame.digits(slot, 3), () -> selectedProgram = slot);
  }
  public function selectProgram(slot:Int):Void {
    switch trySelectProgram(slot) {
      case Ok(_):
      case Err(error): throw OpenProtocolErrors.format(error);
    }
  }
  public function tryEnable():Result<Bool, OpenProtocolError> {
    if (!initialized || !idle() || selectedProgram == 0)
      return Err(InvalidState("Open Protocol enable requires an acknowledged parameter set"));
    disabledAcknowledged = false;
    return tryEnqueue(43, "", () -> enabled = true);
  }
  public function enable():Void {
    switch tryEnable() {
      case Ok(_):
      case Err(error): throw OpenProtocolErrors.format(error);
    }
  }
  /** Discard unsent work; acknowledge any in-flight command before disabling. */
  public function safe():Void {
    if (closed || fault != null) return;
    if (!initialized) return;
    queue.splice(0, queue.length);
    disabledAcknowledged = false;
    enqueue(42, "", () -> {
      enabled = false;
      disabledAcknowledged = true;
    });
    // During initialization the communication-start callback always disables first.
  }
  public function safeAcknowledged():Bool return initialized
    && disabledAcknowledged && !enabled && idle() && fault == null && !closed;
  public function nextResult():Null<OpenProtocolResult> return results.length == 0 ? null : results.shift();
  public function close():Void {
    if (closed) return;
    closed = true;
    initialized = false;
    enabled = false;
    pending = null;
    queue.splice(0, queue.length);
    transport.close();
  }

  public function dispose():Void {
    close();
  }
  function send(frame:OpenProtocolFrame, now:Float):Void {
    transport.send(frame.bytes);
    lastTraffic = now;
  }
  function accept(frame:OpenProtocolFrame, now:Float):Result<Bool, OpenProtocolError> {
    var bytes = frame.bytes;
    if (frame.mid == 61) {
      if (!initialized) return Err(Protocol("Open Protocol result arrived before subscription acknowledgement"));
      var result = new OpenProtocolResult(frame);
      var previous = lastResult;
      if (previous != null && result.id < previous.id)
        return Err(Protocol("Open Protocol tightening ID moved backwards"));
      if (previous != null && result.id == previous.id) {
        if (result.fingerprint != previous.fingerprint)
          return Err(Protocol("Open Protocol repeated tightening ID changed its result"));
      } else {
        if (results.length >= 64) return Err(BacklogFull);
        results.push(result);
        lastResult = result;
      }
      send(new OpenProtocolFrame(62), now);
      return Ok(true);
    }
    if (frame.mid == 9999) {
      if (!heartbeatPending || bytes.length != 21) return Err(Protocol("Unexpected Open Protocol keep-alive"));
      heartbeatPending = false;
      return Ok(true);
    }
    var command = pending;
    if (command == null) return Err(Protocol('Unexpected Open Protocol MID ${frame.mid}'));
    if (frame.mid == 4) {
      if (bytes.length != 27 || OpenProtocolFrame.number(bytes, 20, 4) != command.frame.mid)
        return Err(Protocol("Open Protocol command error does not match its request"));
      var code = OpenProtocolFrame.number(bytes, 24, 2);
      return Err(Rejected(command.frame.mid, code.toInt()));
    }
    if (command.frame.mid == 1) {
      if (frame.mid != 2 || bytes.length != 58 || OpenProtocolFrame.number(bytes,
        20, 2) != 1 || OpenProtocolFrame.number(bytes,
        26,
        2) != 2 || OpenProtocolFrame.number(bytes,
        30,
        2) != 3) return Err(Protocol("Open Protocol communication acknowledgement differs from revision 1"));
      var channel = OpenProtocolFrame.number(bytes, 28, 2);
      if (channel > 20) return Err(Protocol("Open Protocol acknowledgement has invalid channel"));
    } else if (frame.mid != 5 || bytes.length != 25 || OpenProtocolFrame.number(bytes,
      20, 4) != command.frame.mid)
      return Err(Protocol("Open Protocol command acknowledgement does not match its request"));
    pending = null;
    command.complete();
    return Ok(true);
  }
  function fail(error:OpenProtocolError):Result<Bool, OpenProtocolError> {
    faultError = error;
    fault = OpenProtocolErrors.format(error);
    try close() catch (_:Exception) {}
    return Err(error);
  }
  public function tryPoll(now:Float):Result<Bool, OpenProtocolError> {
    var existing = faultError;
    if (existing != null) return Err(existing);
    if (closed) return Err(Disconnected);
    try {
      if (!Math.isFinite(now) || now < 0 || now < lastNow) return fail(ClockMovedBackwards);
      lastNow = now;
      var received = transport.receive();
      if (received.length > 0) stream.feed(received);
      while (true) {
        var frame = stream.next();
        if (frame == null) break;
        lastTraffic = now;
        switch accept(frame, now) {
          case Ok(_):
          case Err(error): return fail(error);
        }
      }
      if (pending != null && now >= deadline) return fail(Timeout("Open Protocol command acknowledgement timed out"));
      if (heartbeatPending && now >= heartbeatDeadline) return fail(Timeout("Open Protocol keep-alive timed out"));
      if (pending == null && queue.length > 0) {
        var command = queue.shift();
        if (command != null) {
          pending = command;
          deadline = now + timeout;
          send(command.frame, now);
        }
      }
      if (initialized && !heartbeatPending && now - lastTraffic >= 10) {
        heartbeatPending = true;
        heartbeatDeadline = now + timeout;
        send(new OpenProtocolFrame(9999), now);
      }
      return Ok(true);
    } catch (error:Exception) {
      return fail(Protocol(error.message));
    }
  }
  public function poll(now:Float):Void {
    switch tryPoll(now) {
      case Ok(_):
      case Err(_):
    }
  }
}
