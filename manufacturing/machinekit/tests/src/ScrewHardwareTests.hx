import std.Int64;
import std.bytes.Bytes;
import materia.process.screwdriving.DiscreteScrewdriver;
import materia.process.screwdriving.PolledScrewdriverDevice;
import materia.process.screwdriving.ScrewdriverDeviceOwner;
import materia.process.screwdriving.ScrewdriverFeedback;
import materia.process.screwdriving.ScrewdriverIo;
import materia.process.screwdriving.ScrewdriverIoProfile;
import materia.process.screwdriving.ScrewdriverOutputs;
import materia.process.screwdriving.ScrewdriverProcessDevice;
import materia.process.screwdriving.ScrewdriverReading;
import materia.process.screwdriving.ScrewdriverRuntimeBinding;
import materia.process.screwdriving.ScrewdriverSensor;
import materia.process.screwdriving.openprotocol.OpenProtocolClient;
import materia.process.screwdriving.openprotocol.OpenProtocolFrame;
import materia.process.screwdriving.openprotocol.OpenProtocolScrewdriver;
import materia.process.screwdriving.openprotocol.OpenProtocolTransport;
import materia.process.screwdriving.ScrewdriverIo.ScrewdriverIoSample;
import materia.process.screwdriving.ScrewdriverAcquisitionSource.ScrewdriverAcquisition;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeJointBlueprint;
import materia.robot.runtime.RobotRuntimeSensorBlueprint;
import materia.robot.core.SensorFrame;
import RobotKitRuntime;

private class HardwareProtocolScript implements OpenProtocolTransport {
  public final mids:Array<Int> = [];
  public final replies:Array<Bytes> = [];
  public var automatic = true;
  public var closed = false;
  public function new() {}
  public function send(bytes:Bytes):Void {
    final frame = OpenProtocolFrame.decode(bytes);
    mids.push(frame.mid);
    if (!automatic) return;
    if (frame.mid == 1) replies.push(OpenProtocolFrame(2, "010001020103" + spaces(25)).bytes);
    else if (frame.mid == 9999) replies.push(frame.bytes);
    else if (frame.mid != 62) replies.push(OpenProtocolFrame(5, OpenProtocolFrame.digits(frame.mid, 4)).bytes);
  }
  static function spaces(n:Int):String {
    var value = "";
    for (_ in 0...n) value += " ";
    return value;
  }
  public function receive():Bytes {
    if (closed) throw "Scripted controller closed";
    if (replies.length == 0) return Bytes.alloc(0);
    final value = replies.shift();
    return value ?? Bytes.alloc(0);
  }
  public function close():Void closed = true;
}

private class HardwareMeasuredIo implements ScrewdriverIo {
  public final pins = [false, false, false, false, false];
  public var latest:Null<ScrewdriverIoSample> = null;
  public function new() {}
  public function write(output:Int, value:Bool):Void pins[output] = value;
  public function sample():Null<ScrewdriverIoSample> return latest;
  public function acquire(sequence:Int, now:Float, code:Int):Void {
    latest = {
      sequence: Int64.ofInt(sequence),
      acquiredAt: now,
      clockId: "hardware-test-clock",
      selectedProgramCode: code,
      inputs: [true, false, false],
      values: [0.2, 12.3, pins[2] || pins[3] ? 2 : 0, 5, 2, 0, 1]
    };
  }
}

private class OwnerScrewDevice implements PolledScrewdriverDevice implements ScrewdriverOutputs implements ScrewdriverFeedback {
  var selected = false;
  var active = false;
  var vacuumOn = false;
  var angle = 0.0;
  var acquiredAt = 0.0;
  var sequence = 0;
  public function new() {}
  public function outputs():ScrewdriverOutputs return this;
  public function feedback():ScrewdriverFeedback return this;
  public function ready():Bool return selected;
  public function faultDetail():Null<String> return null;
  public function poll(now:Float):Void {
    if (active) angle += 0.01;
    acquiredAt = now;
    sequence++;
  }
  public function acquisition():Null<ScrewdriverAcquisition> return {
    sequence: Int64.ofInt(sequence),
    acquiredAt: acquiredAt,
    clockId: "hardware-owner-test-clock",
    values: ScrewdriverSensor.values(reading())
  };
  public function reading():ScrewdriverReading return ScrewdriverReading(torqueNm: 0.2,
    angle:,
    speed: active ? 2 : 0,
    strokeMm: 5,
    phase: 2,
    result: 0,
    vacuum: vacuumOn);
  public function selectProgram(slot:Int):Void selected = true;
  public function start(on:Bool):Void active = on;
  public function reverse(on:Bool):Void {}
  public function vacuum(on:Bool):Void vacuumOn = on;
  public function safe():Void {
    active = false;
    selected = false;
  }
  public function safeAcknowledged():Bool return !active;
  public function close():Void safe();
}

private class FixedAcquisitionDevice extends OwnerScrewDevice {
  public function new() super();
  override public function poll(now:Float):Void {}
  override public function acquisition():Null<ScrewdriverAcquisition> return {
    sequence: Int64.ofInt(7),
    acquiredAt: 0.125,
    clockId: "hardware-capture-test",
    values: ScrewdriverSensor.values(reading())
  };
}

/** Hardware adapters preserve the same channel and measured-feedback boundary. */
class ScrewHardwareTests {
  static var count = 0;
  public static function main():Void {
    run();
    native();
  }
  static function check(value:Bool, message:String):Void {
    count++;
    if (!value) throw message;
  }
  static function rejects(f:() -> Void):Void {
    var refused = false;
    try f() catch (_:Exception) refused = true;
    check(refused, "Unsafe hardware output must be refused");
  }
  static function profile(reverseNeedsStart:Bool = true):ScrewdriverIoProfile return ScrewdriverIoProfile({
    programBits: [0, 1],
    programs: [{slot: 1, code: 1}, {slot: 2, code: 2}],
    start: 2,
    reverse: 3,
    vacuum: 4,
    ready: 0,
    ok: 1,
    nok: 2,
    reverseNeedsStart: reverseNeedsStart,
    clockId: "hardware-test-clock",
    maximumAge: 0.05
  });
  static function event(channel:String,
      value:ProcessEventValue):FiredProcessEvent return FiredProcessEvent(Int64.ofInt(0),
    channel,
    value,
    Int64.ofInt(0),
    Int64.ofInt(0),
    0);
  static function await(test:() -> Bool, message:String):Void {
    final deadline = std.time.Clock.unixTime() + 2;
    while (!test() && std.time.Clock.unixTime() < deadline) std.time.Clock.sleep(0.002);
    check(test(), message);
  }
  public static function run():Void {
    count = 0;
    for (needsStart in [false, true]) {
      final io = HardwareMeasuredIo();
      final driver = DiscreteScrewdriver(io, profile(needsStart));
      defer driver.dispose();
      driver.selectProgram(1);
      io.acquire(1, 0, 2);
      driver.poll(0);
      check(!driver.ready(), "Ready bit cannot acknowledge a different program");
      io.acquire(2, 0.01, 1);
      driver.poll(0.01);
      check(driver.ready(), "Actual selected program acknowledges readiness");
      driver.start(false);
      check(!driver.safeAcknowledged(), "Stop needs an acquisition later than its command");
      driver.reverse(true);
      driver.start(true);
      check(io.pins[3] && io.pins[2] == needsStart,
        "Unchanged recovery sequence respects commissioned reverse/start wiring");
      driver.start(false);
      check(!io.pins[2] && !io.pins[3], "Stop drops every energized reverse output");
      driver.reverse(false);
    }
    final changedIo = HardwareMeasuredIo();
    final changed = DiscreteScrewdriver(changedIo, profile());
    defer changed.dispose();
    changed.selectProgram(1);
    changedIo.acquire(1, 0, 1);
    changed.poll(0);
    changedIo.acquire(1, 0, 2);
    changed.poll(0);
    check(changed.faultDetail() != null, "Repeated acquisition cannot change the selected program echo");
    final server = HardwareProtocolScript();
    final io = HardwareMeasuredIo();
    final client = OpenProtocolClient(server);
    final hardware = OpenProtocolScrewdriver(client, io, profile());
    final device = ScrewdriverProcessDevice(hardware,
      hardware,
      {start: "start", direction: "reverse", program: "program", vacuum: "vacuum"},
      1,
      hardware);
    device.prepare();
    rejects(() -> hardware.start(true));
    for (i in 0...10) {
      io.acquire(i + 1, i * 0.01, 1);
      hardware.poll(i * 0.01);
    }
    check(device.ready(), "Common process device waits for network acknowledgement and measured readiness");
    check(server.mids.join(",") == "1,42,60,18,43", "Program acknowledgement precedes enable");
    device.apply([event("vacuum", Digital(true)), event("start", Digital(true))]);
    check(io.pins[2] && io.pins[4], "Named process channels reach physical I/O");
    device.apply([event("start", Digital(false)), event("reverse", Digital(true)), event("start", Digital(true))]);
    check(io.pins[2] && io.pins[3], "Common channel records run the recovery direction");
    device.safe();
    check(!io.pins[2] && !io.pins[3] && io.pins[4], "Common safe boundary stops drive and retains vacuum");
    rejects(() -> hardware.start(true));
    for (i in 10...13) {
      io.acquire(i + 1, i * 0.01, 1);
      hardware.poll(i * 0.01);
    }
    check(hardware.safeAcknowledged(), "Network disable must be acknowledged");
    device.prepare();
    for (i in 13...20) {
      io.acquire(i + 1, i * 0.01, 1);
      hardware.poll(i * 0.01);
    }
    check(device.ready(), "Explicit reprepare rearms without replaying drive");
    check(!io.pins[2] && !io.pins[3], "Rearming leaves spindle stopped");
    check(hardware.reading().angle == 12.3 && hardware.reading().strokeMm == 5,
      "Measured cumulative angle and feed stay independent of protocol reports");
    hardware.start(true);
    hardware.poll(0.25);
    check(hardware.faultDetail() != null && !io.pins[2] && !io.pins[3] && io.pins[4],
      "Stale measured I/O stops enabled network drive");
    hardware.close();
    check(!hardware.safeAcknowledged(), "Closing a socket cannot acknowledge physical stop");
    final quiet = HardwareProtocolScript();
    quiet.automatic = false;
    final quietIo = HardwareMeasuredIo();
    final lost = OpenProtocolScrewdriver(OpenProtocolClient(quiet), quietIo, profile());
    lost.selectProgram(1);
    for (i in 0...52) {
      quietIo.acquire(i + 1, i * 0.01, 1);
      lost.poll(i * 0.01);
    }
    check(lost.faultDetail() != null && quiet.closed && !quietIo.pins[2] && !quietIo.pins[3],
      "Missing network acknowledgement faults despite fresh measured I/O");
    lost.close();
    final owner = ScrewdriverDeviceOwner(OwnerScrewDevice(), std.time.Clock.unixTime, 0.002);
    final ownedProcess = ScrewdriverProcessDevice(owner,
      owner,
      {start: "start", direction: "reverse", program: "program", vacuum: "vacuum"},
      1,
      owner);
    var failure:Null<String> = null;
    try {
      rejects(() -> owner.start(true));
      ownedProcess.prepare();
      await(ownedProcess.ready, "Owner did not acquire readiness");
      owner.vacuum(true);
      owner.start(true);
      await(() -> owner.reading().angle > 0, "Owner did not start drive");
      final before = owner.reading().angle;
      std.time.Clock.sleep(0.1);
      check(owner.reading().angle > before && owner.faultDetail() == null,
        "Planner stall does not starve controller polling");
      final rawCopy = owner.reading();
      final copy = {
        torqueNm: rawCopy.torqueNm,
        angle: -1.0,
        speed: rawCopy.speed,
        strokeMm: rawCopy.strokeMm,
        phase: rawCopy.phase,
        result: rawCopy.result,
        vacuum: rawCopy.vacuum
      };
      check(copy.angle == -1 && owner.reading().angle >= 0, "Owner feedback is an isolated snapshot");
      owner.start(true);
      ownedProcess.safe();
      rejects(() -> owner.start(true));
      await(() -> owner.reading().speed == 0, "Stop did not reach the owner device");
      check(owner.reading().vacuum, "Owner stop preserves vacuum");
      ownedProcess.prepare();
      await(ownedProcess.ready, "Owner explicit reprepare failed");
      check(owner.reading().speed == 0, "Owner reprepare does not replay start");
    } catch (error:Exception) failure = '$error';
    owner.close();
    if (failure != null) throw failure;
    check(!owner.ready(), "Closed owner is never ready");
    trace('Screw hardware binding tests passed ($count checks)');
  }
  static function frame(runtime:RobotRuntime):SensorFrame {
    final snapshot = runtime.snapshot();
    for (i in 0...snapshot.sensors.length) {
      final found = snapshot.sensors.get(i);
      if (found.sensorId == "driver") return found;
    }
    throw "Native runtime has no commissioned driver frame";
  }
  /** Standalone proof uses the host runtime libraries, outside the pure MachineKit gate. */
  public static function native():Void {
    final before = count;
    var timeout = "";
    try {
      OpenProtocolClient.connect("", 0, -1);
    } catch (error:Exception) timeout = '$error';
    check(timeout.contains("response timeout"), "Invalid response timeout is rejected before the TCP constructor");
    final blueprint = RobotRuntimeBlueprint(1, 1, 2);
    blueprint.addJoint(RobotRuntimeJointBlueprint(0,
      RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE,
      0,
      1,
      {lower: -1, upper: 1, maxEffort: 1}));
    blueprint.sensors.push(RobotRuntimeSensorBlueprint("driver",
      "tool_screwdriver",
      {
        frameId: "driver_frame",
        linkId: "base_link",
        link: 0,
        position: [0, 0, 0],
        rotation: [0, 0, 0, 1]
      }));
    for (name in ["start", "reverse", "vacuum"]) {
      blueprint.addChannel(ProcessChannelDeclaration(name,
        Digital(false),
        name == "vacuum"));
    }
    blueprint.addChannel(ProcessChannelDeclaration("program", Analog(0)));
    final runtime = RobotRuntime.create(blueprint);
    runtime.start();
    final names = {start: "start", direction: "reverse", program: "program", vacuum: "vacuum"};
    final binding = ScrewdriverRuntimeBinding(runtime,
      FixedAcquisitionDevice(),
      () -> 0.125,
      "driver",
      names,
      1,
      0.002);
    var failure:Null<String> = null;
    try {
      binding.prepare();
      await(binding.ready, "Native hardware binding did not initialize");
      await(() -> {
        try return Int64.compare(frame(runtime).sequence, Int64.ofInt(7)) == 0 catch (_:Exception) return false;
      }, "Measured acquisition did not reach the native mission snapshot");
      final acquired = frame(runtime);
      check(Int64.compare(acquired.sourceTimestampNs,
        Int64.ofInt(125000000)) == 0 && acquired.sourceClockId == "hardware-capture-test",
        "Native sensor publication retains actual acquisition time and source clock");
      check(acquired.values.get(0) == 0.2 && acquired.values.get(3) == 5,
        "Native mission consumes the measured seven-value frame");
      std.time.Clock.sleep(0.02);
      final repeated = frame(runtime);
      check(Int64.compare(repeated.receivedTimestampNs, acquired.receivedTimestampNs) == 0,
        "Repeated owner polls cannot refresh an old native acquisition");
      binding.apply([event("another-tool", Digital(true))]);
      check(binding.fault() == null, "Channel binding leaves other tools with their owners");
      rejects(() -> {
        ScrewdriverRuntimeBinding(runtime,
          FixedAcquisitionDevice(),
          () -> 0.125,
          "missing",
          names,
          1);
      });
      rejects(() -> {
        ScrewdriverRuntimeBinding(runtime,
          FixedAcquisitionDevice(),
          () -> 0.125,
          "driver",
          {start: "start", direction: "reverse", program: "vacuum", vacuum: "program"},
          1);
      });
    } catch (error:Exception) failure = '$error';
    binding.close();
    runtime.dispose();
    if (failure != null) throw failure;
    trace('Screw native sensor binding tests passed (${count-before} checks)');
  }
}
