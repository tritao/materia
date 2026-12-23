package processkit.moonraker;


import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import nativekit.ffi.NativeKitTypes;
import haxeon.platform.NativeKitError;
import haxeon.platform.event.EventPump;
import haxeon.http.HttpClient;
import haxeon.http.HttpExchange;
import haxeon.http.HttpRequest;
import nativekit.ffi.NativeKitNetTypes;
import std.async.Outcome;
import processkit.moonraker.HttpResponse;
import processkit.moonraker.MoonrakerError;
import processkit.moonraker.MoonrakerError.MoonrakerErrors;

private class Pending {
  public final request:{method:String, target:String, headers:Map<String, String>, body:Bytes};
  public final complete:HttpResponse->Void;
  public function new(request:{method:String, target:String, headers:Map<String, String>, body:Bytes},
      complete:HttpResponse->Void) {
    this.request = request;
    this.complete = complete;
  }
}

/**
 * A nonblocking Moonraker client over NativeKit's HTTP backend, polled by whoever owns the clock (the application's
 * frame, a test's loop). One request is in flight at a time; the rest wait their
 * turn. A transport failure, a reply that does not come within `timeout` seconds, an error status or a body that is
 * not what the request asked for is the client's `fault`, and ends it: a machine that answers wrongly is to be
 * reconnected to, not argued with.
 */
class MoonrakerClient implements std.Disposable {
  final client:HttpClient;
  final secure:Bool;
  var exchange:Null<HttpExchange> = null;
  var completed:Null<HttpResponse> = null;
  var networkError:Null<MoonrakerError> = null;
  public final host:String;
  public final port:Int;
  public final timeout:Float;
  public var fault(default, null):Null<String> = null;
  public var faultError(default, null):Null<MoonrakerError> = null;
  final queue:Array<Pending> = [];
  var pending:Null<Pending> = null;
  var deadline = 0.0;
  var closed = false;
  /** Application body bytes submitted (wire headers are owned by the HTTP backend). */
  public var sentBytes(default, null) = 0;

  public static function tryCreate(host:String, port:Int, events:EventPump, timeout:Float = 2.0,
      secure:Bool = false):std.Result<MoonrakerClient, MoonrakerError> {
    if (!Math.isFinite(timeout) || timeout <= 0.0) return Err(InvalidConfig("Invalid Moonraker timeout"));
    if (events == null || events.isDisposed())
      return Err(InvalidConfig("Moonraker requires the owner's NativeKit event pump"));
    if (host == null || host.length == 0 || port <= 0 || port > 65535)
      return Err(InvalidConfig("Invalid Moonraker endpoint"));
    return switch HttpClient.create(events, !secure) {
      case Ok(created): Ok(fromHttpClient(host, port, created, timeout, secure));
      case Err(error): Err(Transport('Moonraker HTTP client creation failed: ${error.describe()}'));
    };
  }

  static function fromHttpClient(host:String, port:Int, created:HttpClient, timeout:Float,
      secure:Bool):MoonrakerClient {
    var instance = new MoonrakerClient(host, port, null, timeout, secure, created);
    return instance;
  }

  public function new(host:String, port:Int, events:Null<EventPump>, timeout:Float = 2.0, secure:Bool = false,
      ?existingClient:HttpClient) {
    if (!Math.isFinite(timeout) || timeout <= 0.0) throw "Invalid Moonraker timeout";
    if (host == null || host.length == 0 || port <= 0 || port > 65535) throw "Invalid Moonraker endpoint";
    this.host = host;
    this.port = port;
    this.timeout = timeout;
    this.secure = secure;
    if (existingClient != null) {
      client = existingClient;
    } else {
      if (events == null || events.isDisposed()) throw "Moonraker requires the owner's NativeKit event pump";
      // Moonraker's own endpoint is plain HTTP, which a client has to opt in to.
      client = switch HttpClient.create(events, !secure) {
        case Ok(created): created;
        case Err(error): throw 'Moonraker HTTP client creation failed: ${error.describe()}';
      };
    }
  }

  /** Nothing is in flight or waiting. */
  public function idle():Bool return pending == null && queue.length == 0;

  /** Sends a request with no body when the ones before it have been answered. */
  public function send(method:String, target:String, complete:HttpResponse->Void):Void sendBody(method,
    target,
    null,
    null,
    complete);

  public function trySendBody(method:String,
      target:String,
      contentType:Null<String>,
      body:Null<Bytes>,
      complete:HttpResponse->Void,
      accept:String = "application/json"):std.Result<Bool, MoonrakerError> {
    if (closed || fault != null) return Err(Disconnected);
    if (queue.length >= 64) return Err(QueueFull);
    var headers = new Map<String, String>();
    headers.set("Accept", accept);
    if (contentType != null) headers.set("Content-Type", contentType);
    queue.push(new Pending({
      method: method,
      target: target,
      headers: headers,
      body: body == null ? Bytes.alloc(0) : body
    },
      complete));
    return Ok(true);
  }

  /** Sends a request with a body of `contentType` (none when null) when the ones before it have been answered. */
  public function sendBody(method:String,
      target:String,
      contentType:Null<String>,
      body:Null<Bytes>,
      complete:HttpResponse->Void,
      accept:String = "application/json"):Void {
    switch trySendBody(method, target, contentType, body, complete, accept) {
      case Ok(_):
      case Err(error): throw MoonrakerErrors.format(error);
    }
  }

  /** The reply's JSON as a typed `Result`. */
  public static function tryJson(reply:HttpResponse):std.Result<JsonValue, MoonrakerError> {
    if (reply.status < 200 || reply.status >= 300) return Err(HttpError(reply.status, reply.reason, reply.text()));
    return switch Json.parse(reply.text()) {
      case Ok(value): Ok(value);
      case Err(error): Err(InvalidJson('$error'));
    };
  }

  /** The reply's JSON, or a thrown description of why it is not one (an error status, a body that is not JSON). */
  static function json(reply:HttpResponse):JsonValue return switch tryJson(reply) {
    case Ok(value): value;
    case Err(error): throw MoonrakerErrors.format(error);
  };

  /** The latest status read, whose values an absent field of the next reply keeps. */
  var lastStatus:Null<MoonrakerStatus> = null;

  /** What the machine is doing now. */
  public function status(complete:MoonrakerStatus->Void):Void send("GET", MoonrakerStatus.QUERY, reply -> {
    var read = MoonrakerStatus.parse(json(reply), lastStatus);
    lastStatus = read;
    complete(read);
  });

  /** The server's own information (Klippy's state among it), as Moonraker's `result`. */
  public function serverInfo(complete:Null<JsonObject>->Void):Void send("GET", "/server/info", reply -> {
    var root = json(reply).asObject();
    complete(root == null ? null : root.object("result"));
  });

  /** Puts `content` in the gcodes as `filename`, and starts printing it when `print` is set. Calls back with the stored path. */
  public function upload(filename:String, content:String, print:Bool, complete:String->Void):Void uploadTo("gcodes",
    filename,
    content,
    print,
    complete);

  /** Puts `content` in one of Moonraker's file roots (`gcodes`, `config`) as `filename`. Calls back with the stored path. */
  public function uploadTo(root:String, filename:String, content:String, print:Bool, complete:String->Void):Void {
    var boundary = "----materia" + std.text.Format.hex(std.random.Random.fromEntropy().int(0x7fffffff),
      8).toUpperCase();
    var body = new BytesBuffer();
    function field(name:String,
        value:String):Void body.addString('--$boundary\r\nContent-Disposition: form-data; name="$name"\r\n\r\n$value\r\n');
    field("root", root);
    field("print", print ? "true" : "false");
    body.addString('--$boundary\r\nContent-Disposition: form-data; name="file"; filename="$filename"\r\n'
      + 'Content-Type: application/octet-stream\r\n\r\n');
    body.addString(content);
    body.addString('\r\n--$boundary--\r\n');
    sendBody("POST",
      "/server/files/upload", 'multipart/form-data; boundary=$boundary', body.getBytes(), reply -> {
        var parsed = json(reply).asObject();
        var item = parsed == null ? null : parsed.object("item");
        var path = item == null ? null : item.string("path");
        complete(path == null ? filename : path);
      });
  }

  /** A query value with every byte outside the unreserved set as %XX (the name is UTF-8). */
  static function percentEncode(text:String):String {
    var bytes = Bytes.ofString(text), out = new StringBuilder();
    for (index in 0...bytes.length) {
      var code = bytes.get(index);
      var plain = (code >= 48 && code <= 57) || (code >= 65
        && code <= 90) || (code >= 97 && code <= 122) || code == 45 || code == 46 || code == 95 || code == 126;
      if (plain) out.appendChar(code);
      else out.append("%" + std.text.Format.hex(code, 2).toUpperCase());
    }
    return out.toString();
  }

  /** Read an explicitly published artifact. Klipper's /tmp is not a Moonraker file root. */
  public function downloadFile(root:String, path:String, complete:String->Void):Void {
    if (root != "config" && root != "gcodes") throw "Download requires an explicit config or gcodes root";
    if (path == null || path.length == 0) throw "Download needs a relative file path";
    var segments = path.split("/");
    for (segment in segments) if (segment.length == 0 || segment == "."
      || segment == ".." || segment.indexOf("\\") >= 0) throw "Download path must stay within its named file root";
    sendBody("GET", "/server/files/" + root + "/" + [for (segment in segments) percentEncode(segment)].join("/"),
      null, null, reply -> {
        if (reply.status < 200
          || reply.status >= 300) throw 'Moonraker artifact download failed: ${reply.status} ${reply.reason}';
        complete(reply.text());
      }, "*/*");
  }

  /** Runs G-code or a Klipper command on the machine. */
  public function script(gcode:String,
      complete:Void->Void):Void send("POST", "/printer/gcode/script?script=" + percentEncode(gcode), reply -> {
        json(reply);
        complete();
      });

  /**
    Restarts the firmware so it reads its configuration again. Moonraker's own endpoint, not `FIRMWARE_RESTART` as a
    script: Klippy goes away while the script runs, so the script's request ends in an error even when the restart works.
  **/
  public function firmwareRestart(complete:Void->Void):Void send("POST",
    "/printer/firmware_restart", reply -> {
      json(reply);
      complete();
    });

  /** The configuration Klipper is running: `settings` (section to key to value, as it parsed them) and its `warnings`. */
  public function runningConfig(complete:{settings:Null<JsonObject>, warnings:Array<JsonValue>}->Void):Void send("GET",
    "/printer/objects/query?configfile=settings,warnings", reply -> {
      var root = json(reply).asObject();
      var result = root == null ? null : root.object("result");
      var status = result == null ? null : result.object("status");
      var file = status == null ? null : status.object("configfile");
      if (file == null) throw "Moonraker reply has no configfile";
      var warnings = file.array("warnings");
      complete({settings: file.object("settings"), warnings: warnings == null ? [] : warnings});
    });

  /** Starts printing a file already in the gcodes. */
  public function start(filename:String, complete:Void->Void):Void send("POST",
    "/printer/print/start?filename=" + percentEncode(filename), reply -> {
      json(reply);
      complete();
    });

  public function pause(complete:Void->Void):Void send("POST", "/printer/print/pause", reply -> {
    json(reply);
    complete();
  });

  public function resume(complete:Void->Void):Void send("POST", "/printer/print/resume", reply -> {
    json(reply);
    complete();
  });

  public function cancel(complete:Void->Void):Void send("POST", "/printer/print/cancel", reply -> {
    json(reply);
    complete();
  });

  public function close():Void {
    if (closed) return;
    closed = true;
    queue.splice(0, queue.length);
    pending = null;
    completed = null;
    var running = exchange;
    exchange = null;
    if (running != null) running.cancel();
    client.dispose();
  }

  public function dispose():Void {
    close();
  }

  function fail(error:MoonrakerError):std.Result<Bool, MoonrakerError> {
    faultError = error;
    fault = MoonrakerErrors.format(error);
    try close() catch (_:Exception) {}
    return Err(error);
  }

  /** Moves the conversation on and returns `Err` when the client faults. */
  public function tryPoll(now:Float):std.Result<Bool, MoonrakerError> {
    var existing = faultError;
    if (existing != null) return Err(existing);
    if (closed) return Err(Disconnected);
    try {
      var netError = networkError;
      if (netError != null) return fail(netError);
      var reply = completed;
      if (reply != null) {
        completed = null;
        var request = pending;
        if (request == null) return fail(Protocol("Unexpected Moonraker reply"));
        pending = null;
        request.complete(reply);
        if (closed) return Ok(true);
      }
      if (pending != null && now >= deadline) return fail(Timeout);
      if (pending == null && queue.length > 0) {
        var next = queue.shift();
        if (next != null) {
          pending = next;
          deadline = now + timeout;
          var method = switch next.request.method {
            case "GET": HttpMethod.Get;
            case "POST": HttpMethod.Post;
            case "PUT": HttpMethod.Put;
            case "PATCH": HttpMethod.Patch;
            case "DELETE": HttpMethod.Delete;
            case "HEAD": HttpMethod.Head;
            case "OPTIONS": HttpMethod.Options;
            case "TRACE": HttpMethod.Trace;
            case "CONNECT": HttpMethod.Connect;
            case _: return fail(Protocol("Unsupported Moonraker HTTP method"));
          };
          var authority = (host.indexOf(":") >= 0 ? "[" + host + "]" : host) + ":" + port;
          var request = new HttpRequest(method, (secure ? "https://" : "http://") + authority + next.request.target);
          for (name => value in next.request.headers) request.header(name, value);
          request.body = next.request.body;
          request.timeoutSeconds = timeout;
          request.maxResponseBytes = 64 * 1024 * 1024;
          var sent = client.send(request);
          exchange = sent;
          sent.complete.onComplete(outcome -> {
            if (closed || exchange != sent) return;
            exchange = null;
            switch outcome {
              case Success(Ok(response)):
                var headers = new Map<String, String>();
                for (header in response.headers) headers.set(header.name, header.value);
                completed = new HttpResponse(response.statusCode, "", headers, response.body);
              case Success(Err(Network(TimedOut))):
                networkError = Timeout;
              case Success(Err(error)):
                networkError = Transport('Moonraker HTTP transport failed: ${error.describe()}');
              case Cancelled | Stopped:
                networkError = Transport("Moonraker request was cancelled");
            }
          });
          sentBytes += next.request.body.length;
        }
      }
      return Ok(true);
    } catch (error:Exception) {
      return fail(Protocol(error.message));
    }
  }

  /** Moves the conversation on: reads what has arrived, answers the request in flight and sends the next. */
  public function poll(now:Float):Void {
    switch tryPoll(now) {
      case Ok(_):
      case Err(_):
    }
  }
}
