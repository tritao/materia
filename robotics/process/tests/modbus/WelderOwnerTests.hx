import materia.process.testing.FakeModbusServer;
import materia.process.testing.FakeModbusServer.FakeModbusOwner;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitTypes;
import haxeon.platform.app.Runtime;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.interop.TransportInterop;
import materia.process.modbus.ModbusTcpClient;
import materia.process.modbus.ModbusWelder;
import materia.process.modbus.ModbusWelderMap;
import materia.process.modbus.ModbusRegister;
import materia.process.WelderDeviceOwner;

class WelderOwnerTests {
  static function clock():Float return std.Int64.toFloat(NativeKit.nk_time_now_ns()) * 1e-9;
  static function await(test:() -> Bool, message:String):Void {
    final deadline = clock() + 3.0;
    while (!test() && clock() < deadline) std.time.Clock.sleep(0.002);
    if (!test()) throw message;
  }
  public static function run():Void {
    final native = Runtime.start();
    final listener = TransportInterop.listen(36279);
    final accepted:Array<TransportHandle> = [];
    final subscription = native.events.listen((event:PlatformEvent) -> {
      switch event {
        case Raw(kind, source, _, _, _, _, data):
          if (kind == EventKind.TransportAccepted && source.rawValue
            == listener.borrow().rawValue) {
            accepted.push(TransportHandle(data.getInt32(4)));
          }
        case _:
          return;
      }
    });
    final client = ModbusTcpClient("127.0.0.1", 36279, 1, 0.3);
    final deadline = clock() + 3.0;
    while (accepted.length == 0 && clock() < deadline) {
      native.events.poll();
      native.events.wait(0.001);
    }
    if (accepted.length == 0) throw "Welder owner accept timed out";
    final map = ModbusWelderMap({
      unit: 1,
      arcAddress: 100,
      arcMask: 1,
      wire: ModbusRegister(101, 0.01),
      voltage: ModbusRegister(102, 0.01),
      statusAddress: 200,
      establishedMask: 1,
      touchMask: 2,
      faultMask: 4,
      current: ModbusRegister(201, 0.1),
      measuredVoltage: ModbusRegister(202, 0.01),
      power: ModbusRegister(203),
      leaseAddress: 103,
      leaseMs: 1000
    });
    final server = FakeModbusServer(map, accepted[0]);
    server.modelEnabled = true;
    final hardware = FakeModbusOwner(server, clock);
    final owner = WelderDeviceOwner(ModbusWelder(client, map), clock);
    var failure:Null<String> = null;
    try {
      await(owner.ready, "Owner did not initialize");
      var rejected = false;
      try owner.setArc(true) catch (_:Exception) rejected = true;
      if (!rejected) throw "Owner ignited without explicit reset";
      owner.reset();
      owner.setVoltage(24);
      owner.setWireSpeed(8);
      owner.setArc(true);
      await(() -> owner.reading().arc, "Owner did not establish arc");
      // The planning caller does no work for longer than both response timeout and lease.
      std.time.Clock.sleep(1.5);
      if (!hardware.arc() || hardware.wire() != 8
        || owner.faultDetail() != null) {
        throw "Planner stall starved device polling or watchdog renewal";
      }
      final snapshot = owner.reading();
      if (!snapshot.arc) throw "Feedback snapshot did not report arc";
      final mutated = snapshot with {arc: false};
      if (mutated.arc || !owner.reading().arc) throw "Feedback snapshot aliases owner state";
      owner.safe();
      owner.setWireSpeed(8);
      rejected = false;
      try owner.setArc(true) catch (_:Exception) rejected = true;
      if (!rejected) throw "Stop did not invalidate ignition";
      await(() -> !hardware.arc() && hardware.wire() == 0 && !owner.reading().arc,
        "Stop did not turn the device off");
      owner.reset();
      std.time.Clock.sleep(0.2);
      if (hardware.arc()) throw "Reset replayed an old ignition";
      owner.setVoltage(24);
      owner.setWireSpeed(8);
      owner.setArc(true);
      await(() -> owner.reading().arc, "Explicit restart failed");
      hardware.supplyFault(true);
      await(() -> owner.faultDetail() != null && !hardware.arc(), "Supply fault did not inhibit owner");
      hardware.supplyFault(false);
      std.time.Clock.sleep(0.2);
      if (hardware.arc()) throw "Supply fault clearance replayed ignition";
      if (owner.reading().fault == 0) throw "Fault clearance removed the owner latch without reset";
      await(() -> {
        try {
          owner.reset();
          return true;
        } catch (_:Exception) return false;
      }, "Explicit reset after healthy supply feedback failed");
      owner.setWireSpeed(8);
      owner.setArc(true);
      await(() -> owner.reading().arc, "Reset after supply fault failed");
      hardware.drop();
      await(() -> owner.faultDetail() != null, "Link loss did not fault owner");
      await(() -> !hardware.arc() && hardware.wire() == 0, "Independent device watchdog did not expire");
      trace("Welder owner: planner stall, isolated snapshots, stop priority, explicit reset, supply fault and link loss passed");
    } catch (error:Exception) failure = '$error';
    owner.close();
    hardware.close();
    subscription.dispose();
    listener.close();
    native.dispose();
    if (failure != null) throw failure;
  }
}
