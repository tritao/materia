import haxeon.platform.app.Runtime;
import materia.process.moonraker.ConfigInstaller;
import materia.process.moonraker.ConfigReadback;
import materia.process.moonraker.MoonrakerClient;
import materia.process.moonraker.MoonrakerError;
import materia.process.moonraker.MoonrakerError.MoonrakerErrors;
import materia.process.moonraker.MoonrakerSocket;
import materia.process.moonraker.MoonrakerStatus;
import materia.process.testing.FakeMoonrakerServer;
import materia.process.testing.HttpFrames;
import materia.process.testing.ResonanceFixture;
import materia.process.testing.Sha1;
import materia.process.testing.WebSocketFrames;
import nativekit.ffi.NativeKitTypes;
import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

/**
 * The Moonraker client against a fake server on a real socket: the HTTP and WebSocket framing, the status it reads
 * (where the nozzle is, not where the queued moves end), an upload that starts a print, the print commands, the
 * subscription that pushes the machine's state as it changes, a printer.cfg installed and read back, and a server that
 * goes quiet.
 */
class MoonrakerTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  public static function main():Void {
    ResonanceTests.run();
    framing();
    webSocketFraming();
    status();
    readback();
    conversation();
    println('Moonraker tests passed ($assertions assertions)');
  }

  static function framing():Void {
    // A response split anywhere is one response; two in one read are two.
    final firstResponse = 'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\n\r\n{"ok":true}';
    final text = firstResponse + 'HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n';
    final bytes = Bytes.ofString(text);
    final firstEnd = firstResponse.byteLength();
    for (cut in [1, 17, 60, firstEnd - 1, firstEnd, firstEnd + 1, bytes.length - 1]) {
      final stream = HttpFrameStream();
      stream.feed(bytes.sub(0, cut));
      var first = stream.nextResponse();
      if (cut < firstEnd) check(first == null, 'a response cut at $cut is not yet one');
      stream.feed(bytes.sub(cut, bytes.length - cut));
      if (first == null) first = stream.nextResponse();
      check(first != null
        && first.status == 200 && first.text() == '{"ok":true}' && first.header("content-type") == "application/json",
        'a response cut at $cut comes whole');
      final second = stream.nextResponse();
      check(second != null && second.status == 404 && second.body.length == 0 && stream.pending() == 0,
        'and the next follows ($cut)');
    }
    // Requests: the body follows Content-Length, and a POST with no body says so.
    final request = HttpRequest("POST",
      "/printer/print/pause", Map<String, String>(), Bytes.alloc(0)).encode("host:7125");
    final read = HttpFrameStream();
    read.feed(request);
    final parsed = read.nextRequest();
    check(parsed != null && parsed.method == "POST" && parsed.target == "/printer/print/pause"
      && parsed.header("Content-Length") == "0" && parsed.header("host") == "host:7125",
      "a request reads back as it was written");
    // What it cannot do, it refuses.
    final chunked = HttpFrameStream();
    chunked.feed(Bytes.ofString("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"));
    var refused = false;
    try chunked.nextResponse() catch (_:Exception) refused = true;
    check(refused, "chunked transfer coding is refused");
    final huge = HttpFrameStream();
    huge.feed(Bytes.ofString("HTTP/1.1 200 OK\r\nContent-Length: 999999999999\r\n\r\n"));
    refused = false;
    try huge.nextResponse() catch (_:Exception) refused = true;
    check(refused, "a length beyond the limit is refused");
    final garbled = HttpFrameStream();
    garbled.feed(Bytes.ofString("NOT HTTP\r\n\r\n"));
    refused = false;
    try garbled.nextResponse() catch (_:Exception) refused = true;
    check(refused, "a status line that is not HTTP is refused");
  }

  static function hex(bytes:Bytes):String {
    final digits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"];
    final out = StringBuilder();
    for (index in 0...bytes.length) {
      out.append(digits[bytes.get(index) >> 4]);
      out.append(digits[bytes.get(index) & 15]);
    }
    return out.toString();
  }

  static function fromHex(text:String):Bytes {
    final raw = Bytes.ofString(text);
    final out = Bytes.alloc(raw.length >> 1);
    for (index in 0...out.length) {
      final parsed = (switch Int.parse(raw.getString(index * 2, 2).trim(), 16) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null) throw 'Invalid hex byte in "$text"';
      out.set(index, parsed);
    }
    return out;
  }

  static function same(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (index in 0...a.length) {
      if (a.get(index) != b.get(index)) return false;
    }
    return true;
  }

  static function webSocketFraming():Void {
    // SHA-1: the standard's own vectors, and a message of several blocks.
    check(hex(Sha1.encode(Bytes.ofString("abc"))) == "a9993e364706816aba3e25717850c26c9cd0d89d", "SHA-1 of abc");
    check(hex(Sha1.encode(Bytes.ofString(""))) == "da39a3ee5e6b4b0d3255bfef95601890afd80709", "SHA-1 of nothing");
    check(hex(Sha1.encode(Bytes.ofString("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")))
      == "84983e441c3bd26ebaae4aa1f95129e5e54670f1",
      "SHA-1 of a message that needs a second block for its length");
    check(hex(Sha1.encode(Bytes.ofString([for (_ in 0...1000) "a"].join(""))))
      == "291e9a6c66994949b57ba5e650361e98fc36b1ba",
      "SHA-1 of a thousand a's");
    // The handshake's example from RFC 6455.
    check(WebSocketFrames.acceptFor("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=",
      "the accept answer for the RFC's key");
    check(WebSocketFrames.newKey() != WebSocketFrames.newKey(), "each handshake has its own key");
    // The RFC's frames: unmasked and masked "Hello", fragmented "Hello", a ping, 16- and 64-bit lengths.
    final reader = WebSocketReader();
    reader.feed(fromHex("810548656c6c6f"));
    var hello = reader.next();
    check(hello != null && hello.opcode == WebSocketMessage.TEXT && hello.text() == "Hello", "an unmasked text frame");
    reader.feed(fromHex("818537fa213d7f9f4d5158"));
    hello = reader.next();
    check(hello != null && hello.text() == "Hello", "a masked text frame");
    final mask = fromHex("37fa213d");
    check(hex(WebSocketFrames.encode(WebSocketMessage.TEXT, Bytes.ofString("Hello"), mask)) == "818537fa213d7f9f4d5158",
      "a masked frame is written as the RFC has it");
    check(hex(WebSocketFrames.encode(WebSocketMessage.TEXT, Bytes.ofString("Hello"))) == "810548656c6c6f",
      "and an unmasked one");
    reader.feed(fromHex("010348656c"));
    check(reader.next() == null, "half a fragmented message is not one");
    reader.feed(fromHex("8002"));
    check(reader.next() == null, "a continuation cut short is not one");
    reader.feed(fromHex("6c6f"));
    hello = reader.next();
    check(hello != null && hello.text() == "Hello", "fragments join");
    reader.feed(fromHex("890548656c6c6f"));
    final ping = reader.next();
    check(ping != null && ping.opcode == WebSocketMessage.PING && ping.text() == "Hello", "a ping");
    for (size in [125, 126, 300, 65535, 65536, 70000]) {
      final payload = Bytes.alloc(size);
      for (index in 0...size) payload.set(index, (index * 7) & 0xFF);
      final wire = WebSocketFrames.encode(WebSocketMessage.BINARY, payload, fromHex("01020304"));
      final each = WebSocketReader();
      // Fed a byte at a time at the start and then whole: any split is one message.
      each.feed(wire.sub(0, 3));
      check(each.next() == null, 'a frame of $size bytes cut at its header is not yet one');
      each.feed(wire.sub(3, wire.length - 3));
      final message = each.next();
      check(message != null && message.opcode == WebSocketMessage.BINARY && same(message.payload, payload),
        'a frame of $size bytes round trips');
    }
    // What it refuses.
    var refused = false;
    final reserved = WebSocketReader();
    reserved.feed(fromHex("c10548656c6c6f"));
    try reserved.next() catch (_:Exception) refused = true;
    check(refused, "a reserved bit is refused");
    refused = false;
    final orphan = WebSocketReader();
    orphan.feed(fromHex("800148"));
    try orphan.next() catch (_:Exception) refused = true;
    check(refused, "a continuation with nothing to continue is refused");
    refused = false;
    final huge = WebSocketReader();
    huge.feed(fromHex("827f0000000100000000"));
    try huge.next() catch (_:Exception) refused = true;
    check(refused, "a frame beyond the limit is refused");
  }

  static function status():Void {
    final reply =
      Json.parse('{"result":{"status":{"motion_report":{"live_position":[10.5,20,0.3,4.25],"live_velocity":42.5,"live_extruder_velocity":1.5},'
      + '"toolhead":{"position":[14.5,20,0.3,4.75]},"extruder":{"temperature":209.8,"target":210},'
      + '"heater_bed":{"temperature":59.5,"target":60},"print_stats":{"state":"printing","filename":"tab.gcode","message":""},'
      + '"virtual_sdcard":{"progress":0.42}}}}').unwrap();
    final status = MoonrakerStatus.parse(reply);
    check(status.state == "printing" && status.filename == "tab.gcode" && status.progress == 0.42,
      "state, file and progress");
    check(status.position.join(",") == "10.5,20,0.3,4.25" && status.velocity == 42.5 && status.extruderVelocity == 1.5,
      "the position is the motion report's live one, with its speeds");
    check(status.queuedPosition.join(",") == "14.5,20,0.3,4.75", "and the toolhead's queued position is kept apart");
    check(status.extruder.temperature == 209.8
      && status.extruder.target == 210 && status.bed.temperature == 59.5 && status.bed.target == 60,
      "heaters");
    check(MoonrakerStatus.QUERY.contains("motion_report=live_position,live_velocity,live_extruder_velocity"),
      "the query asks for the live position");
    final rawFields = MoonrakerStatus.subscription().array("motion_report");
    final fields:Array<String> = [];
    if (rawFields != null) {
      for (f in rawFields) {
        final name = f.asText();
        if (name != null) fields.push(name);
      }
    }
    check(fields.contains("live_position"), "and so does the subscription");
    final sparse =
      MoonrakerStatus.parse(Json.parse('{"result":{"status":{"print_stats":{"state":"standby"}}}}').unwrap());
    check(sparse.state == "standby" && sparse.position.join(",") == "0,0,0,0" && sparse.bed.target == 0.0,
      "what the machine leaves out reads as zero");
    final kept = MoonrakerStatus.parse(Json.parse('{"result":{"status":{"print_stats":{"state":"paused"}}}}').unwrap(),
      status);
    check(kept.state == "paused" && kept.position.join(",") == "10.5,20,0.3,4.25"
      && kept.bed.target == 60 && kept.progress == 0.42 && kept.filename == "tab.gcode",
      "what a later reply leaves out keeps the last value, not zero");
    var refused = false;
    final errReply = Json.parse('{"error":{"message":"no"}}').unwrap();
    try MoonrakerStatus.parse(errReply) catch (_:Exception) refused = true;
    check(refused, "a reply with no status is refused");
    refused = false;
    final badPosition = Json.parse('{"result":{"status":{"motion_report":{"live_position":"here"}}}}').unwrap();
    try MoonrakerStatus.parse(badPosition) catch (_:Exception) refused = true;
    check(refused, "a position that is not a list is refused");
  }

  static function readback():Void {
    final expected = Map<String, Map<String, String>>();
    final stepper = Map<String, String>();
    stepper.set("rotation_distance", "40");
    stepper.set("pid_Kp", "12.5");
    stepper.set("homing_positive_dir", "true");
    stepper.set("endstop_pin", "!PA1");
    expected.set("stepper_x", stepper);
    final settings =
      Json.parse('{"stepper_x":{"rotation_distance":40.0000001,"pid_kp":12.5,"homing_positive_dir":true,"endstop_pin":"!pa1","extra":1}}')
      .unwrap().asObject();
    check(ConfigReadback.compare(expected, settings, []).length == 0,
      "a running configuration that agrees (keys lower-cased, defaults extra) has no differences");
    final off = ConfigReadback.compare(expected,
      Json.parse('{"stepper_x":{"rotation_distance":39.9,"pid_kp":12.5,"homing_positive_dir":false}}').unwrap()
      .asObject(),
      [Object(JsonObject.of([JsonField("message", Text("pin is odd"))]))]);
    check(off.length == 4, 'a value, a flag, a missing key and a warning are four differences, got $off');
    check(off.join("|").contains("rotation_distance is 39.9, the file says 40")
      && off.join("|").contains("endstop_pin is not in the running")
      && off.join("|").contains("Klipper warns: pin is odd"),
      "and each says what differs");
    check(ConfigReadback.compare(expected, Json.parse("{}").unwrap().asObject(), [])[0]
      == "[stepper_x] is not in the running configuration",
      "a missing section");
  }

  static function conversation():Void {
    final runtime = Runtime.start();
    final fake = FakeMoonrakerServer.start(runtime, 36291);
    final client = MoonrakerClient("127.0.0.1", 36291, runtime.events, 0.5);
    final socket = MoonrakerSocket("127.0.0.1", 36291, runtime.events, 0.5);
    var installer:Null<ConfigInstaller> = null;
    function live():MoonrakerStatus {
      final current = socket.status;
      if (current == null) throw "the socket has no status yet";
      return current;
    }
    function turn():Void {
      while (runtime.events.poll()) {}
      fake.poll();
      client.poll(std.time.Clock.unixTime());
      socket.poll(std.time.Clock.unixTime());
      final current = installer;
      current?.poll(std.time.Clock.unixTime());
      runtime.events.wait(0.001);
    }
    function run(until:() -> Bool, what:String):Void {
      final limit = std.time.Clock.unixTime() + 3.0;
      while (!until() && std.time.Clock.unixTime() < limit && client.fault == null && socket.fault == null) turn();
      check(client.fault == null, '$what: ${client.fault}');
      check(socket.fault == null, '$what: ${socket.fault}');
      check(until(), '$what timed out');
    }
    // Server information.
    var info:Null<JsonObject> = null;
    client.serverInfo(result -> info = result);
    run(() -> info != null, "server info");
    check(info != null && info.string("klippy_state") == "ready", "Klippy is ready");

    final parallel = MoonrakerClient("127.0.0.1", 36291, runtime.events, 0.5);
    var mainReply = false;
    var otherReply = false;
    client.serverInfo(_ -> mainReply = true);
    parallel.status(_ -> otherReply = true);
    final parallelLimit = std.time.Clock.unixTime() + 3;
    while ((!mainReply || !otherReply) && std.time.Clock.unixTime() < parallelLimit) {
      turn();
      parallel.poll(std.time.Clock.unixTime());
    }
    check(mainReply && otherReply && parallel.fault == null,
      "HTTP completions route by globally unique request id across owners");
    parallel.close();

    // Recorded artifacts are explicitly published in a Moonraker root, not read from Klipper's /tmp.
    fake.configFiles.set("resonances/spectrum.csv", ResonanceFixture.spectrum(57));
    fake.configFiles.set("resonances/decay x.csv", ResonanceFixture.decay(57, 0.085));
    var measured:Null<materia.assembly.BeltCalibration.ResonanceMeasurement> = null;
    materia.process.moonraker.ResonanceImport.read(client, {
      root: "config",
      spectrum: "resonances/spectrum.csv",
      decay: "resonances/decay x.csv",
      axis: "x",
      start: 0,
      end: 0.2
    }, value -> measured = value);
    run(() -> measured != null, "recorded resonance import");
    if (measured == null) throw "No imported measurement";
    check(Math.abs(measured.frequencyHz - 57) < 0.001 && Math.abs(measured.dampingRatio - 0.085) < 0.0001,
      "downloaded Klipper artifacts yield measured frequency and damping");
    check(fake.scripts.length == 0 && fake.restarts == 0,
      "import sends no movement, shaper changes or firmware writes");
    var unsafe = false;
    try client.downloadFile("config", "../outside.csv", _ -> {}) catch (_:Exception) unsafe = true;
    check(unsafe, "artifact path cannot escape the named Moonraker root");

    // An upload that starts a print: a file large enough to cross several reads.
    final program = [for (index in 0...6000) 'G1 X${index % 100} Y${index % 90} E0.01'].join("\n");
    var stored = "";
    client.upload("tab.gcode", program, true, file -> stored = file.printStarted ? file.path : "not started");
    run(() -> stored != "", "upload");
    check(stored == "tab.gcode" && fake.files.get("tab.gcode") == program && fake.state == "printing",
      "the file arrives whole and the print starts");

    // The HTTP status gives where the nozzle is, not where the queued moves end.
    function ask():MoonrakerStatus {
      var got:Null<MoonrakerStatus> = null;
      client.status(value -> got = value);
      run(() -> got != null, "status");
      if (got == null) throw "no status";
      return got;
    }
    final before = ask();
    check(before.state == "printing" && before.filename == "tab.gcode" && before.progress == 0.0,
      "printing from the start");
    fake.advance(1.0);
    final later = ask();
    check(later.position[0] > 40.0 && later.position[0] < 60.0 && Math.abs(later.position[0] - fake.position[0]) < 1e-9,
      "after a second the nozzle is fifty millimetres along, and that is what the status reports");
    check(later.queuedPosition[0] > later.position[0] + 5.0,
      'the queued moves end ahead of the nozzle (${later.queuedPosition[0]} against ${later.position[0]})');
    check(later.velocity == fake.speed
      && later.extruder.temperature > 22.0 && later.extruder.target == 210.0 && later.bed.target == 60.0,
      "speed, and the heaters on their way");

    // The subscription: the answer carries the state, and every change after it is pushed as one update.
    socket.subscribe();
    run(() -> socket.status != null, "subscription");
    check(socket.updates == 1 && live().position[0] == fake.position[0], "the subscription answers with the state");
    final mirrored:Array<MoonrakerStatus> = [];
    socket.onUpdate = value -> mirrored.push(value);
    fake.fragmentedSocketMessages = true;
    for (step in 0...5) {
      final count = socket.updates;
      fake.advance(0.1);
      run(() -> socket.updates > count, "update " + step);
      check(socket.updates == count + 1, "one advance of the machine is one update");
      final seen = live();
      check(Math.abs(seen.position[0] - fake.position[0]) < 1e-9
        && Math.abs(seen.position[1] - fake.position[1]) < 1e-9,
        "the update carries where the nozzle is now");
      check(seen.queuedPosition[0] > seen.position[0] || seen.queuedPosition[1] > seen.position[1],
        "and not the queued end, which is ahead of it");
      check(seen.extruder.temperature == fake.extruder.temperature, "the heater changes with it");
    }
    check(mirrored.length == 5, "the listener was told each time through fragmented messages");
    run(() -> fake.pongs >= 5, "NativeKit answers interleaved control pings");
    final large = [for (_ in 0...70000) "x"].join("");
    final largeCount = socket.updates;
    fake.message = large;
    fake.advance(0);
    run(() -> socket.updates > largeCount, "message larger than the initial receive buffer");
    check(live().message == large, "a large fragmented message is resized and consumed whole");
    fake.message = "";
    fake.advance(0);
    run(() -> live().message == "", "clearing the large message");
    // An update leaves out what did not change, and the socket keeps it.
    final calm = socket.updates;
    fake.bed = fake.bed with {target: 60.0};
    fake.advance(0.0);
    for (_ in 0...20) turn();
    check(socket.updates == calm && live().bed.target == 60.0 && live().filename == "tab.gcode",
      "nothing changed, nothing was pushed, and the state is kept");

    // Pause, resume and cancel over HTTP, seen over the socket.
    var done = 0;
    client.pause(() -> done++);
    run(() -> done == 1 && live().state == "paused", "pause");
    final heldAt = fake.position[0];
    fake.advance(1.0);
    check(fake.position[0] == heldAt && live().velocity == 0.0, "paused, the toolhead stands");
    client.resume(() -> done++);
    run(() -> done == 2 && live().state == "printing", "resume");
    client.cancel(() -> done++);
    run(() -> done == 3 && live().state == "cancelled", "cancel");
    check(fake.extruder.target == 0.0 && fake.bed.target == 0.0, "cancelled, with the heaters off");

    // A print of a file the machine has is started by name.
    client.start("tab.gcode", () -> done++);
    run(() -> done == 4, "start");
    check(fake.state == "printing", "started by name");
    fake.advance(1000.0);
    run(() -> live().state == "complete", "complete");
    check(ask().state == "complete", "the job completes");

    // The subscription goes with Klippy; the socket asks again when it is back.
    fake.loseKlippy();
    run(() -> socket.klippyProblem != null, "Klippy going away");
    fake.announceKlippy("notify_klippy_ready");
    run(() -> socket.klippyProblem == null, "subscribing again");
    final again = socket.updates;
    fake.extruder = MoonrakerHeater(temperature: 33.0, target: 0.0);
    fake.advance(0.0);
    run(() -> socket.updates > again && live().extruder.temperature == 33.0, "the state after Klippy came back");

    refusals(runtime, fake, client, run);

    // A printer.cfg installed: uploaded to the config root, the firmware restarted, the running configuration read back.
    final text =
      "[stepper_x]\nrotation_distance: 40\nmicrosteps: 16\nhoming_positive_dir: true\nendstop_pin: !PIN_X_ENDSTOP\n\n[extruder]\nPID_Kp: 22.5\nrotation_distance: 22.93\ngear_ratio: 54:18\n";
    final expected = Map<String, Map<String, String>>();
    var section:Null<Map<String, String>> = null;
    for (line in text.split("\n")) {
      if (line == "") continue;
      if (line.startsWith("[")) {
        section = Map<String, String>();
        expected.set(line.removePrefix("[").removeSuffix("]"), section);
        continue;
      }
      final entry = line.splitOnce(":");
      final own = section;
      if (own != null && entry != null) own.set(entry.before, entry.after.trim());
    }
    function install(what:String):ConfigInstaller {
      final made = ConfigInstaller(client, "printer.cfg", text, expected, 0.01, 3.0);
      installer = made;
      made.start(std.time.Clock.unixTime());
      run(() -> made.done, what);
      return made;
    }
    final agreed = install("install");
    check(fake.configFiles.get("printer.cfg") == text && fake.restarts == 1,
      "the file is in the config root and the firmware restarted");
    check(agreed.failure == null && agreed.written && agreed.backup == null, "there was no file to keep");
    // The gear ratio comes back parsed, as Klipper reports a list ([[54, 18]]): the same numbers are not a difference.
    check(agreed.mismatches.length == 0, 'Klipper runs what was generated: ${agreed.mismatches}');
    check(ConfigReadback.compare(["extruder" => ["gear_ratio" => "54:18"]],
      Json.parse('{"extruder":{"gear_ratio":[[54.0,17.0]]}}').unwrap().asObject(), []).length == 1,
      "a list that differs is a difference");
    // Klipper reports something else than the file says, and a warning.
    fake.deviations.set("stepper_x/rotation_distance", "39.5");
    fake.warnings.push("Option 'microsteps' is deprecated");
    final differs = install("install with a deviation");
    check(fake.restarts == 2 && differs.mismatches.length == 2,
      'a value that differs and a warning are reported: ${differs.mismatches}');
    check(differs.mismatches.join("|").contains("[stepper_x] rotation_distance is 39.5, the file says 40")
      && differs.mismatches.join("|").contains("deprecated"),
      "with what differs");
    // The restart did not wait for nothing: Klippy answered startup before it was ready.
    check(fake.klippyState == "ready", "Klippy ended ready");
    check(differs.backup == null, "the same file again is not backed up");
    // The file that is replaced is kept.
    fake.configFiles.set("printer.cfg", "[mcu]\nserial: /dev/ttyACM0\n");
    final replaced = install("install over another config");
    final backup = replaced.backup;
    check(backup != null && !backup.endsWith(".cfg")
      && fake.configFiles.get(backup) == "[mcu]\nserial: /dev/ttyACM0\n" && fake.configFiles.get("printer.cfg") == text,
      'the replaced file is kept: $backup');
    // Nothing is replaced when the present file cannot be kept, or while the machine prints or is paused.
    fake.configFiles.set("printer.cfg", "[present]\n");
    fake.refusals.set("/server/files/upload", "disk full");
    final restartsBefore = fake.restarts;
    final unkept = install("install without a backup");
    check(unkept.failure != null && unkept.failure.contains("disk full") && !unkept.written,
      'no backup, no install: ${unkept.failure}');
    fake.refusals.clear();
    for (state in ["printing", "paused"]) {
      fake.state = state;
      final blocked = install("install while " + state);
      check(blocked.failure != null && blocked.failure.contains(state) && !blocked.written,
        'refused while $state: ${blocked.failure}');
    }
    check(fake.configFiles.get("printer.cfg") == "[present]\n" && fake.restarts == restartsBefore,
      "and the machine is left as it was");
    fake.state = "complete";
    // A config Klippy cannot start with.
    fake.klippyState = "ready";
    fake.configFiles.remove("printer.cfg");
    final failed = ConfigInstaller(client, "other.cfg", "[x]\n", Map<String, Map<String, String>>(), 0.01, 3.0);
    installer = failed;
    failed.start(std.time.Clock.unixTime());
    run(() -> failed.done, "install without printer.cfg");
    check(failed.mismatches.length == 1
      && failed.mismatches[0].contains("Klippy did not start") && failed.mismatches[0].contains("printer.cfg"),
      'Klippy refusing the config is reported: ${failed.mismatches}');
    installer = null;

    // A server that cannot be reached is the client's fault, and so is one that goes silent; a closed one ends the socket.
    fake.klippyState = "ready";
    var limit = 0.0;
    // An install whose upload cannot go out ends with the client's fault; it does not wait for ever.
    final nowhere = MoonrakerClient("127.0.0.1", 1, runtime.events, 0.3);
    final unsent = ConfigInstaller(nowhere,
      "printer.cfg", "[x]\n", Map<String, Map<String, String>>(), 0.01, 3.0);
    unsent.start(std.time.Clock.unixTime());
    limit = std.time.Clock.unixTime() + 3.0;
    while (!unsent.done && std.time.Clock.unixTime() < limit) {
      while (runtime.events.poll()) {}
      nowhere.poll(std.time.Clock.unixTime());
      unsent.poll(std.time.Clock.unixTime());
      runtime.events.wait(0.001);
    }
    check(unsent.done && unsent.mismatches.length == 1
      && unsent.mismatches[0].contains("Moonraker connection failed"),
      'a failed upload ends the install: ${unsent.mismatches}');
    nowhere.close();
    var quiet = false;
    client.status(_ -> quiet = true);
    limit = std.time.Clock.unixTime() + 3.0;
    while (client.fault == null && std.time.Clock.unixTime() < limit) {
      while (runtime.events.poll()) {}
      client.poll(std.time.Clock.unixTime());
      runtime.events.wait(0.001);
    }
    check(client.fault != null && client.fault.contains("timed out") && !quiet, "a silent server times out");
    fake.drop();
    limit = std.time.Clock.unixTime() + 3.0;
    while (socket.fault == null && std.time.Clock.unixTime() < limit) turn();
    check(socket.fault != null, "a closed connection ends the socket");
    // New owners reconnect after a drop; stale terminal events must not poison them.
    final reconnected = MoonrakerSocket("127.0.0.1", 36291, runtime.events, 0.5);
    reconnected.onUpdate = _ -> reconnected.close();
    reconnected.subscribe();
    limit = std.time.Clock.unixTime() + 3;
    while (reconnected.status == null && reconnected.fault == null && std.time.Clock.unixTime() < limit) {
      while (runtime.events.poll()) {}
      fake.poll();
      reconnected.poll(std.time.Clock.unixTime());
      runtime.events.wait(0.001);
    }
    check(reconnected.fault == null && reconnected.status != null,
      "a fresh socket reconnects and subscribes after a drop");
    reconnected.close();
    // Closing an in-flight HTTP owner must suppress callbacks from queued completions.
    final abandoned = MoonrakerClient("127.0.0.1", 36291, runtime.events, 0.5);
    var calledAfterClose = false;
    abandoned.status(_ -> calledAfterClose = true);
    abandoned.poll(std.time.Clock.unixTime());
    abandoned.close();
    for (_ in 0...10) {
      while (runtime.events.poll()) {}
      fake.poll();
      abandoned.poll(std.time.Clock.unixTime());
      runtime.events.wait(0.001);
    }
    check(!calledAfterClose, "closed HTTP owners do not receive late callbacks");
    switch MoonrakerClient.tryCreate("127.0.0.1", 0, runtime.events) {
      case Err(InvalidConfig(_)):
        assertions++;
      case other:
        throw 'expected InvalidConfig from MoonrakerClient.tryCreate, got $other';
    }
    switch MoonrakerClient.tryJson(materia.process.moonraker.HttpResponse(500, "Error", Map(),
      Bytes.ofString("boom"))) {
      case Err(HttpError(500, _, _)):
        assertions++;
      case other:
        throw 'expected HttpError from MoonrakerClient.tryJson, got $other';
    }
    switch MoonrakerClient.tryJson(materia.process.moonraker.HttpResponse(200, "OK", Map(),
      Bytes.ofString("{bad"))) {
      case Err(InvalidJson(_)):
        assertions++;
      case other:
        throw 'expected InvalidJson from MoonrakerClient.tryJson, got $other';
    }
    final late = MoonrakerSocket("127.0.0.1", 1, runtime.events, 0.3);
    limit = std.time.Clock.unixTime() + 3.0;
    while (late.fault == null && std.time.Clock.unixTime() < limit) {
      while (runtime.events.poll()) {}
      late.poll(std.time.Clock.unixTime());
      runtime.events.wait(0.001);
    }
    check(late.fault != null, "a socket to nothing faults");
    late.close();
    client.close();
    socket.close();
    fake.stop();
    runtime.dispose();
  }

  /** A request that is refused, slow or stuck fails alone: the client goes on, and a cancel waits for nothing. */
  static function refusals(runtime:Runtime, fake:FakeMoonrakerServer, client:MoonrakerClient,
      run:(Void -> Bool, String) -> Void):Void {
    var why = "";
    var answered = false;
    function failed(error:MoonrakerError):Void why = MoonrakerErrors.format(error);
    client.start("nothing.gcode", () -> answered = true, failed);
    run(() -> why != "", "a file that is not there");
    check(why.contains("file not found") && why.contains("404") && !answered,
      'the refusal gives the machine\'s reason: $why');
    fake.refusals.set("/printer/print/pause", "Macro PAUSE failed");
    why = "";
    client.pause(() -> answered = true, failed);
    run(() -> why != "", "a refused pause");
    check(why.contains("Macro PAUSE failed") && !answered, 'a refused pause says why: $why');
    client.pause(() -> answered = true);
    run(() -> client.idle(), "a refusal that nobody listens to");
    check(client.lastFailure != null && client.fault == null, "is kept, and does not end the client");
    fake.refusals.clear();

    // An upload and a pause that hang: the cancel goes out and is answered beside them.
    fake.unanswered.set("/server/files/upload", true);
    fake.unanswered.set("/printer/print/pause", true);
    var uploaded = false;
    var cancelled = false;
    var asked = false;
    final upload = client.upload("slow.gcode", "G28\n", false, _ -> uploaded = true, failed);
    client.actionTimeout = 1.0;
    why = "";
    client.pause(() -> answered = true, failed);
    client.cancel(() -> cancelled = true, failed);
    client.serverInfo(_ -> asked = true);
    run(() -> cancelled && asked, "a cancel beside a stuck upload and a stuck pause");
    check(!uploaded && !answered && why == "", "neither of which has ended");
    // The pause gives up after its own time, longer than a question's; the upload has longer still.
    run(() -> why != "", "a pause that is never answered");
    check(why.contains("timed out") && client.fault == null, 'fails alone: $why');
    check(upload.timeout > 60.0 && MoonrakerClient.transferTimeout(50000000) > 600.0,
      "an upload's time grows with its size");
    check(client.abort(upload) && !client.abort(upload) && client.idle(), "an upload can be dropped, once");
    fake.unanswered.clear();
    client.actionTimeout = 120.0;
    why = "";
    client.upload("next.gcode", "G28\n", false, _ -> uploaded = true, failed);
    run(() -> uploaded, "the next upload");
    check(why == "" && fake.files.exists("next.gcode"), "goes through");

    // A server whose Klippy is down refuses the subscription, and is subscribed to when Klippy is ready.
    fake.subscriptionRefusal = "Klippy Host not connected";
    final early = MoonrakerSocket("127.0.0.1", 36291, runtime.events, 0.5);
    early.subscribe();
    function watch(until:() -> Bool, what:String):Void {
      run(() -> {
        early.poll(std.time.Clock.unixTime());
        return until();
      }, what);
      check(early.fault == null, '$what: ${early.fault}');
    }
    watch(() -> early.answered(), "a refused subscription");
    final problem = early.klippyProblem;
    check(early.status == null && problem != null && problem.contains("not connected"), 'it says why: $problem');
    fake.subscriptionRefusal = null;
    fake.announceKlippy("notify_klippy_ready");
    watch(() -> early.status != null && early.klippyProblem == null, "Klippy ready behind an open socket");
    early.close();
  }
}
