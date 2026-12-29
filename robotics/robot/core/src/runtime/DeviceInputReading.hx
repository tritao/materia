package materia.robot.runtime;

/** Physical device observation; timestamps share the endpoint snapshot's source clock. */
class DeviceInputReading {

  public function new(public final active:Bool,
      public final sourceTimestampNs:Int64,
      public final closingCount:Int64,
      public final openingCount:Int64,
      public final capturedSteps:Int64,
      public final capturedTimestampNs:Int64,
      public final capturedPosition:Float) {}
}
