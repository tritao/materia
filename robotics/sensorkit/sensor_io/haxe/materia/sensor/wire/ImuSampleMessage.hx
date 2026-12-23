package materia.sensor.wire;

import std.Int64;
import std.bytes.Bytes;
/** Generated from schema/sensor_wire.wire.idl. Do not edit by hand. */
@:wire class ImuSampleMessage {
  @:id(1) public var schemaVersion:Int;
  @:id(2) public var messageType:Int;
  @:id(3) public var sensor:Int64;
  @:id(4) public var sequence:Int64;
  @:id(5) public var captureTime:Float;
  @:id(6) public var deliveryTime:Float;
  @:id(7) public var frame:Int64;
  @:id(8) public var data:Bytes;

  public function new() {
    schemaVersion = 0;
    messageType = 0;
    sensor = Int64.ofInt(0);
    sequence = Int64.ofInt(0);
    captureTime = 0.0;
    deliveryTime = 0.0;
    frame = Int64.ofInt(0);
    data = Bytes.alloc(0);
  }
}
