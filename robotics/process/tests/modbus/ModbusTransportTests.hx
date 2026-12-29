import materia.process.testing.ModbusFixture;

class ModbusTransportTests {
  public static function main():Void {
    ModbusFixture.run(36280, fixture -> {
      final runtime = fixture.runtime;
      final client = fixture.client;
      final fake = fixture.fake;
      fixture.stage = "connection drop";
      fake.drop();
      final deadline = std.time.Clock.unixTime() + 1.0;
      while (client.fault == null && std.time.Clock.unixTime() < deadline) {
        runtime.events.poll();
        client.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      if (client.fault == null) throw "Modbus disconnect did not fault the client";
      trace("Modbus TCP writes, readback, scaling and disconnect passed");
    });
  }
}
