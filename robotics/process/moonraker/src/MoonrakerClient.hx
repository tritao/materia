package materia.process.moonraker;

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
import materia.process.moonraker.MoonrakerError;
import materia.process.moonraker.MoonrakerError.MoonrakerErrors;

/** Which requests wait for each other: those of one lane go out one at a time, in order; the lanes run side by side. */
enum MoonrakerLane {
  /** Short questions. One that gets no answer means that the machine cannot be reached. */
  Query;
  /** Orders that Moonraker answers only when the machine has carried them out, which a slow macro can delay. */
  Action;
  /** Files, whose time depends on their size. */
  Transfer;
  /** What must not wait behind an order or a file: cancelling a print. */
  Urgent;
}

/** What Moonraker did with an uploaded file. */
typedef MoonrakerUpload = {path:String, printStarted:Bool};

/** Optional payload, headers, error callback and lane for a Moonraker HTTP request. */
typedef MoonrakerRequestOptions = {
  ?contentType:String,
  ?body:Bytes,
  ?accept:String,
  ?failed:(MoonrakerError) -> Void,
  ?lane:MoonrakerLane
}

/** Internal initialization parameters for a queued `MoonrakerRequest`. */
typedef MoonrakerRequestInit = {
  lane:MoonrakerLane,
  method:String,
  target:String,
  headers:Map<String, String>,
  body:Bytes,
  timeout:Float,
  complete:(HttpResponse) -> Void,
  ?failed:(MoonrakerError) -> Void
}

/** One request, from when it is queued until it is answered, fails or is aborted. */
class MoonrakerRequest {
  public final lane:MoonrakerLane;
  internal final method:String;
  internal final target:String;
  internal final headers:Map<String, String>;
  internal final body:Bytes;
  /** Bytes of the body, and how many of them have gone out. */
  public final bodyBytes:Int;
  public private(set) var uploadedBytes = 0;
  /** Seconds it may take once it is sent. */
  public final timeout:Float;
  internal final complete:(HttpResponse) -> Void;
  internal final failed:Null<(MoonrakerError) -> Void>;
  internal var exchange:Null<HttpExchange> = null;
  internal var reply:Null<HttpResponse> = null;
  internal var failure:Null<MoonrakerError> = null;
  internal var deadline = 0.0;

  internal function new(init:MoonrakerRequestInit) {
    lane = init.lane;
    method = init.method;
    target = init.target;
    headers = init.headers;
    body = init.body;
    bodyBytes = init.body.length;
    timeout = init.timeout;
    complete = init.complete;
    failed = init.failed;
  }

  internal function setUploadedBytes(bytes:Int):Void uploadedBytes = bytes;

  /** The part of the body that has gone out, 0 to 1. */
  public function progress():Float return bodyBytes == 0 ? 0.0 : Math.min(1.0, uploadedBytes / bodyBytes);
}

/**
 * A nonblocking Moonraker client over NativeKit's HTTP backend, polled by whoever owns the clock (the application's
 * frame, a test's loop). Requests wait their turn within their `MoonrakerLane`.
 *
 * A request that fails is not a lost connection. An error status, a body that is not what the request asked for, and an
 * order or a file that is not answered in time are given to that request's `failed` (and kept in `lastFailure`), and the
 * client goes on. Only a question that cannot be delivered or is not answered within `timeout` seconds is the client's
 * `fault`, and ends it: the machine is not there, and everything outstanding fails with it.
 */
class MoonrakerClient implements std.Disposable {
  final client:HttpClient;
  /** Seconds a question may take. */
  public final timeout:Float;
  /** Seconds an order may take: Moonraker answers when the macro behind it has finished. */
  public var actionTimeout = 120.0;
  /** The latest failure of a request that did not end the client. */
  public private(set) var lastFailure:Null<MoonrakerError> = null;
  public private(set) var fault:Null<String> = null;
  public private(set) var faultError:Null<MoonrakerError> = null;
  final queue:Array<MoonrakerRequest> = [];
  final running:Array<MoonrakerRequest> = [];
  var closed = false;
  /** Application body bytes submitted (wire headers are owned by the HTTP backend). */
  public private(set) var sentBytes = 0;

  public static function tryCreate(host:String, port:Int, events:EventPump, timeout:Float = 2.0,
      secure:Bool = false):std.Result<MoonrakerClient, MoonrakerError> {
    if (!Math.isFinite(timeout) || timeout <= 0.0) return Err(InvalidConfig("Invalid Moonraker timeout"));
    if (events == null || events.isDisposed())
      return Err(InvalidConfig("Moonraker requires the owner's NativeKit event pump"));
    if (host == null || host == "" || port <= 0 || port > 65535)
      return Err(InvalidConfig("Invalid Moonraker endpoint"));
    return switch HttpClient.create(events, !secure) {
      case Ok(created): Ok(fromHttpClient(host, port, created, timeout, secure));
      case Err(error): Err(Transport('Moonraker HTTP client creation failed: ${error.describe()}'));
    };
  }

  static function fromHttpClient(host:String, port:Int, created:HttpClient, timeout:Float,
      secure:Bool):MoonrakerClient {
    final instance = MoonrakerClient(host, port, null, timeout, secure, created);
    return instance;
  }

  public function new(public final host:String, public final port:Int, events:Null<EventPump>, timeout:Float = 2.0,
      final secure:Bool = false,
      ?existingClient:HttpClient) {
    if (!Math.isFinite(timeout) || timeout <= 0.0) throw "Invalid Moonraker timeout";
    if (host == null || host == "" || port <= 0 || port > 65535) throw "Invalid Moonraker endpoint";
    this.timeout = timeout;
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
  public function idle():Bool return running.length == 0 && queue.length == 0;

  /**
   * Seconds a file of `bytes` may take: a minute for the machine to store and scan it, and the time it needs at
   * 50 kB/s, which is a poor wireless link.
   */
  public static function transferTimeout(bytes:Int):Float return 60.0 + bytes / 50000.0;

  /** Sends a request with no body when its lane is free. */
  public function send(method:String,
      target:String,
      complete:(HttpResponse) -> Void,
      ?failed:(MoonrakerError) -> Void,
      ?lane:MoonrakerLane):MoonrakerRequest return sendBody(method, target, complete, {
        failed: failed,
        lane: lane
      });

  /** Sends a request with an optional body and headers when its lane (`Query` unless given) is free. */
  public function trySendBody(method:String,
      target:String,
      complete:(HttpResponse) -> Void,
      ?options:MoonrakerRequestOptions):std.Result<MoonrakerRequest, MoonrakerError> {
    if (closed || fault != null) return Err(Disconnected);
    final chosen:MoonrakerLane = options?.lane ?? MoonrakerLane.Query;
    if (queue.length >= 64 && chosen != MoonrakerLane.Urgent) return Err(QueueFull);
    final headers = Map<String, String>();
    headers.set("Accept", options?.accept ?? "application/json");
    final contentType = options?.contentType;
    if (contentType != null) headers.set("Content-Type", contentType);
    final content = options?.body ?? Bytes.alloc(0);
    final allowed = switch chosen {
      case Query: timeout;
      case Action, Urgent: actionTimeout;
      case Transfer: transferTimeout(content.length);
    };
    final request = MoonrakerRequest({
      lane: chosen,
      method: method,
      target: target,
      headers: headers,
      body: content,
      timeout: allowed,
      complete: complete,
      failed: options?.failed
    });
    queue.push(request);
    return Ok(request);
  }

  /** As `trySendBody`, throwing why the request cannot be queued. */
  public function sendBody(method:String,
      target:String,
      complete:(HttpResponse) -> Void,
      ?options:MoonrakerRequestOptions):MoonrakerRequest return switch trySendBody(method, target, complete, options) {
        case Ok(request): request;
        case Err(error): throw MoonrakerErrors.format(error);
      };

  /** Drops a request that has not been answered, without calling it back. False when it had already ended. */
  public function abort(request:MoonrakerRequest):Bool {
    if (queue.remove(request)) return true;
    if (!running.remove(request)) return false;
    stop(request);
    return true;
  }

  static function stop(request:MoonrakerRequest):Void {
    final exchange = request.exchange;
    request.exchange = null;
    exchange?.cancel();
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
  public function status(complete:(MoonrakerStatus) -> Void,
      ?failed:(MoonrakerError) -> Void):Void send("GET", MoonrakerStatus.QUERY, reply -> {
        final read = MoonrakerStatus.parse(json(reply), lastStatus);
        lastStatus = read;
        complete(read);
      }, failed);

  /** The server's own information (Klippy's state among it), as Moonraker's `result`. */
  public function serverInfo(complete:(Null<JsonObject>) -> Void,
      ?failed:(MoonrakerError) -> Void):Void send("GET", "/server/info", reply -> {
        final root = json(reply).asObject();
        complete(root?.object("result"));
      }, failed);

  /** Puts `content` in the gcodes as `filename`, and starts printing it when `print` is set. */
  public function upload(filename:String,
      content:String,
      print:Bool,
      complete:(MoonrakerUpload) -> Void,
      ?failed:(MoonrakerError) -> Void):MoonrakerRequest return uploadTo("gcodes", filename, Bytes.ofString(content),
    print,
    complete, failed);

  /** Puts `content` in one of Moonraker's file roots (`gcodes`, `config`) as `filename`. */
  public function uploadTo(root:String,
      filename:String,
      content:Bytes,
      print:Bool,
      complete:(MoonrakerUpload) -> Void,
      ?failed:(MoonrakerError) -> Void):MoonrakerRequest {
    if (filename == "" || filename.contains('"') || filename.contains("\r")
      || filename.contains("\n")) {
      throw 'The file name "$filename" cannot be sent to the printer';
    }
    final boundary = "----materia" + std.text.Format.hex(std.random.Random.fromEntropy().int(0x7fffffff),
      8).toUpperCase();
    final body = BytesBuffer();
    function field(name:String,
        value:String):Void body.addString('--$boundary\r\nContent-Disposition: form-data; name="$name"\r\n\r\n$value\r\n');
    field("root", root);
    field("print", print ? "true" : "false");
    body.addString('--$boundary\r\nContent-Disposition: form-data; name="file"; filename="$filename"\r\n'
      + 'Content-Type: application/octet-stream\r\n\r\n');
    body.add(content);
    body.addString('\r\n--$boundary--\r\n');
    return sendBody("POST", "/server/files/upload", reply -> {
      final parsed = json(reply).asObject();
      final item = parsed?.object("item");
      final path = item?.string("path");
      final started = parsed?.field("print_started");
      complete({
        path: path ?? filename,
        printStarted: started?.match(JsonValue.Bool(true)) ?? print
      });
    }, {
      contentType: 'multipart/form-data; boundary=$boundary',
      body: body.getBytes(),
      accept: "application/json",
      failed: failed,
      lane: MoonrakerLane.Transfer
    });
  }

  /** A query value with every byte outside the unreserved set as %XX (the name is UTF-8). */
  static function percentEncode(text:String):String {
    final bytes = Bytes.ofString(text);
    final out = StringBuilder();
    for (index in 0...bytes.length) {
      final code = bytes.get(index);
      final plain = (code >= 48 && code <= 57) || (code >= 65
        && code <= 90) || (code >= 97 && code <= 122) || code == 45 || code == 46 || code == 95 || code == 126;
      if (plain) out.appendChar(code);
      else out.append("%" + std.text.Format.hex(code, 2).toUpperCase());
    }
    return out.toString();
  }

  /** Read an explicitly published artifact. Klipper's /tmp is not a Moonraker file root. */
  public function downloadFile(root:String,
      path:String,
      complete:(String) -> Void,
      ?failed:(MoonrakerError) -> Void):Void downloadBytes(root, path, bytes -> complete(bytes.toString()), failed);

  /** As `downloadFile`, with the file's bytes as they are. A file that is not there fails with status 404. */
  public function downloadBytes(root:String,
      path:String,
      complete:(Bytes) -> Void,
      ?failed:(MoonrakerError) -> Void):Void {
    if (root != "config" && root != "gcodes") throw "Download requires an explicit config or gcodes root";
    if (path == null || path == "") throw "Download needs a relative file path";
    final segments = path.split("/");
    for (segment in segments) {
      if (segment == "" || segment == "."
        || segment == ".." || segment.contains("\\")) {
        throw "Download path must stay within its named file root";
      }
    }
    sendBody("GET", "/server/files/" + root + "/" + [for (segment in segments) percentEncode(segment)].join("/"),
      reply -> complete(reply.body), {
        accept: "*/*",
        failed: failed,
        lane: MoonrakerLane.Transfer
      });
  }

  /** An order that answers with nothing worth reading. */
  function order(target:String,
      complete:() -> Void,
      failed:Null<(MoonrakerError) -> Void>,
      lane:MoonrakerLane):Void send("POST", target, reply -> {
        json(reply);
        complete();
      }, failed, lane);

  /** Runs G-code or a Klipper command on the machine. */
  public function script(gcode:String,
      complete:() -> Void,
      ?failed:(MoonrakerError) -> Void):Void order("/printer/gcode/script?script=" + percentEncode(gcode), complete,
    failed,
    MoonrakerLane.Action);

  /**
    Restarts the firmware so it reads its configuration again. Moonraker's own endpoint, not `FIRMWARE_RESTART` as a
    script: Klippy goes away while the script runs, so the script's request ends in an error even when the restart works.
   **/
  public function firmwareRestart(complete:() -> Void,
      ?failed:(MoonrakerError) -> Void):Void order("/printer/firmware_restart", complete, failed, MoonrakerLane.Action);

  /** The configuration Klipper is running: `settings` (section to key to value, as it parsed them) and its `warnings`. */
  public function runningConfig(complete:{settings:Null<JsonObject>, warnings:Array<JsonValue>}->Void,
      ?failed:(MoonrakerError) -> Void):Void send("GET",
    "/printer/objects/query?configfile=settings,warnings", reply -> {
      final root = json(reply).asObject();
      final result = root?.object("result");
      final status = result?.object("status");
      final file = status?.object("configfile");
      if (file == null) throw "Moonraker reply has no configfile";
      final warnings = file.array("warnings");
      complete({settings: file.object("settings"), warnings: warnings ?? []});
    }, failed);

  /** Starts printing a file already in the gcodes. */
  public function start(filename:String,
      complete:() -> Void,
      ?failed:(MoonrakerError) -> Void):Void order("/printer/print/start?filename=" + percentEncode(filename), complete,
    failed, MoonrakerLane.Action);

  public function pause(complete:() -> Void,
      ?failed:(MoonrakerError) -> Void):Void order("/printer/print/pause", complete, failed, MoonrakerLane.Action);

  public function resume(complete:() -> Void,
      ?failed:(MoonrakerError) -> Void):Void order("/printer/print/resume", complete, failed, MoonrakerLane.Action);

  /** Cancels the print. It waits for no upload and no other order. */
  public function cancel(complete:() -> Void,
      ?failed:(MoonrakerError) -> Void):Void order("/printer/print/cancel", complete, failed, MoonrakerLane.Urgent);

  /** Ends the client. What was outstanding is dropped without being called back. */
  public function close():Void {
    if (closed) return;
    closed = true;
    queue.splice(0, queue.length);
    for (request in running.splice(0, running.length)) stop(request);
    client.dispose();
  }

  public function dispose():Void {
    close();
  }

  function fail(error:MoonrakerError):std.Result<Bool, MoonrakerError> {
    final outstanding = running.concat(queue);
    faultError = error;
    fault = MoonrakerErrors.format(error);
    try close() catch (_:Exception) {
      // Already tearing down after a link failure; a close error cannot change the outcome.
    }
    for (request in outstanding) {
      final failed = request.failed;
      if (failed != null) {
        try failed(error) catch (_:Exception) {
          // One callback failing must not prevent the remaining queued requests from failing.
        }
      }
    }
    return Err(error);
  }

  /** Ends one request with why it failed; the client goes on. */
  function reject(request:MoonrakerRequest, error:MoonrakerError):Void {
    lastFailure = error;
    final failed = request.failed;
    if (failed != null) failed(error);
  }

  /** Gives a request its reply or its failure, if either has come by `now`. */
  function settle(request:MoonrakerRequest, now:Float):Void {
    final reply = request.reply;
    var failure = request.failure;
    if (reply == null && failure == null) {
      if (now < request.deadline) return;
      failure = Timeout;
    }
    if (failure != null && request.lane == MoonrakerLane.Query) {
      _ = fail(failure);
      return;
    }
    running.remove(request);
    stop(request);
    if (failure != null) {
      reject(request, failure);
      return;
    }
    if (reply == null) return;
    if (reply.status < 200 || reply.status >= 300) {
      reject(request, HttpError(reply.status, reply.reason, reply.text()));
      return;
    }
    var problem:Null<MoonrakerError> = null;
    try request.complete(reply) catch (error:Exception) problem = Protocol(error.message);
    if (problem != null && !closed) reject(request, problem);
  }

  function busy(lane:MoonrakerLane):Bool {
    for (request in running) {
      if (request.lane == lane) return true;
    }
    return false;
  }

  function dispatch(next:MoonrakerRequest, now:Float):Void {
    final method = switch next.method {
      case "GET": HttpMethod.Get;
      case "POST": HttpMethod.Post;
      case "PUT": HttpMethod.Put;
      case "PATCH": HttpMethod.Patch;
      case "DELETE": HttpMethod.Delete;
      case "HEAD": HttpMethod.Head;
      case "OPTIONS": HttpMethod.Options;
      case "TRACE": HttpMethod.Trace;
      case "CONNECT": HttpMethod.Connect;
      case _: throw "Unsupported Moonraker HTTP method";
    };
    next.deadline = now + next.timeout;
    running.push(next);
    final authority = (host.contains(":") ? "[" + host + "]" : host) + ":" + port;
    final request = HttpRequest(method, (secure ? "https://" : "http://") + authority + next.target);
    for (name => value in next.headers) request.header(name, value);
    request.body = next.body;
    request.timeoutSeconds = next.timeout;
    request.maxResponseBytes = 64 * 1024 * 1024;
    final sent = client.exchange(request);
    next.exchange = sent;
    sent.onProgress(progress -> next.setUploadedBytes(progress.uploaded.toInt()));
    sent.complete.onComplete(outcome -> {
      if (closed || next.exchange != sent) return;
      next.exchange = null;
      switch outcome {
        case Success(Ok(response)):
          final headers = Map<String, String>();
          for (header in response.headers) headers.set(header.name, header.value);
          next.reply = HttpResponse(response.statusCode, "", headers, response.body);
        case Success(Err(Network(TimedOut))):
          next.failure = Timeout;
        case Success(Err(error)):
          next.failure = Transport('Moonraker HTTP transport failed: ${error.describe()}');
        case Failed(error):
          next.failure = Transport('Moonraker HTTP transport failed: ${error.message}');
        case Cancelled | Stopped:
          next.failure = Transport("Moonraker request was cancelled");
      }
    });
    sentBytes += next.bodyBytes;
  }

  /** Moves the conversation on and returns `Err` when the client faults. */
  public function tryPoll(now:Float):std.Result<Bool, MoonrakerError> {
    final existing = faultError;
    if (existing != null) return Err(existing);
    if (closed) return Err(Disconnected);
    try {
      // A callback may close the client, or abort or queue other requests.
      for (request in running.copy()) {
        if (running.contains(request)) settle(request, now);
        if (closed) break;
      }
      for (request in queue.copy()) {
        if (closed) break;
        if (busy(request.lane)) continue;
        queue.remove(request);
        dispatch(request, now);
      }
    } catch (error:Exception) {
      return fail(Protocol(error.message));
    }
    final ended = faultError;
    return ended == null ? Ok(true) : Err(ended);
  }

  /** Moves the conversation on: gives requests what has arrived for them and sends those whose lane is free. */
  public function poll(now:Float):Void {
    switch tryPoll(now) {
      case Ok(_):
      case Err(_):
    }
  }
}
