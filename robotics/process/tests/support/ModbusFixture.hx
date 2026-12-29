package materia.process.testing;

import haxeon.platform.app.Runtime;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.interop.TransportInterop;
import materia.process.modbus.ModbusRegister;
import materia.process.modbus.ModbusTcpClient;
import materia.process.modbus.ModbusWelderMap;
import nativekit.ffi.NativeKitTypes;

/** Start each scenario with live outputs so the welder must actively clear them on startup. */
class ModbusFixture {
  public var stage:String = "writes";

  function new(public final runtime:Runtime, public final client:ModbusTcpClient, public final fake:FakeModbusServer) {}

  public static function run(port:Int, scenario:(ModbusFixture) -> Void):Void {
    final runtime = Runtime.start();
    final listener = TransportInterop.listen(port);
    final accepted:Array<TransportHandle> = [];
    final subscription = runtime.events.listen((event:PlatformEvent) -> {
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
    final client = ModbusTcpClient("127.0.0.1", port, 1, 0.3);
    var deadline = std.time.Clock.unixTime() + 2.0;
    while (accepted.length == 0 && std.time.Clock.unixTime() < deadline) {
      runtime.events.poll();
      runtime.events.wait(0.001);
    }
    if (accepted.length == 0) {
      client.close();
      subscription.dispose();
      listener.close();
      runtime.dispose();
      throw "Modbus fake accept timed out";
    }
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
    final fake = FakeModbusServer(map, accepted[0]);
    var failure:Null<String> = null;
    final fixture = ModbusFixture(runtime, client, fake);
    try {
      final done:Array<Int> = [];
      client.write(map.leaseAddress, map.leaseMs, () -> done.push(1));
      client.write(map.wire.address, map.wire.encode(8), () -> done.push(2));
      client.write(map.voltage.address, map.voltage.encode(24), () -> done.push(3));
      client.write(map.arcAddress, map.arcMask, () -> done.push(4));
      deadline = std.time.Clock.unixTime() + 2.0;
      while (done.length < 4 && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        client.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (done.length != 4
        || client.fault != null || !fake.arc || fake.wire != 8) {
        throw 'Modbus TCP outputs failed: ${client.fault}';
      }
      if (fake.register(map.voltage.address) != 2400) throw "Modbus voltage scale failed";
      fixture.stage = "feedback";
      fake.setRegister(map.statusAddress, map.establishedMask | map.faultMask);
      final feedback:Array<Int> = [];
      client.read(map.statusAddress, 1, (values:Array<Int>) -> feedback.push(values[0]));
      deadline = std.time.Clock.unixTime() + 2.0;
      while (feedback.length == 0 && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        client.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (feedback.length != 1
        || feedback[0] != (map.establishedMask | map.faultMask)) {
        throw "Modbus feedback bits failed";
      }
      scenario(fixture);
    } catch (error:Exception) failure =
      'Modbus TCP ${fixture.stage}: client=${client.fault}, sent=${client.sentBytes}, requests=${fake.requests}, bytes=${fake.received}, error=$error';
    client.close();
    fake.drop();
    subscription.dispose();
    listener.close();
    runtime.dispose();
    if (failure != null) throw failure;
  }
}
