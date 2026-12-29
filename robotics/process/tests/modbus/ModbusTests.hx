import materia.process.modbus.ModbusFrame;
import materia.process.modbus.ModbusFrameStream;
import materia.process.modbus.ModbusRegister;
import materia.process.modbus.ModbusWelderMap;
import std.bytes.Bytes;

class ModbusTests {
  static var count = 0;
  static function check(ok:Bool):Void {
    count++;
    if (!ok) throw "Modbus assertion failed";
  }
  static function rejects(f:() -> Void):Void {
    var rejected = false;
    try f() catch (_:Exception) rejected = true;
    check(rejected);
  }
  public static function main():Void {
    final r = ModbusRegister(123, 0.01);
    check(r.encode(8.0) == 800);
    check(r.decode(2400) == 24.0);
    rejects(() -> r.encode(-1.0));
    rejects(() -> r.encode(1000));
    rejects(() -> ModbusRegister(65536));
    rejects(() -> ModbusRegister(1, 0));
    for (id in [0, 1, 65535]) {
      final pdu = ModbusFrame.writeHolding(123, 800);
      final bytes = ModbusFrame(id, 1, pdu).encode();
      check(bytes.length == 12);
      check(bytes.get(7) == 6);
      final frame = ModbusFrame.decode(bytes);
      check(frame.transaction == id);
      check(frame.unit == 1);
      check(ModbusFrame.word(frame.pdu, 1) == 123);
      check(ModbusFrame.word(frame.pdu, 3) == 800);
      bytes.set(2, 1);
      rejects(() -> ModbusFrame.decode(bytes));
    }
    final read = ModbusFrame.readHolding(65535, 1);
    check(ModbusFrame.word(read, 1) == 65535);
    rejects(() -> ModbusFrame.readHolding(65535, 2));
    rejects(() -> ModbusFrame.readHolding(0, 126));
    rejects(() -> ModbusFrame.decode(Bytes.alloc(7)));
    rejects(() -> r.encode(Math.POSITIVE_INFINITY));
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
      leaseMs: 200
    });
    check(map.wire.encode(8) == 800);
    check(map.current.decode(2400) == 240);
    check(map.leaseMs == 200);
    rejects(() -> ModbusWelderMap({
      unit: 1,
      arcAddress: 100,
      arcMask: 1,
      wire: map.wire,
      voltage: map.voltage,
      statusAddress: 200,
      establishedMask: 1,
      touchMask: 1,
      faultMask: 4,
      current: map.current,
      measuredVoltage: map.measuredVoltage,
      power: map.power,
      leaseAddress: 103,
      leaseMs: 200
    }));
    rejects(() -> ModbusWelderMap({
      unit: 1,
      arcAddress: 100,
      arcMask: 1,
      wire: map.wire,
      voltage: map.voltage,
      statusAddress: 200,
      establishedMask: 1,
      touchMask: 2,
      faultMask: 4,
      current: map.current,
      measuredVoltage: map.measuredVoltage,
      power: map.power,
      leaseAddress: 103,
      leaseMs: 5000
    }));
    final encoded = ModbusFrame(42, 1, ModbusFrame.writeHolding(100, 1)).encode();
    for (split in 1...encoded.length) {
      final stream = ModbusFrameStream();
      stream.feed(Bytes.view(encoded, 0, split));
      check(stream.next() == null);
      stream.feed(Bytes.view(encoded, split, encoded.length - split));
      final packet = stream.next();
      check(packet != null && packet.transaction == 42);
      check(stream.next() == null);
    }
    final coalesced = Bytes.alloc(encoded.length * 2);
    coalesced.blit(0, encoded, 0, encoded.length);
    coalesced.blit(encoded.length, encoded, 0, encoded.length);
    final stream = ModbusFrameStream();
    stream.feed(coalesced);
    check(stream.next() != null);
    check(stream.next() != null);
    check(stream.next() == null);
    final bad = Bytes.alloc(7);
    bad.set(5, 255);
    final invalidStream = ModbusFrameStream();
    invalidStream.feed(bad);
    rejects(() -> invalidStream.next());
    check(!materia.process.tool.WeldSensor.valid([0, 0, 0, 0, 4, 0]));
    check(!materia.process.tool.WeldSensor.valid([0, 0, 0, 0, 5, 0]));
    check(materia.process.tool.WeldSensor.valid([0, 0, 0, 0, 2, 0]));
    check(materia.process.tool.WeldSensor.faultMessage(2) == "weld: the arc was lost");
    switch materia.process.modbus.ModbusTcpClient.tryConnect("127.0.0.1", 502, 0) {
      case Err(InvalidConfig(_)):
        count++;
      case other:
        throw 'expected InvalidConfig from ModbusTcpClient.tryConnect, got $other';
    }
    trace('Modbus tests passed ($count assertions)');
    ModbusTransportTests.main();
    WelderBindingTests.run();
    ModbusTcpTests.run();
    WelderOwnerTests.run();
  }
}
