package processkit.testing;

import haxeon.platform.app.Runtime;
import haxeon.platform.event.EventSubscription;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.interop.TransportInterop;
import nativekit.ffi.NativeKitTypes;
import processkit.moonraker.MoonrakerStatus.MoonrakerHeater;
import processkit.testing.HttpFrames;
import processkit.testing.WebSocketFrames;
import std.Int64;
import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

private class Link {
  public final transport:TransportHandle;
  public final http = new HttpFrameStream();
  public var socket:Null<WebSocketReader> = null;
  /** What this connection subscribed to: object to fields (empty for all of them). */
  public var subscription:Null<Map<String, Array<String>>> = null;
  /** The last value sent for each `object.field`, as JSON, so that an update carries only what changed. */
  public final sent = new Map<String, String>();
  public var dropped = false;
  public function new(transport:TransportHandle) this.transport = transport;
}

/**
 * A Moonraker and a Klipper in one process, on a real TCP socket: it keeps uploaded files, answers the queries and print
 * commands the client sends, serves the JSON-RPC WebSocket with `printer.objects.subscribe` and pushes the fields that
 * changed, and runs a fake job when asked to print: the toolhead follows a polyline at a speed and the heaters come up to
 * their targets, advanced by `advance` so that a test paces it.
 *
 * Like Klipper it keeps two positions: `position`, where the nozzle is (`motion_report.live_position`), and the end of the
 * moves already queued, which runs `lookahead` millimetres ahead along the route while printing (`toolhead.position`).
 *
 * It also models the configuration: a `printer.cfg` uploaded to the config root is parsed when the firmware is restarted
 * (`printer/firmware_restart`; `FIRMWARE_RESTART` as a script fails, as on a machine whose Klippy goes away mid-request), after which `configfile.settings` holds what Klipper would report,
 * with `deviations` replacing values the way Klipper's own rounding or limits might and `warnings` as it would warn.
 */
class FakeMoonrakerServer {
  final listener:OwnedListenerHandle;
  final subscription:EventSubscription;
  final links:Array<Link> = [];
  /** Uploaded G-code by name, and the config root's files by name. */
  public final files = new Map<String, String>();
  public final configFiles = new Map<String, String>();
  public private(set) var requests = 0;
  public var state = "standby";
  public var filename = "";
  public var message = "";
  /** The polyline the toolhead follows while printing: x, y, z, e of each corner, millimetres. */
  public var route:Array<Array<Float>> = [
    [0.0, 0.0, 0.0, 0.0],
    [100.0, 0.0, 0.2, 5.0],
    [100.0, 100.0, 0.2, 10.0],
    [0.0, 100.0, 0.2, 15.0]
  ];
  public var speed = 50.0;
  /** How far ahead of the nozzle the queued moves end, millimetres of route, while printing. */
  public var lookahead = 8.0;
  public var position = [0.0, 0.0, 0.0, 0.0];
  public var extruder:MoonrakerHeater = new MoonrakerHeater(temperature: 22.0, target: 0.0);
  public var bed:MoonrakerHeater = new MoonrakerHeater(temperature: 22.0, target: 0.0);
  /** Klippy's state (`startup`, `ready`, `error`) and its message. */
  public var klippyState = "ready";
  public var stateMessage = "";
  /** How many `server/info` answers say `startup` after a restart before Klippy is ready. */
  public var startupAnswers = 2;
  /** Values the running configuration reports instead of the file's: `section/key` to text. */
  public final deviations = new Map<String, String>();
  public final warnings:Array<String> = [];
  public final scripts:Array<String> = [];
  public private(set) var restarts = 0;
  public var fragmentedSocketMessages = false;
  /** Requests to these paths are refused with status 400 and this message. */
  public final refusals = new Map<String, String>();
  /** Requests to these paths are received and never answered. */
  public final unanswered = new Map<String, Bool>();
  /** Why `printer.objects.subscribe` is refused; null when it is not. */
  public var subscriptionRefusal:Null<String> = null;
  /** The paths of the requests received, in order. */
  public final received:Array<String> = [];
  public private(set) var pongs = 0;
  var settings:JsonValue = Object(JsonObject.of([]));
  var startupLeft = 0;
  var travelled = 0.0;

  function new(listener:OwnedListenerHandle, subscription:EventSubscription) {
    this.listener = listener;
    this.subscription = subscription;
  }

  /** Listens on `port`; connections are accepted as the runtime's events are polled. */
  public static function start(runtime:Runtime, port:Int):FakeMoonrakerServer {
    var listener = TransportInterop.listen(port);
    var holder:Array<FakeMoonrakerServer> = [];
    var token = runtime.events.listen((event:PlatformEvent) -> {
      switch event {
        case Raw(kind, source, _, _, _, _, data):
          if (kind == EventKind.TransportAccepted && source.rawValue == listener.borrow().rawValue
            && holder.length == 1) {
            holder[0].links.push(new Link(new TransportHandle(data.getInt32(4))));
          }
        case _:
          return;
      }
    });
    var server = new FakeMoonrakerServer(listener, token);
    holder.push(server);
    return server;
  }

  /** The number of connections made so far. */
  public function connections():Int return links.length;

  /** Closes every connection and stops listening. */
  public function stop():Void {
    drop();
    subscription.dispose();
    listener.close();
  }

  public function drop():Void {
    for (link in links) {
      if (!link.dropped) {
        TransportInterop.close(link.transport);
        link.dropped = true;
      }
    }
  }

  function length():Float {
    var total = 0.0;
    for (index in 1...route.length) total += distance(route[index - 1], route[index]);
    return total;
  }

  static function distance(a:Array<Float>,
      b:Array<Float>):Float return Math.sqrt(Math.pow(b[0] - a[0], 2) + Math.pow(b[1] - a[1],
    2) + Math.pow(b[2] - a[2],
    2));

  function progress():Float {
    var total = length();
    return total <= 0.0 ? 0.0 : Math.min(1.0, travelled / total);
  }

  /** The route's point `along` millimetres from its start, and its extruder travel per millimetre there. */
  function routeAt(along:Float):{point:Array<Float>, feed:Float} {
    var left = Math.max(0.0, along);
    for (index in 1...route.length) {
      var span = distance(route[index - 1], route[index]);
      if (left <= span) {
        var fraction = span <= 0.0 ? 0.0 : left / span;
        return {
          point: [for (axis in 0...4) route[index
            - 1][axis] + fraction * (route[index][axis] - route[index - 1][axis])],
          feed: span <= 0.0 ? 0.0 : (route[index][3] - route[index - 1][3]) / span
        };
      }
      left -= span;
    }
    return {point: route[route.length - 1].copy(), feed: 0.0};
  }

  /** Lets `seconds` pass: heaters move 5 degrees a second towards their targets, and a printing toolhead moves along the route; subscribers are told what changed. */
  public function advance(seconds:Float):Void {
    function approach(heater:MoonrakerHeater):MoonrakerHeater {
      var goal = heater.target > 0.0 ? heater.target : 22.0;
      var step = 5.0 * seconds;
      var temp = Math.abs(goal - heater.temperature)
        <= step ? goal : heater.temperature + (goal > heater.temperature ? step : -step);
      return heater with {temperature: temp};
    }
    extruder = approach(extruder);
    bed = approach(bed);
    if (state == "printing") {
      travelled += speed * seconds;
      position = routeAt(travelled).point;
      if (travelled >= length()) state = "complete";
    }
    push();
  }

  function printing():Bool return state == "printing";

  static function numbers(values:Array<Float>):JsonValue return List([for (v in values) Number(v)]);

  static function object(fields:Array<JsonField>):JsonValue return Object(JsonObject.of(fields));

  /** Every object Klipper reports, as the fake models them. */
  function objects():Map<String, Map<String, JsonValue>> {
    var here = routeAt(travelled);
    var queued = printing() ? routeAt(travelled + lookahead).point : position.copy();
    var table = new Map<String, Map<String, JsonValue>>();
    function put(name:String, fields:Array<JsonField>):Void {
      var map = new Map<String, JsonValue>();
      for (field in fields) map.set(field.name, field.value);
      table.set(name, map);
    }
    put("motion_report", [
      new JsonField("live_position", numbers(position)),
      new JsonField("live_velocity", Number(printing() ? speed : 0.0)),
      new JsonField("live_extruder_velocity", Number(printing() ? here.feed * speed : 0.0))
    ]);
    put("toolhead", [new JsonField("position", numbers(queued))]);
    put("extruder", [
      new JsonField("temperature", Number(extruder.temperature)),
      new JsonField("target", Number(extruder.target))
    ]);
    put("heater_bed", [
      new JsonField("temperature", Number(bed.temperature)),
      new JsonField("target", Number(bed.target))
    ]);
    put("print_stats", [
      new JsonField("state", Text(state)),
      new JsonField("filename", Text(filename)),
      new JsonField("message", Text(message))
    ]);
    put("webhooks", [
      new JsonField("state", Text(klippyState)),
      new JsonField("state_message", Text(stateMessage))
    ]);
    put("virtual_sdcard", [new JsonField("progress", Number(progress()))]);
    put("configfile", [
      new JsonField("settings", settings),
      new JsonField("warnings",
        List([
          for (text in warnings) object([new JsonField("type", Text("warning")), new JsonField("message", Text(text))])
        ]))
    ]);
    return table;
  }

  /** The objects and fields asked for (all fields of an object when its list is empty), as the JSON object Moonraker sends. */
  function select(asked:Map<String, Array<String>>):JsonObject {
    var all = objects();
    var result:Array<JsonField> = [];
    for (name => entry in asked) {
      var own = all.get(name);
      if (own == null) continue;
      var fields:Array<JsonField> = [];
      var wanted = entry;
      for (field => value in own) {
        if (wanted.length == 0 || wanted.contains(field)) {
          fields.push(new JsonField(field,
            value));
        }
      }
      result.push(new JsonField(name, Object(JsonObject.of(fields))));
    }
    return JsonObject.of(result);
  }

  function sendHttp(link:Link, status:Int, reason:String, value:JsonValue):Void TransportInterop.send(link.transport,
    FakeHttpResponse.encode(status, reason, "application/json", Bytes.ofString(Json.print(value))));

  function sendSocket(link:Link, value:JsonValue):Void {
    var payload = Bytes.ofString(Json.print(value));
    if (!fragmentedSocketMessages) {
      TransportInterop.send(link.transport, WebSocketFrames.encode(WebSocketMessage.TEXT, payload));
      return;
    }
    var first = WebSocketFrames.encode(WebSocketMessage.TEXT, payload.sub(0, 3));
    first.set(0, WebSocketMessage.TEXT); // FIN clear, followed by a control frame and a continuation.
    var wire = new std.bytes.BytesBuffer();
    wire.add(first);
    wire.add(WebSocketFrames.encode(WebSocketMessage.PING, Bytes.ofString("alive")));
    wire.add(WebSocketFrames.encode(0, payload.sub(3, payload.length - 3)));
    TransportInterop.send(link.transport, wire.getBytes());
  }

  /** Tells every open socket something about Klippy (`notify_klippy_ready` and the like). */
  public function announceKlippy(method:String):Void {
    for (link in links) {
      if (!link.dropped && link.socket != null) {
        sendSocket(link,
          object([new JsonField("jsonrpc", Text("2.0")), new JsonField("method", Text(method))]));
      }
    }
  }

  /** Klippy goes away: Moonraker forgets what was subscribed to and says so. */
  public function loseKlippy():Void {
    for (link in links) link.subscription = null;
    announceKlippy("notify_klippy_disconnected");
  }

  /** Tells each subscriber the fields that changed since it was last told. */
  function push():Void {
    for (link in links) {
      var asked = link.subscription;
      if (link.dropped || asked == null) continue;
      var current = select(asked), changes:Array<JsonField> = [], any = false;
      for (section in current) {
        var fields = section.value.asObject();
        if (fields == null) continue;
        var delta:Array<JsonField> = [];
        for (field in fields) {
          var encoded = Json.print(field.value);
          if (link.sent.get(section.name + "." + field.name) == encoded) continue;
          link.sent.set(section.name + "." + field.name, encoded);
          delta.push(field);
          any = true;
        }
        if (delta.length > 0) changes.push(new JsonField(section.name, Object(JsonObject.of(delta))));
      }
      if (any) {
        sendSocket(link,
          object([
            new JsonField("jsonrpc", Text("2.0")),
            new JsonField("method", Text("notify_status_update")),
            new JsonField("params", List([Object(JsonObject.of(changes)), Number(0.0)]))
          ]));
      }
    }
  }

  function begin(name:String):Bool {
    if (!files.exists(name)) return false;
    filename = name;
    state = "printing";
    travelled = 0.0;
    message = "";
    // The toolhead stands at the start of its route when the print begins, not where it was before.
    if (route.length > 0) position = route[0].copy();
    extruder = extruder with {target: 210.0};
    bed = bed with {target: 60.0};
    return true;
  }

  /** Answers what has arrived on every connection; call from the test's loop. */
  public function poll():Void {
    for (link in links.copy()) {
      if (link.dropped) continue;
      var buffer = Bytes.alloc(65536);
      var received = nativekit.ffi.NativeKit.nk_transport_receive(link.transport, buffer);
      if (received.status == Result.TransportWouldBlock) continue;
      if (received.status == Result.TransportClosed) {
        TransportInterop.close(link.transport);
        link.dropped = true;
        continue;
      }
      if (received.status != Result.Ok) throw 'Fake Moonraker receive failed: ${received.status}';
      var bytes = Bytes.view(buffer, 0, Int64.toInt(received.out_received));
      var socket = link.socket;
      if (socket != null) {
        socket.feed(bytes);
        while (true) {
          var message = socket.next();
          if (message == null) break;
          if (message.opcode == WebSocketMessage.TEXT) rpc(link, Json.parse(message.text()).unwrap());
          else if (message.opcode == WebSocketMessage.PING) {
            TransportInterop.send(link.transport,
              WebSocketFrames.encode(WebSocketMessage.PONG, message.payload));
          }
          else if (message.opcode == WebSocketMessage.PONG) {
            if (message.text() == "alive") pongs++;
          } else if (message.opcode == WebSocketMessage.CLOSE) {
            TransportInterop.close(link.transport);
            link.dropped = true;
          }
        }
        continue;
      }
      if (bytes.length > 0) link.http.feed(bytes);
      while (link.socket == null && !link.dropped) {
        var request = link.http.nextRequest();
        if (request == null) break;
        requests++;
        handle(link, request);
      }
      link.socket?.feed(link.http.takeRest());
    }
  }

  function rpc(link:Link, rawCall:JsonValue):Void {
    var call = rawCall.asObject();
    if (call == null) return;
    var id = call.field("id");
    var idValue = id ?? Null;
    var method = call.string("method");
    var params = call.object("params");
    var refusal = subscriptionRefusal;
    if (method == "printer.objects.subscribe" && refusal != null) {
      sendSocket(link,
        object([
          new JsonField("jsonrpc", Text("2.0")),
          new JsonField("error",
            object([new JsonField("code", Integer(Int64.ofInt(503))), new JsonField("message", Text(refusal))])),
          new JsonField("id", idValue)
        ]));
    }
    else if (method == "printer.objects.subscribe") {
      var asked = new Map<String, Array<String>>();
      var wanted = params?.object("objects");
      if (wanted != null) {
        for (entry in wanted) {
          var list = entry.value.asList();
          var names:Array<String> = [];
          if (list != null) {
            for (item in list) {
              var name = item.asText();
              if (name != null) names.push(name);
            }
          }
          asked.set(entry.name, names);
        }
      }
      link.subscription = asked;
      link.sent.clear();
      var status = select(asked);
      for (section in status) {
        var fields = section.value.asObject();
        if (fields == null) continue;
        for (field in fields) link.sent.set(section.name + "." + field.name, Json.print(field.value));
      }
      sendSocket(link,
        object([
          new JsonField("jsonrpc", Text("2.0")),
          new JsonField("result",
            object([new JsonField("eventtime", Number(0.0)), new JsonField("status", Object(status))])),
          new JsonField("id", idValue)
        ]));
    } else {
      sendSocket(link,
        object([
          new JsonField("jsonrpc", Text("2.0")),
          new JsonField("error",
            object([
              new JsonField("code", Integer(Int64.ofInt(-32601))),
              new JsonField("message", Text("Method not found"))
            ])),
          new JsonField("id", idValue)
        ]));
    }
  }

  function handle(link:Link, request:HttpRequest):Void {
    var targetParts = request.target.splitOnce("?");
    var path = targetParts?.before ?? request.target;
    var query = new Map<String, String>();
    if (targetParts != null) {
      for (pair in targetParts.after.split("&")) {
        var kv = pair.splitOnce("=");
        query.set(kv?.before ?? pair, kv == null ? "" : percentDecode(kv.after));
      }
    }
    received.push(path);
    if (unanswered.exists(path)) return;
    var refusal = refusals.get(path);
    if (refusal != null) {
      sendHttp(link,
        400,
        "Bad Request",
        object([
          new JsonField("error", object([
            new JsonField("code", Integer(Int64.ofInt(400))),
            new JsonField("message", Text(refusal))
          ]))
        ]));
      return;
    }
    switch [request.method, path] {
      case ["GET", "/websocket"]:
        upgrade(link, request);
      case ["GET", "/server/info"]:
        var answer = klippyState;
        if (startupLeft > 0) {
          startupLeft--;
          answer = "startup";
          if (startupLeft == 0) announceKlippy("notify_klippy_ready");
        } else if (klippyState == "startup") {
          klippyState = "ready";
          answer = "ready";
        }
        sendHttp(link,
          200,
          "OK",
          object([
            new JsonField("result",
              object([
                new JsonField("klippy_state", Text(answer)),
                new JsonField("klippy_connected", Bool(answer != "error")),
                new JsonField("state_message", Text(stateMessage)),
                new JsonField("moonraker_version", Text("fake"))
              ]))
          ]));
      case ["GET", "/printer/objects/query"]:
        var asked = new Map<String, Array<String>>();
        for (name => entry in query) {
          var value = entry;
          asked.set(name, value == null || value == "" ? [] : value.split(","));
        }
        sendHttp(link,
          200,
          "OK",
          object([
            new JsonField("result",
              object([new JsonField("eventtime", Number(0.0)), new JsonField("status", Object(select(asked)))]))
          ]));
      case ["POST", "/server/files/upload"]:
        upload(link, request);
      case ["POST", "/printer/gcode/script"]:
        var script = query.get("script");
        if (script != null) scripts.push(script);
        if (script == "FIRMWARE_RESTART") {
          restart();
          sendHttp(link,
            503,
            "Service Unavailable",
            object([new JsonField("error", object([new JsonField("message", Text("Klippy Disconnected"))]))]));
        } else {
          sendHttp(link, 200, "OK", object([new JsonField("result", Text("ok"))]));
        }
      case ["POST", "/printer/firmware_restart"]:
        restart();
        sendHttp(link, 200, "OK", object([new JsonField("result", Text("ok"))]));
      case ["POST", "/printer/print/start"]:
        var filename = query.get("filename");
        if (filename != null && begin(filename)) {
          sendHttp(link, 200, "OK", object([new JsonField("result", Text("ok"))]));
          push();
        } else {
          sendHttp(link,
            404,
            "Not Found",
            object([new JsonField("error", object([new JsonField("message", Text("file not found"))]))]));
        }
      case ["POST", "/printer/print/pause"]:
        if (state == "printing") state = "paused";
        sendHttp(link, 200, "OK", object([new JsonField("result", Text("ok"))]));
        push();
      case ["POST", "/printer/print/resume"]:
        if (state == "paused") state = "printing";
        sendHttp(link, 200, "OK", object([new JsonField("result", Text("ok"))]));
        push();
      case ["POST", "/printer/print/cancel"]:
        if (state == "printing" || state == "paused") {
          state = "cancelled";
          extruder = extruder with {target: 0.0};
          bed = bed with {target: 0.0};
        }
        sendHttp(link, 200, "OK", object([new JsonField("result", Text("ok"))]));
        push();
      case _:
        if (request.method == "GET" && path.startsWith("/server/files/")) {
          var parts = path.removePrefix("/server/files/").split("/"), root = parts.shift();
          var name = [for (part in parts) percentDecode(part)].join("/");
          var content = root == "config" ? configFiles.get(name) : root == "gcodes" ? files.get(name) : null;
          if (content == null) {
            sendHttp(link,
              404,
              "Not Found",
              object([new JsonField("error", object([new JsonField("message", Text("file not found"))]))]));
          }
          else {
            TransportInterop.send(link.transport,
              FakeHttpResponse.encode(200, "OK", "text/csv", Bytes.ofString(content)));
          }
        } else {
          sendHttp(link,
            404,
            "Not Found",
            object([new JsonField("error", object([new JsonField("message", Text("no such endpoint"))]))]));
        }
    }
  }

  function upgrade(link:Link, request:HttpRequest):Void {
    var key = request.header("Sec-WebSocket-Key");
    if (key == null || request.header("Upgrade") == null) {
      sendHttp(link,
        400,
        "Bad Request",
        object([new JsonField("error", object([new JsonField("message", Text("not an upgrade"))]))]));
      return;
    }
    TransportInterop.send(link.transport,
      Bytes.ofString("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
      + "Sec-WebSocket-Accept: " + WebSocketFrames.acceptFor(key) + "\r\n\r\n"));
    link.socket = new WebSocketReader();
  }

  /** Klipper's restart: the config root's `printer.cfg` is read, and Klippy is back after `startupAnswers` answers of `startup`. */
  function restart():Void {
    restarts++;
    loseKlippy();
    var text = configFiles.get("printer.cfg");
    if (text == null) {
      klippyState = "error";
      stateMessage = "Unable to open config file printer.cfg";
      settings = object([]);
      return;
    }
    settings = typed(text);
    klippyState = "ready";
    stateMessage = "";
    startupLeft = startupAnswers;
    if (startupLeft == 0) announceKlippy("notify_klippy_ready");
  }

  static function number(text:String):Null<Float> {
    if (text == "") return null;
    for (code in text.codePoints()) {
      if (!((code >= 48
        && code <= 57) || code == 43 || code == 45 || code == 46 || code == 101 || code == 69)) {
        return null;
      }
    }
    var value = Float.parse(text.trim()).unwrapOr(Float.NaN);
    return Math.isFinite(value) ? value : null;
  }

  /** `configfile.settings` for a config's text: sections and keys lower-cased, numbers and booleans as such, `deviations` applied. */
  function typed(text:String):JsonValue {
    var result = new Map<String, Map<String, JsonValue>>();
    var section:Null<Map<String, JsonValue>> = null;
    var sectionName = "";
    for (raw in text.split("\n")) {
      var line = raw.trim();
      if (line == "" || line.startsWith("#") || line.startsWith(";")) continue;
      if (line.startsWith("[")) {
        sectionName = line.removePrefix("[").removeSuffix("]");
        var lower = sectionName.toLowerCase();
        var existing = result.get(lower);
        if (existing == null) {
          existing = new Map();
          result.set(lower, existing);
        }
        section = existing;
        continue;
      }
      var colon = line.find(":"), equals = line.find("=");
      var at = colon == null ? equals : (equals == null ? colon : (colon.isBefore(equals) ? colon : equals));
      var own = section;
      if (own == null || at == null || at.equals(line.startIndex())) continue;
      var key = line.slice(line.startIndex(), at).trim().toLowerCase();
      var value = line.slice(line.indexAfter(at)).trim();
      var deviation = deviations.get(sectionName + "/" + key);
      if (deviation != null) value = deviation;
      var parsed = number(value);
      var typedValue:JsonValue = Text(value);
      // Klipper parses a ratio list (`gear_ratio: 54:18`) into lists of numbers.
      var ratios = [for (pair in value.split(",")) [for (part in pair.split(":")) number(part.trim())]];
      var isList = value.contains(":")
        && [for (pair in ratios) for (part in pair) if (part == null) part].length == 0;
      if (isList) {
        typedValue = List([
          for (pair in ratios) List([for (part in pair) Number(part ?? 0.0)])
        ]);
      }
      else if (parsed != null) typedValue = Number(parsed);
      else if (value.toLowerCase() == "true") typedValue = Bool(true);
      else if (value.toLowerCase() == "false") typedValue = Bool(false);
      own.set(key, typedValue);
    }
    var sections:Array<JsonField> = [];
    for (name => value in result) {
      var own = value;
      sections.push(new JsonField(name,
        Object(JsonObject.of([for (k in own.keys()) new JsonField(k, own.get(k))]))));
    }
    return Object(JsonObject.of(sections));
  }

  /** A query value with its %XX escapes undone (UTF-8). */
  static function percentDecode(text:String):String {
    var out = new std.bytes.BytesBuffer(), index = 0;
    var bytes = Bytes.ofString(text);
    while (index < bytes.length) {
      var code = bytes.get(index);
      if (code == 37 && index + 2 < bytes.length + 0) {
        var decodedByte = (switch Int.parse(bytes.getString(index + 1, 2).trim(), 16) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (decodedByte == null) throw 'Invalid percent escape in "$text"';
        out.addByte(decodedByte);
        index += 3;
      } else {
        out.addByte(code);
        index++;
      }
    }
    return out.getBytes().toString();
  }

  /** A multipart form: the fields `root` and `print`, and the file part. */
  function upload(link:Link, request:HttpRequest):Void {
    var type = request.header("Content-Type");
    var boundaryParts = type?.splitOnce("boundary=");
    if (boundaryParts == null) {
      sendHttp(link,
        400,
        "Bad Request",
        object([new JsonField("error", object([new JsonField("message", Text("not multipart"))]))]));
      return;
    }
    var boundary = "--" + boundaryParts.after;
    var fields = new Map<String, String>();
    var name = "", content = "";
    for (part in request.body.toString().split(boundary)) {
      var split = part.splitOnce("\r\n\r\n");
      if (split == null) continue;
      var head = split.before, value = split.after.removeSuffix("\r\n");
      var nameParts = head.splitOnce('name="');
      if (nameParts == null) continue;
      var nameEnd = nameParts.after.splitOnce('"');
      if (nameEnd == null) continue;
      var field = nameEnd.before;
      var fileParts = head.splitOnce('filename="');
      if (fileParts != null) {
        var fileEnd = fileParts.after.splitOnce('"');
        if (fileEnd != null) name = fileEnd.before;
        content = value;
      } else {
        fields.set(field, value);
      }
    }
    var root = fields.get("root");
    if (name == "" || root == null || (root != "gcodes" && root != "config")) {
      sendHttp(link,
        400,
        "Bad Request",
        object([new JsonField("error", object([new JsonField("message", Text("no file"))]))]));
      return;
    }
    var started = false;
    if (root == "config") {
      configFiles.set(name, content);
    }
    else {
      files.set(name, content);
      started = fields.get("print") == "true" && begin(name);
    }
    sendHttp(link,
      201,
      "Created",
      object([
        new JsonField("item", object([new JsonField("path", Text(name)), new JsonField("root", Text(root))])),
        new JsonField("print_queued", Bool(false)),
        new JsonField("print_started", Bool(started))
      ]));
    push();
  }
}
