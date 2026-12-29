package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.machine.control.power.BatteryPack;
import materia.machine.control.power.Inverter;
import materia.machine.control.power.IsolatedDcConverter;
import materia.machine.testing.MobileBaseFixture.MobileBaseLayout;
import materia.machine.welding.GasCylinder;
import materia.machine.welding.WeldingPowerSource;
import materia.machine.welding.WireFeeder;

/** The same torch arm on a payload platform, with its welding services carried onboard. */
class MobileWeldingRobotFixture extends MobileBaseFixture {
  public static inline final EQUIPMENT_GAP:Float = 40;
  public static inline final COMPUTER_LOAD_WATTS:Float = 120;
  public static inline final ARM_DRIVE_EFFICIENCY:Float = 0.72;
  public static inline final DRIVE_MOTOR_EFFICIENCY:Float = 0.68;
  public final source:WeldingPowerSource;
  public final inverter:Inverter;
  public final cylinder:GasCylinder;
  public final feeder:WireFeeder;
  public final armSupply:IsolatedDcConverter;
  public final computerSupply:IsolatedDcConverter;

  public function new(?pack:BatteryPack, ?powerSource:WeldingPowerSource, ?powerInverter:Inverter,
      public final tracking:Bool = false) {
    final storage = pack ?? BatteryPack(48, 25000, 1000, 600, 180, 230, 4);
    final supply = powerSource ?? WeldingPowerSource();
    final conversion = powerInverter ?? Inverter(48, 230, 10000, {length: 600, width: 400, height: 300, massKg: 45});
    if (storage.nominalVolts != conversion.inputVolts
      || storage.outlets < 4) {
      throw "The mobile welding pack must match the inverter and supply four branches";
    }
    final weldingArm = RobotArmFixture(false, ArmWeldingToolFixture(45, tracking));
    final armConversion = IsolatedDcConverter(storage.nominalVolts, 48, 75, 6, {
      width: 120,
      height: 60,
      depth: 30,
      efficiency: 0.95,
      massKg: 2,
      regenerativePower: 2500
    });
    weldingArm.replaceComponent("powerSupply", armConversion);
    super(weldingArm, storage.nominalVolts, payloadLayout(storage, supply, conversion));
    source = supply;
    inverter = conversion;
    armSupply = armConversion;
    cylinder = GasCylinder();
    feeder = WireFeeder(150, 240, 180);
    computerSupply = IsolatedDcConverter(storage.nominalVolts, 24, 10, 1);

    final equipmentX = -storage.length / 2 - MobileBaseFixture.WHEEL_DIAMETER / 2 - EQUIPMENT_GAP;
    final top = MobileBaseFixture.DECK_Z + MobileBaseFixture.DECK_THICKNESS;
    group("Welding services");
    addComponent("source", source, AssemblyFrames.translation(equipmentX, -inverter.width / 2 - EQUIPMENT_GAP, top));
    addComponent("inverter", inverter, AssemblyFrames.translation(equipmentX, source.depth / 2 + EQUIPMENT_GAP, top));
    addComponent("cylinder",
      cylinder,
      AssemblyFrames.translation(equipmentX - source.width / 2 - EQUIPMENT_GAP - GasCylinder.DIAMETER / 2, 0, top));
    for (name in ["source", "inverter", "cylinder"]) {
      final poses = solvedPoses();
      final deckPose = poses.get("deck");
      final memberPose = poses.get(name);
      if (deckPose == null || memberPose == null) throw 'Mobile welding robot has no solved pose for "$name" or "deck"';
      final local = AssemblyFrames.compose(AssemblyFrames.inverse(deckPose),
        AssemblyFrames.compose(memberPose, memberConnectorFrame(name, "base")));
      addMemberConnector("deck", name, local);
      addMate('$name-mount', "fixed", "deck", name, name, "base");
    }
    group("Electrical");
    addComponent("computerSupply", computerSupply);
    addMemberConnector("basePlate", "computerSupply", AssemblyFrames.axial(200, 160, MobileBaseFixture.BASE_THICKNESS));
    addMate("computer-supply-mount", "fixed", "basePlate", "computerSupply", "computerSupply", "mount");
    group("Welding services");
    addComponent("feeder", feeder);
    addMemberConnector("arm/upperArm", "feederSeat", AssemblyFrames.alongY(40, 0, 160, 1, 0, 0));
    addMate("feeder-mount", "fixed", "arm/upperArm", "feederSeat", "feeder", "mount");

    connectPorts("pack-inverter", "battery", "power2", "inverter", "dc");
    connectPorts("pack-arm", "battery", "power3", "arm/powerSupply", "dc");
    connectPorts("pack-computer", "battery", "power4", "computerSupply", "dc");
    connectPorts("welder-mains", "inverter", "mains", "source", "mains");
    connectPorts("gas-hose", "cylinder", "gas", "source", "gas");
    connectPorts("weld-cable", "source", "weldPositive", "feeder", "power");
    connectPorts("feeder-gas", "source", "gasOut", "feeder", "gas");
    connectPorts("feeder-control", "source", "feederControl", "feeder", "control");
    connectPorts("torch-power", "feeder", "torchPower", "arm/tool/torch", "power");
    connectPorts("torch-gas", "feeder", "torchGas", "arm/tool/torch", "gas");
    connectPorts("torch-wire", "feeder", "torchWire", "arm/tool/torch", "wire");
    connectPorts("torch-control", "feeder", "torchControl", "arm/tool/torch", "control");
    exposePort("workLead", "source", "weldNegative");
    exposePort("control", "source", "control");
    exposePort("computerPower", "computerSupply", "power1");
  }

  public static function payloadLayout(pack:BatteryPack,
      source:WeldingPowerSource, inverter:Inverter):MobileBaseLayout {
    final gap = EQUIPMENT_GAP;
    final equipmentX = -pack.length / 2 - MobileBaseFixture.WHEEL_DIAMETER / 2 - gap;
    var halfLength = Math.max(pack.length + MobileBaseFixture.WHEEL_DIAMETER / 2 + 2 * gap,
      -equipmentX + source.width / 2 + gap + GasCylinder.DIAMETER + gap);
    halfLength = Math.max(halfLength, -equipmentX + inverter.length / 2 + gap);
    final plateWidth = Math.max(MobileBaseFixture.WIDTH,
      Math.max(pack.width + 2 * gap, source.depth + inverter.width + 3 * gap));
    return {
      length: 2 * halfLength,
      width: plateWidth,
      payloadX: halfLength - 300,
      batteryX: equipmentX,
      battery: pack,
      driveSupply: IsolatedDcConverter(pack.nominalVolts, 48, 30, 2)
    };
  }
}
