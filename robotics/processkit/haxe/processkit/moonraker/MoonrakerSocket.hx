package processkit.moonraker;

import haxeon.platform.event.EventPump;
import haxeon.platform.event.EventSubscription;
import haxeon.platform.interop.TransportInterop;
import nativekit.ffi.NativeKitTypes;
import std.Int64;
import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

private class Call {
  public final id:Int;
  public final complete:(Null<JsonValue>) -> Void;
  public final refused:Null<(String) -> Void>;
  public var deadline = 0.0;
  public function new(id:Int, complete:(Null<JsonValue>) -> Void, refused:Null<(String) -> Void>) {
    this.id = id;
    this.complete = complete;
    this.refused = refused;
  }
}

/**
 * Moonraker's JSON-RPC WebSocket, on NativeKit's message transport and polled by whoever owns the clock. After the opening
 * handshake it subscribes (`printer.objects.subscribe`) to the objects `MoonrakerStatus` reads: Moonraker answers with
 * their state and then pushes `notify_status_update` with the fields that changed, each of which is merged into the state
 * kept here, so a twin is told the moment the machine reports instead of when it next asks. A handshake or a call that is
 * not answered within `timeout` seconds, a malformed frame or a close from the server is the socket's `fault`, and ends it.
 *
 * Klippy can go away and come back behind an open socket (a firmware restart does both), and Moonraker forgets the
 * subscription when it does. The socket subscribes again when Klippy is ready; `klippyProblem` says why there is no live
 * state until then. A call that the server refuses is told to its caller and does not end the socket.
 */
class MoonrakerSocket implements std.Disposable {
  final transport:OwnedTransportHandle;
  final subscription:EventSubscription;
  var transportError:Null<String> = null;
  public final host:String;
  public final port:Int;
  public final timeout:Float;
  public private(set) var fault:Null<String> = null;
  /** Called with the machine's state each time the subscription answers or pushes an update. */
  public var onUpdate:Null<(MoonrakerStatus) -> Void> = null;
  /** The latest state, once the subscription has answered. */
  public private(set) var status:Null<MoonrakerStatus> = null;
  /** Why Klipper is not reporting its state, when the socket is open and it is not; null while it does. */
  public private(set) var klippyProblem:Null<String> = null;
  /** How many updates have arrived (the answer to the subscription counts), and the clock of the latest. */
  public private(set) var updates = 0;
  public private(set) var updatedAt = Math.NEGATIVE_INFINITY;
  final waiting:Array<{method:String, params:JsonValue, call:Call}> = [];
  final calls = new Map<Int, Call>();
  final merged = new Map<String, Map<String, JsonValue>>();
  var nextId = 1;
  var outstanding = 0;
  var open = false;
  var closed = false;
  var deadline = 0.0;
  var started = false;
  var subscribed = false;

  public function new(host:String, port:Int, events:EventPump, timeout:Float = 2.0, secure:Bool = false) {
    if (!Math.isFinite(timeout) || timeout <= 0.0) throw "Invalid Moonraker timeout";
    this.host = host;
    this.port = port;
    this.timeout = timeout;
    if (events == null || events.isDisposed()) throw "Moonraker requires the owner's NativeKit event pump";
    transport = TransportInterop.websocket(host, port, "/websocket", timeout, secure);
    subscription = events.listen(event -> switch event {
      case Raw(kind, source, _, result, _, _, _):
        if (closed || source.rawValue != transport.borrow().rawValue) return;
        if (kind == EventKind.TransportConnected) open = true;
        else if (kind == EventKind.TransportFailed
          || kind == EventKind.TransportClosed) {
          transportError = 'Moonraker WebSocket transport closed: $result';
        }
      case _:
    });
  }

  public function isOpen():Bool return open && fault == null;

  /** Whether the server has answered the subscription, with the machine's state or with why there is none. */
  public function answered():Bool return isOpen() && (status != null || klippyProblem != null);

  /** Asks for the objects `MoonrakerStatus` reads once the socket is open; updates follow on their own. */
  public function subscribe():Void {
    if (subscribed) return;
    subscribed = true;
    requestStatus();
  }

  function requestStatus():Void {
    call("printer.objects.subscribe",
      Object(JsonObject.of([new JsonField("objects", Object(MoonrakerStatus.subscription()))])), result -> {
        var obj = result?.asObject();
        merged.clear();
        merge(obj?.field("status"));
        klippyProblem = null;
        announce();
      }, why -> klippyProblem = 'Klipper is not available: $why');
  }

  /**
   * Calls a JSON-RPC method (sent when the socket opens, if it has not yet). `refused` is told why when the server
   * answers with an error.
   */
  public function call(method:String, params:JsonValue, complete:(Null<JsonValue>) -> Void,
      ?refused:(String) -> Void):Void {
    if (closed || fault != null) throw "Moonraker socket is disconnected";
    if (waiting.length + outstanding >= 64) throw "Moonraker call queue exceeded";
    waiting.push({method: method, params: params, call: new Call(nextId++, complete, refused)});
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    waiting.splice(0, waiting.length);
    subscription.dispose();
    calls.clear();
    outstanding = 0;
    open = false;
    transport.close();
  }

  public function dispose():Void {
    close();
  }

  /** The changes in `update` (objects of fields) laid over the state: a field is replaced whole, an object keeps the fields not mentioned. */
  function merge(update:Null<JsonValue>):Void {
    var obj = update?.asObject();
    if (obj == null) throw "Moonraker status update is not an object";
    for (entry in obj) {
      var fields = entry.value.asObject();
      if (fields == null) throw 'Moonraker status for "${entry.name}" is not an object';
      var own = merged.get(entry.name);
      if (own == null) {
        own = new Map();
        merged.set(entry.name, own);
      }
      for (field in fields) own.set(field.name, field.value);
    }
  }

  function mergedObject():JsonObject {
    var sections:Array<JsonField> = [];
    for (name => value in merged) {
      var own = value;
      var fields = [for (field in own.keys()) new JsonField(field, own.get(field))];
      sections.push(new JsonField(name, Object(JsonObject.of(fields))));
    }
    return JsonObject.of(sections);
  }

  function announce():Void {
    status = MoonrakerStatus.fromObjects(mergedObject(), status);
    updates++;
    var listener = onUpdate;
    if (listener != null) listener(status);
  }

  function sendFrame(bytes:Bytes):Void {
    var code = TransportInterop.sendStatus(transport.borrow(), bytes);
    if (code != Result.Ok) throw 'Moonraker transport send failed: $code';
  }

  function handle(message:Bytes, now:Float):Void {
    var parsed = switch Json.parse(message.toString()) {
      case Ok(v): v;
      case Err(error): throw 'Invalid Moonraker WebSocket JSON: $error';
    };
    var body = parsed.asObject();
    if (body == null) throw "Moonraker WebSocket message is not an object";
    var id = body.int("id");
    if (id != null) {
      var pending = calls.get(id);
      if (pending == null) throw "Unexpected Moonraker reply";
      calls.remove(id);
      outstanding--;
      var problem = body.object("error");
      if (problem != null) {
        var why = problem.string("message"), refused = pending.refused;
        if (refused != null) refused(why ?? "no reason given");
      } else {
        pending.complete(body.field("result"));
      }
    } else {
      switch body.string("method") {
        case "notify_status_update":
          var params = body.array("params");
          if (params == null || params.length < 1) throw "Moonraker status notification has no parameters";
          merge(params[0]);
          updatedAt = now;
          announce();
        case "notify_klippy_ready":
          if (subscribed) requestStatus();
          else klippyProblem = null;
        case "notify_klippy_shutdown":
          klippyProblem = "Klipper has shut down";
        case "notify_klippy_disconnected":
          klippyProblem = "Klipper is not running";
        case _:
      }
    }
  }

  /** Moves the conversation on: the handshake, the calls waiting to go out, and every message that has arrived. */
  public function poll(now:Float):Void {
    if (closed || fault != null) return;
    try {
      if (transportError != null) throw transportError;
      if (!started) {
        started = true;
        deadline = now + timeout;
      }
      if (!open && now >= deadline) throw "Moonraker WebSocket handshake timed out";
      if (open) {
        while (true) {
          var message = TransportInterop.receiveMessage(transport.borrow());
          if (message == null) break;
          handle(message, now);
          if (closed) return;
        }
        while (waiting.length > 0) {
          var next = waiting.shift();
          if (next == null) break;
          next.call.deadline = now + timeout;
          calls.set(next.call.id, next.call);
          outstanding++;
          sendFrame(Bytes.ofString(Json.print(Object(JsonObject.of([
            new JsonField("jsonrpc", Text("2.0")),
            new JsonField("method", Text(next.method)),
            new JsonField("params", next.params),
            new JsonField("id", Integer(Int64.ofInt(next.call.id)))
          ])))));
        }
        for (pending in calls) {
          if (now >= pending.deadline) throw "Moonraker call timed out";
        }
      }
    } catch (error:Exception) {
      fault = '$error';
      try close() catch (_:Exception) {}
    }
  }
}
