package materia.process.testing;

import haxeon.platform.app.Runtime;
import haxeon.platform.event.EventSubscription;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.interop.TransportInterop;
import materia.process.moonraker.MoonrakerStatus.MoonrakerHeater;
import materia.process.testing.HttpFrames;
import materia.process.testing.WebSocketFrames;
import nativekit.ffi.NativeKitTypes;
import std.Int64;
import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

private class Link {
  public final transport:TransportHandle;
  public final http = HttpFrameStream();
  public var socket:Null<WebSocketReader> = null;
  /** What this connection subscribed to: object to fields (empty for all of them). */
  public var subscription:Null<Map<String, Array<String>>> = null;
  /** The last value sent for each `object.field`, as JSON, so that an update carries only what changed. */
  public final sent = Map<String, String>();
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
  final links:Array<Link> = [];
  /** Uploaded G-code by name, and the config root's files by name. */
  public final files = Map<String, String>();
  public final configFiles = Map<String, String>();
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
  public var extruder:MoonrakerHeater = MoonrakerHeater(temperature: 22.0, target: 0.0);
  public var bed:MoonrakerHeater = MoonrakerHeater(temperature: 22.0, target: 0.0);
  /** Klippy's state (`startup`, `ready`, `error`) and its message. */
  public var klippyState = "ready";
  public var stateMessage = "";
  /** How many `server/info` answers say `startup` after a restart before Klippy is ready. */
  public var startupAnswers = 2;
  /** Values the running configuration reports instead of the file's: `section/key` to text. */
  public final deviations = Map<String, String>();
  public final warnings:Array<String> = [];
  public final scripts:Array<String> = [];
  public private(set) var restarts = 0;
  public var fragmentedSocketMessages = false;
  /** Requests to these paths are refused with status 400 and this message. */
  public final refusals = Map<String, String>();
  /** Requests to these paths are received and never answered. */
  public final unanswered = Map<String, Bool>();
  /** Why `printer.objects.subscribe` is refused; null when it is not. */
  public var subscriptionRefusal:Null<String> = null;
  /** The paths of the requests received, in order. */
  public final received:Array<String> = [];
  public private(set) var pongs = 0;
  var settings:JsonValue = Object(JsonObject.of([]));
  var startupLeft = 0;
  var travelled = 0.0;

  function new(final listener:OwnedListenerHandle, final subscription:EventSubscription) {}

  /** Listens on `port`; connections are accepted as the runtime's events are polled. */
  public static function start(runtime:Runtime, port:Int):FakeMoonrakerServer {
    final listener = TransportInterop.listen(port);
    final holder:Array<FakeMoonrakerServer> = [];
    final token = runtime.events.listen((event:PlatformEvent) -> {
      switch event {
        case Raw(kind, source, _, _, _, _, data):
          if (kind == EventKind.TransportAccepted && source.rawValue == listener.borrow().rawValue
            && holder.length == 1) {
            holder[0].links.push(Link(TransportHandle(data.getInt32(4))));
          }
        case _:
          return;
      }
    });
    final server = FakeMoonrakerServer(listener, token);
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
    final total = length();
    return total <= 0.0 ? 0.0 : Math.min(1.0, travelled / total);
  }

  /** The route's point `along` millimetres from its start, and its extruder travel per millimetre there. */
  function routeAt(along:Float):{point:Array<Float>, feed:Float} {
    var left = Math.max(0.0, along);
    for (index in 1...route.length) {
      final span = distance(route[index - 1], route[index]);
      if (left <= span) {
        final fraction = span <= 0.0 ? 0.0 : left / span;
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
      final goal = heater.target > 0.0 ? heater.target : 22.0;
      final step = 5.0 * seconds;
      final temp = if (Math.abs(goal - heater.temperature)
        <= step) goal else heater.temperature + (if (goal > heater.temperature) step else -step);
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
    final here = routeAt(travelled);
    final queued = printing() ? routeAt(travelled + lookahead).point : position.copy();
    final table = Map<String, Map<String, JsonValue>>();
    function put(name:String, fields:Array<JsonField>):Void {
      final map = Map<String, JsonValue>();
      for (field in fields) map.set(field.name, field.value);
      table.set(name, map);
    }
    put("motion_report", [
      JsonField("live_position", numbers(position)),
      JsonField("live_velocity", Number(printing() ? speed : 0.0)),
      JsonField("live_extruder_velocity", Number(printing() ? here.feed * speed : 0.0))
    ]);
    put("toolhead", [JsonField("position", numbers(queued))]);
    put("extruder", [
      JsonField("temperature", Number(extruder.temperature)),
      JsonField("target", Number(extruder.target))
    ]);
    put("heater_bed", [
      JsonField("temperature", Number(bed.temperature)),
      JsonField("target", Number(bed.target))
    ]);
    put("print_stats", [
      JsonField("state", Text(state)),
      JsonField("filename", Text(filename)),
      JsonField("message", Text(message))
    ]);
    put("webhooks", [
      JsonField("state", Text(klippyState)),
      JsonField("state_message", Text(stateMessage))
    ]);
    put("virtual_sdcard", [JsonField("progress", Number(progress()))]);
    put("configfile", [
      JsonField("settings", settings),
      JsonField("warnings",
        List([
          for (text in warnings) object([JsonField("type", Text("warning")), JsonField("message", Text(text))])
        ]))
    ]);
    return table;
  }

  /** The objects and fields asked for (all fields of an object when its list is empty), as the JSON object Moonraker sends. */
  function select(asked:Map<String, Array<String>>):JsonObject {
    final all = objects();
    final result:Array<JsonField> = [];
    for (name => entry in asked) {
      final own = all.get(name);
      if (own == null) continue;
      final fields:Array<JsonField> = [];
      final wanted = entry;
      for (field => value in own) {
        if (wanted.length == 0 || wanted.contains(field)) {
          fields.push(JsonField(field,
            value));
        }
      }
      result.push(JsonField(name, Object(JsonObject.of(fields))));
    }
    return JsonObject.of(result);
  }

  function sendHttp(link:Link, status:Int, reason:String, value:JsonValue):Void TransportInterop.send(link.transport,
    FakeHttpResponse.encode(status, reason, "application/json", Bytes.ofString(Json.print(value))));

  function sendSocket(link:Link, value:JsonValue):Void {
    final payload = Bytes.ofString(Json.print(value));
    if (!fragmentedSocketMessages) {
      TransportInterop.send(link.transport, WebSocketFrames.encode(WebSocketMessage.TEXT, payload));
      return;
    }
    final first = WebSocketFrames.encode(WebSocketMessage.TEXT, payload.sub(0, 3));
    first.set(0, WebSocketMessage.TEXT); // FIN clear, followed by a control frame and a continuation.
    final wire = std.bytes.BytesBuffer();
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
          object([JsonField("jsonrpc", Text("2.0")), JsonField("method", Text(method))]));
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
      final asked = link.subscription;
      if (link.dropped || asked == null) continue;
      final current = select(asked);
      final changes:Array<JsonField> = [];
      var any = false;
      for (section in current) {
        final fields = section.value.asObject();
        if (fields == null) continue;
        final delta:Array<JsonField> = [];
        for (field in fields) {
          final encoded = Json.print(field.value);
          if (link.sent.get(section.name + "." + field.name) == encoded) continue;
          link.sent.set(section.name + "." + field.name, encoded);
          delta.push(field);
          any = true;
        }
        if (delta.length > 0) changes.push(JsonField(section.name, Object(JsonObject.of(delta))));
      }
      if (any) {
        sendSocket(link,
          object([
            JsonField("jsonrpc", Text("2.0")),
            JsonField("method", Text("notify_status_update")),
            JsonField("params", List([Object(JsonObject.of(changes)), Number(0.0)]))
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
      final buffer = Bytes.alloc(65536);
      final received = nativekit.ffi.NativeKit.nk_transport_receive(link.transport, buffer);
      if (received.status == Result.TransportWouldBlock) continue;
      if (received.status == Result.TransportClosed) {
        TransportInterop.close(link.transport);
        link.dropped = true;
        continue;
      }
      if (received.status != Result.Ok) throw 'Fake Moonraker receive failed: ${received.status}';
      final bytes = Bytes.view(buffer, 0, Int64.toInt(received.out_received));
      final socket = link.socket;
      if (socket != null) {
        socket.feed(bytes);
        while (true) {
          final message = socket.next();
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
        final request = link.http.nextRequest();
        if (request == null) break;
        requests++;
        handle(link, request);
      }
      link.socket?.feed(link.http.takeRest());
    }
  }

  function rpc(link:Link, rawCall:JsonValue):Void {
    final call = rawCall.asObject();
    if (call == null) return;
    final id = call.field("id");
    final idValue = id ?? Null;
    final method = call.string("method");
    final params = call.object("params");
    final refusal = subscriptionRefusal;
    if (method == "printer.objects.subscribe" && refusal != null) {
      sendSocket(link,
        object([
          JsonField("jsonrpc", Text("2.0")),
          JsonField("error",
            object([JsonField("code", Integer(Int64.ofInt(503))), JsonField("message", Text(refusal))])),
          JsonField("id", idValue)
        ]));
    }
    else if (method == "printer.objects.subscribe") {
      final asked = Map<String, Array<String>>();
      final wanted = params?.object("objects");
      if (wanted != null) {
        for (entry in wanted) {
          final list = entry.value.asList();
          final names:Array<String> = [];
          if (list != null) {
            for (item in list) {
              final name = item.asText();
              if (name != null) names.push(name);
            }
          }
          asked.set(entry.name, names);
        }
      }
      link.subscription = asked;
      link.sent.clear();
      final status = select(asked);
      for (section in status) {
        final fields = section.value.asObject();
        if (fields == null) continue;
        for (field in fields) link.sent.set(section.name + "." + field.name, Json.print(field.value));
      }
      sendSocket(link,
        object([
          JsonField("jsonrpc", Text("2.0")),
          JsonField("result",
            object([JsonField("eventtime", Number(0.0)), JsonField("status", Object(status))])),
          JsonField("id", idValue)
        ]));
    } else {
      sendSocket(link,
        object([
          JsonField("jsonrpc", Text("2.0")),
          JsonField("error",
            object([
              JsonField("code", Integer(Int64.ofInt(-32601))),
              JsonField("message", Text("Method not found"))
            ])),
          JsonField("id", idValue)
        ]));
    }
  }

  function handle(link:Link, request:HttpRequest):Void {
    final targetParts = request.target.splitOnce("?");
    final path = targetParts?.before ?? request.target;
    final query = Map<String, String>();
    if (targetParts != null) {
      for (pair in targetParts.after.split("&")) {
        final kv = pair.splitOnce("=");
        query.set(kv?.before ?? pair, kv == null ? "" : percentDecode(kv.after));
      }
    }
    received.push(path);
    if (unanswered.exists(path)) return;
    final refusal = refusals.get(path);
    if (refusal != null) {
      sendHttp(link,
        400,
        "Bad Request",
        object([
          JsonField("error", object([
            JsonField("code", Integer(Int64.ofInt(400))),
            JsonField("message", Text(refusal))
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
            JsonField("result",
              object([
                JsonField("klippy_state", Text(answer)),
                JsonField("klippy_connected", Bool(answer != "error")),
                JsonField("state_message", Text(stateMessage)),
                JsonField("moonraker_version", Text("fake"))
              ]))
          ]));
      case ["GET", "/printer/objects/query"]:
        final asked = Map<String, Array<String>>();
        for (name => entry in query) {
          final value = entry;
          asked.set(name, value == null || value == "" ? [] : value.split(","));
        }
        sendHttp(link,
          200,
          "OK",
          object([
            JsonField("result",
              object([JsonField("eventtime", Number(0.0)), JsonField("status", Object(select(asked)))]))
          ]));
      case ["POST", "/server/files/upload"]:
        upload(link, request);
      case ["POST", "/printer/gcode/script"]:
        final script = query.get("script");
        if (script != null) scripts.push(script);
        if (script == "FIRMWARE_RESTART") {
          restart();
          sendHttp(link,
            503,
            "Service Unavailable",
            object([JsonField("error", object([JsonField("message", Text("Klippy Disconnected"))]))]));
        } else {
          sendHttp(link, 200, "OK", object([JsonField("result", Text("ok"))]));
        }
      case ["POST", "/printer/firmware_restart"]:
        restart();
        sendHttp(link, 200, "OK", object([JsonField("result", Text("ok"))]));
      case ["POST", "/printer/print/start"]:
        final filename = query.get("filename");
        if (filename != null && begin(filename)) {
          sendHttp(link, 200, "OK", object([JsonField("result", Text("ok"))]));
          push();
        } else {
          sendHttp(link,
            404,
            "Not Found",
            object([JsonField("error", object([JsonField("message", Text("file not found"))]))]));
        }
      case ["POST", "/printer/print/pause"]:
        if (state == "printing") state = "paused";
        sendHttp(link, 200, "OK", object([JsonField("result", Text("ok"))]));
        push();
      case ["POST", "/printer/print/resume"]:
        if (state == "paused") state = "printing";
        sendHttp(link, 200, "OK", object([JsonField("result", Text("ok"))]));
        push();
      case ["POST", "/printer/print/cancel"]:
        if (state == "printing" || state == "paused") {
          state = "cancelled";
          extruder = extruder with {target: 0.0};
          bed = bed with {target: 0.0};
        }
        sendHttp(link, 200, "OK", object([JsonField("result", Text("ok"))]));
        push();
      case _:
        if (request.method == "GET" && path.startsWith("/server/files/")) {
          final parts = path.removePrefix("/server/files/").split("/");
          final root = parts.shift();
          final name = [for (part in parts) percentDecode(part)].join("/");
          final content = if (root == "config") configFiles.get(name) else if (root == "gcodes") files.get(name)
            else null;
          if (content == null) {
            sendHttp(link,
              404,
              "Not Found",
              object([JsonField("error", object([JsonField("message", Text("file not found"))]))]));
          }
          else {
            TransportInterop.send(link.transport,
              FakeHttpResponse.encode(200, "OK", "text/csv", Bytes.ofString(content)));
          }
        } else {
          sendHttp(link,
            404,
            "Not Found",
            object([JsonField("error", object([JsonField("message", Text("no such endpoint"))]))]));
        }
    }
  }

  function upgrade(link:Link, request:HttpRequest):Void {
    final key = request.header("Sec-WebSocket-Key");
    if (key == null || request.header("Upgrade") == null) {
      sendHttp(link,
        400,
        "Bad Request",
        object([JsonField("error", object([JsonField("message", Text("not an upgrade"))]))]));
      return;
    }
    TransportInterop.send(link.transport,
      Bytes.ofString("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
      + "Sec-WebSocket-Accept: " + WebSocketFrames.acceptFor(key) + "\r\n\r\n"));
    link.socket = WebSocketReader();
  }

  /** Klipper's restart: the config root's `printer.cfg` is read, and Klippy is back after `startupAnswers` answers of `startup`. */
  function restart():Void {
    restarts++;
    loseKlippy();
    final text = configFiles.get("printer.cfg");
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
    final value = Float.parse(text.trim()).unwrapOr(Float.NaN);
    return Math.isFinite(value) ? value : null;
  }

  /** `configfile.settings` for a config's text: sections and keys lower-cased, numbers and booleans as such, `deviations` applied. */
  function typed(text:String):JsonValue {
    final result = Map<String, Map<String, JsonValue>>();
    var section:Null<Map<String, JsonValue>> = null;
    var sectionName = "";
    for (raw in text.split("\n")) {
      final line = raw.trim();
      if (line == "" || line.startsWith("#") || line.startsWith(";")) continue;
      if (line.startsWith("[")) {
        sectionName = line.removePrefix("[").removeSuffix("]");
        final lower = sectionName.toLowerCase();
        var existing = result.get(lower);
        if (existing == null) {
          existing = Map();
          result.set(lower, existing);
        }
        section = existing;
        continue;
      }
      final colon = line.find(":");
      final equals = line.find("=");
      final at = if (colon == null) equals else if (equals == null) colon else if (colon.isBefore(equals)) colon
        else equals;
      final own = section;
      if (own == null || at == null || at.equals(line.startIndex())) continue;
      final key = line.slice(line.startIndex(), at).trim().toLowerCase();
      var value = line.slice(line.indexAfter(at)).trim();
      final deviation = deviations.get(sectionName + "/" + key);
      if (deviation != null) value = deviation;
      final parsed = number(value);
      var typedValue:JsonValue = Text(value);
      // Klipper parses a ratio list (`gear_ratio: 54:18`) into lists of numbers.
      final ratios = [for (pair in value.split(",")) [for (part in pair.split(":")) number(part.trim())]];
      final isList = value.contains(":")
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
    final sections:Array<JsonField> = [];
    for (name => value in result) {
      final own = value;
      sections.push(JsonField(name,
        Object(JsonObject.of([for (k in own.keys()) JsonField(k, own.get(k))]))));
    }
    return Object(JsonObject.of(sections));
  }

  /** A query value with its %XX escapes undone (UTF-8). */
  static function percentDecode(text:String):String {
    final out = std.bytes.BytesBuffer();
    var index = 0;
    final bytes = Bytes.ofString(text);
    while (index < bytes.length) {
      final code = bytes.get(index);
      if (code == 37 && index + 2 < bytes.length + 0) {
        final decodedByte = (switch Int.parse(bytes.getString(index + 1, 2).trim(), 16) {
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
    final type = request.header("Content-Type");
    final boundaryParts = type?.splitOnce("boundary=");
    if (boundaryParts == null) {
      sendHttp(link,
        400,
        "Bad Request",
        object([JsonField("error", object([JsonField("message", Text("not multipart"))]))]));
      return;
    }
    final boundary = "--" + boundaryParts.after;
    final fields = Map<String, String>();
    var name = "";
    var content = "";
    for (part in request.body.toString().split(boundary)) {
      final split = part.splitOnce("\r\n\r\n");
      if (split == null) continue;
      final head = split.before;
      final value = split.after.removeSuffix("\r\n");
      final nameParts = head.splitOnce('name="');
      if (nameParts == null) continue;
      final nameEnd = nameParts.after.splitOnce('"');
      if (nameEnd == null) continue;
      final field = nameEnd.before;
      final fileParts = head.splitOnce('filename="');
      if (fileParts != null) {
        final fileEnd = fileParts.after.splitOnce('"');
        if (fileEnd != null) name = fileEnd.before;
        content = value;
      } else {
        fields.set(field, value);
      }
    }
    final root = fields.get("root");
    if (name == "" || root == null || (root != "gcodes" && root != "config")) {
      sendHttp(link,
        400,
        "Bad Request",
        object([JsonField("error", object([JsonField("message", Text("no file"))]))]));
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
        JsonField("item", object([JsonField("path", Text(name)), JsonField("root", Text(root))])),
        JsonField("print_queued", Bool(false)),
        JsonField("print_started", Bool(started))
      ]));
    push();
  }
}
