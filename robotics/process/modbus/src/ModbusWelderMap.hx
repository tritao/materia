package materia.process.modbus;

/** Register addresses, scales and bit assignments for a Modbus welder map. */
typedef ModbusWelderMapSpec = {
  unit:Int,
  arcAddress:Int,
  arcMask:Int,
  wire:ModbusRegister,
  voltage:ModbusRegister,
  statusAddress:Int,
  establishedMask:Int,
  touchMask:Int,
  faultMask:Int,
  current:ModbusRegister,
  measuredVoltage:ModbusRegister,
  power:ModbusRegister,
  leaseAddress:Int,
  leaseMs:Int,
  ?job:ModbusRegister
}

/** Vendor register addresses/scales and bit assignments; no addresses belong in the driver. */
class ModbusWelderMap {
  public final unit:Int;
  public final arcAddress:Int;
  public final arcMask:Int;
  public final wire:ModbusRegister;
  public final voltage:ModbusRegister;
  public final statusAddress:Int;
  public final establishedMask:Int;
  public final touchMask:Int;
  public final faultMask:Int;
  public final current:ModbusRegister;
  public final measuredVoltage:ModbusRegister;
  public final power:ModbusRegister;
  /** The device expires its output lease even if TCP cannot deliver a final arc-off write. */
  public final leaseAddress:Int;
  public final leaseMs:Int;
  public final job:Null<ModbusRegister>;

  public function new(spec:ModbusWelderMapSpec) {
    if (spec == null || spec.unit < 1 || spec.unit > 247 || spec.wire == null || spec.voltage == null
      || spec.current == null || spec.measuredVoltage == null || spec.power == null) {
      throw "Invalid Modbus welder map";
    }
    for (address in [spec.arcAddress, spec.statusAddress, spec.leaseAddress]) {
      if (address < 0 || address > 65535) throw "Invalid Modbus welder address";
    }
    for (mask in [spec.arcMask, spec.establishedMask, spec.touchMask, spec.faultMask]) {
      if (mask <= 0 || mask > 65535) throw "Invalid Modbus welder bit mask";
    }
    if ((spec.establishedMask & spec.touchMask) != 0 || (spec.establishedMask & spec.faultMask) != 0
      || (spec.touchMask & spec.faultMask) != 0) {
      throw "Modbus feedback masks must be distinct";
    }
    if (spec.leaseMs < 20 || spec.leaseMs > 1000) throw "Modbus welder needs a bounded device lease";
    final writes = [spec.arcAddress, spec.wire.address, spec.voltage.address, spec.leaseAddress];
    final job = spec.job;
    if (job != null) writes.push(job.address);
    for (i in 0...writes.length) {
      for (j in 0...i) {
        if (writes[i] == writes[j]) {
          throw "Modbus output registers must be distinct";
        }
      }
    }
    unit = spec.unit;
    arcAddress = spec.arcAddress;
    arcMask = spec.arcMask;
    wire = spec.wire;
    voltage = spec.voltage;
    statusAddress = spec.statusAddress;
    establishedMask = spec.establishedMask;
    touchMask = spec.touchMask;
    faultMask = spec.faultMask;
    current = spec.current;
    measuredVoltage = spec.measuredVoltage;
    power = spec.power;
    leaseAddress = spec.leaseAddress;
    leaseMs = spec.leaseMs;
    this.job = job;
  }
}
