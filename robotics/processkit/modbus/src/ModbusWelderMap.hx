package processkit.modbus;

/** Vendor register addresses/scales and bit assignments; no addresses belong in the driver. */
class ModbusWelderMap {
  /** The device expires its output lease even if TCP cannot deliver a final arc-off write. */
  public final leaseAddress:Int;

  public function new(public final unit:Int,
      public final arcAddress:Int,
      public final arcMask:Int,
      public final wire:ModbusRegister,
      public final voltage:ModbusRegister,
      public final statusAddress:Int,
      public final establishedMask:Int,
      public final touchMask:Int,
      public final faultMask:Int,
      public final current:ModbusRegister,
      public final measuredVoltage:ModbusRegister,
      public final power:ModbusRegister,
      leaseAddress:Int,
      public final leaseMs:Int,
      public final job:Null<ModbusRegister> = null) {
    if (unit < 1 || unit > 247 || wire == null || voltage == null
      || current == null || measuredVoltage == null || power == null) {
      throw "Invalid Modbus welder map";
    }
    for (address in [arcAddress,
      statusAddress, leaseAddress]) {
      if (address < 0 || address > 65535) throw "Invalid Modbus welder address";
    }
    for (mask in [arcMask,
      establishedMask, touchMask, faultMask]) {
      if (mask <= 0 || mask > 65535) throw "Invalid Modbus welder bit mask";
    }
    if ((establishedMask & touchMask) != 0 || (establishedMask & faultMask) != 0
      || (touchMask & faultMask) != 0) {
      throw "Modbus feedback masks must be distinct";
    }
    if (leaseMs < 20 || leaseMs > 1000) throw "Modbus welder needs a bounded device lease";
    final writes = [arcAddress, wire.address, voltage.address, leaseAddress];
    if (job != null) writes.push(job.address);
    for (i in 0...writes.length) {
      for (j in 0...i) {
        if (writes[i]
          == writes[j]) {
          throw "Modbus output registers must be distinct";
        }
      }
    }
    this.leaseAddress = leaseAddress;
  }
}
