import materia.process.modbus.ModbusWelder;
import materia.process.testing.ModbusFixture;

class ModbusTcpTests {
  public static function run():Void {
    ModbusFixture.run(36277, fixture -> {
      final runtime = fixture.runtime;
      final client = fixture.client;
      final fake = fixture.fake;
      final map = fake.map;
      fixture.stage = "welder adapter";
      fake.modelEnabled = true;
      final welder = ModbusWelder(client, map);
      var deadline = std.time.Clock.unixTime() + 3.0;
      while (!welder.initialized && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        welder.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (!welder.initialized || welder.reading().arc) throw "Modbus welder did not initialize safely";
      welder.setVoltage(24);
      welder.setWireSpeed(8);
      welder.setArc(true);
      deadline = std.time.Clock.unixTime() + 3.0;
      while (!welder.reading().arc && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        welder.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (!fake.arc || welder.reading().currentA != 240
        || welder.reading().voltageV != 24) {
        throw 'Modbus welder feedback failed: ${welder.faultMessage}';
      }
      welder.safe();
      deadline = std.time.Clock.unixTime() + 3.0;
      while ((fake.arc || !client.idle()) && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        welder.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (fake.arc || fake.wire != 0) throw "Modbus welder safe did not stop the source";
      welder.setArc(true);
      welder.setWireSpeed(8);
      deadline = std.time.Clock.unixTime() + 3.0;
      while (!fake.arc && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        welder.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (!fake.arc) throw "Modbus restart after safe failed";
      fixture.stage = "adapter supply fault";
      fake.supplyFault = true;
      deadline = std.time.Clock.unixTime() + 3.0;
      while (welder.reading().fault == 0 && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        welder.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (welder.reading().fault != materia.process.tool.WeldFault.ArcLost
        || fake.arc) {
        throw "Modbus supply fault did not safe the process interface";
      }
      fake.supplyFault = false;
      deadline = std.time.Clock.unixTime() + 3.0;
      while (welder.reading().fault != 0 && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        welder.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (fake.arc) throw "Clearing a supply fault reignited the arc";
      welder.setWireSpeed(8);
      welder.setArc(true);
      deadline = std.time.Clock.unixTime() + 3.0;
      while (!fake.arc && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        welder.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (!fake.arc) throw "Explicit restart after supply fault failed";
      fixture.stage = "adapter connection drop";
      client.read(map.current.address, 1, (_:Array<Int>) -> {});
      client.poll(std.time.Clock.unixTime());
      fake.drop();
      deadline = std.time.Clock.unixTime() + 1.1;
      while (std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        fake.poll(std.time.Clock.unixTime());
        welder.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (client.fault == null) throw "Modbus connection drop did not fault the client";
      if (welder.reading().fault == 0) throw "Modbus link loss did not fault the welder process interface";
      if (fake.arc || fake.wire != 0.0) throw "Modbus device lease failed to safe disconnected outputs";
      trace("Modbus TCP fake: writes, feedback bits, connection fault and independent watchdog passed");
    });
  }
}
