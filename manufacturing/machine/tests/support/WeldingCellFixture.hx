package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.machine.testing.RobotArmFixture.ArmTable;
import materia.machine.welding.GasCylinder;
import materia.machine.welding.WeldingEquipment;
import materia.machine.welding.WeldingEquipment.WeldingEquipmentData;
import materia.machine.welding.WeldingPowerSource;
import materia.machine.welding.Weldment;
import materia.machine.welding.WireFeeder;
import materia.machine.welding.WorkClamp;

/** Fixed MIG welding cell fixture: six-axis arm with torch, wire feeder, power source, gas cylinder, and weldment. */
class WeldingCellFixture extends MachineAssembly {
  public static inline final TABLE_TOP:Float = RobotArmFixture.TABLE_TOP;
  public static inline final TABLE_CENTRE_Y:Float = -570;
  public static inline final WORK_Y:Float = -450;
  public static inline final WORK_X:Float = -155;
  static inline final FIXTURE_SIZE:Float = 20;
  public static inline final CLAMP_X:Float = -60;
  public static inline final CLAMP_Y:Float = 62;

  public final arm = RobotArmFixture(false, ArmWeldingToolFixture());
  public final feeder = WireFeeder(150, 240, 180);
  public final source = WeldingPowerSource();
  public final cylinder = GasCylinder();
  public final clamp = WorkClamp();
  public final work:WeldingWorkpieceFixture;

  public function new(?workpiece:WeldingWorkpieceFixture) {
    super();
    work = workpiece ?? WeldingWorkpieceFixture();
    group("Robot");
    include("arm", arm);
    final tube = 40.0;
    addMemberConnector("arm/upperArm", "feederSeat", AssemblyFrames.alongY(tube, 0, 160, 1, 0, 0));
    group("Welding services");
    addComponent("feeder", feeder);
    addMate("feeder-mate", "fixed", "arm/upperArm", "feederSeat", "feeder", "mount");

    function at(x:Float, y:Float, z:Float):AssemblyFrame return AssemblyFrames.translation(x, y, z);
    addComponent("source", source, at(-1000, 100, 0));
    addComponent("cylinder", cylinder, at(-1000, 500, 0));

    group("Workholding");
    addComponent("table", ArmTable(900, 500, TABLE_TOP), at(0, TABLE_CENTRE_Y, 0));
    final seatY = WORK_Y - TABLE_CENTRE_Y;
    addMemberConnector("table", "weldmentSeat", AssemblyFrames.axial(WORK_X, seatY, TABLE_TOP));
    final stop = WeldingWorkpieceFixture.PLATE_WIDTH / 2 + FIXTURE_SIZE / 2;
    addMemberConnector("table", "fixtureNearSeat", AssemblyFrames.axial(WORK_X, seatY - stop, TABLE_TOP));
    addMemberConnector("table", "fixtureFarSeat", AssemblyFrames.axial(WORK_X, seatY + stop, TABLE_TOP));
    final fixture =
      ArmBlock(WeldingWorkpieceFixture.PLATE_LENGTH, FIXTURE_SIZE, FIXTURE_SIZE, "steel", "Fixture", true);
    addComponent("fixtureNear", fixture);
    addComponent("fixtureFar", fixture);
    addMate("fixture-near-mate", "fixed", "table", "fixtureNearSeat", "fixtureNear", "base");
    addMate("fixture-far-mate", "fixed", "table", "fixtureFarSeat", "fixtureFar", "base");
    group("Weldment");
    include("work", work);
    addMate("work-mate", "fixed", "table", "weldmentSeat", "work/basePlate", "base");
    addMemberConnector("work/basePlate", "clampSeat",
      AssemblyFrames.axial(CLAMP_X, CLAMP_Y, WeldingWorkpieceFixture.PLATE_THICKNESS));
    addComponent("clamp", clamp);
    addMate("clamp-mate", "fixed", "work/basePlate", "clampSeat", "clamp", "contact");

    connectPorts("gas-hose", "cylinder", "gas", "source", "gas",
      materia.machine.welding.WeldingServiceStock.gasHose(3));
    connectPorts("weld-cable",
      "source",
      "weldPositive",
      "feeder",
      "power",
      materia.machine.welding.WeldingServiceStock.powerLead(false, 3, 35));
    connectPorts("feeder-gas", "source", "gasOut", "feeder", "gas",
      materia.machine.welding.WeldingServiceStock.gasHose(3));
    connectPorts("feeder-control",
      "source",
      "feederControl",
      "feeder",
      "control",
      materia.machine.welding.WeldingServiceStock.controlLead(3, 12));
    connectPorts("work-lead",
      "source",
      "weldNegative",
      "clamp",
      "lead",
      materia.machine.welding.WeldingServiceStock.powerLead(true, 3, 35));
    connectPorts("torch-power", "feeder", "torchPower", "arm/tool/torch", "power");
    connectPorts("torch-gas", "feeder", "torchGas", "arm/tool/torch", "gas");
    connectPorts("torch-wire", "feeder", "torchWire", "arm/tool/torch", "wire");
    connectPorts("torch-control", "feeder", "torchControl", "arm/tool/torch", "control");
    addBomItem(materia.machine.welding.WeldingServiceStock.torchPack("ROBOT", 1.5));
    exposePort("mains", "source", "mains");
    exposePort("control", "source", "control");
  }

  /** Lift the torch clear of the table before approaching the work. */
  public function readyPose():Array<Float> {
    final shoulder = 0.25;
    final elbow = Math.PI / 2 - 1.4;
    return [0.0, shoulder, elbow, 0.0, Math.PI / 2 - shoulder + elbow, 0.0];
  }

  /** The welded joints, for the members of `work` as they are named in the cell. */
  public function weldment():Weldment return work.weldment().prefixed("work/");

  /** The cell's welding equipment as its connections give it. */
  public function equipment():WeldingEquipmentData return WeldingEquipment.of(this, [weldment()]);
}
