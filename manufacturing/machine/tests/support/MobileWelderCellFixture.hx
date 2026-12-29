package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.power.BatteryCharger;
import materia.machine.testing.MobileBaseCellFixture.RoomBlock;
import materia.machine.testing.RobotArmFixture.ArmTable;
import materia.machine.welding.WeldingEquipment;
import materia.machine.welding.WeldingEquipment.WeldingEquipmentData;
import materia.machine.welding.Weldment;
import materia.machine.welding.WorkClamp;

/** A mobile welding robot and an independently grounded workpiece on a narrow welding table. */
class MobileWelderCellFixture extends MachineAssembly {
  public static final ORIGIN:MobileBaseCellFixture.FloorPose = {x: -1500, y: -800, yaw: 0};
  public final robot:MobileWeldingRobotFixture;
  public final work:WeldingWorkpieceFixture;
  public final charger:BatteryCharger;
  public final tableTop:Float;

  public function new(tracking:Bool = false) {
    super();
    robot = MobileWeldingRobotFixture(null, null, null, tracking);
    work = WeldingWorkpieceFixture();
    final carrierRadius = Math.sqrt(Math.pow(robot.length, 2) + Math.pow(robot.width, 2)) / 2;
    final chargerRadius = Math.sqrt(Math.pow(BatteryCharger.DEFAULT_LENGTH,
      2) + Math.pow(BatteryCharger.DEFAULT_WIDTH, 2)) / 2;
    final dockStandoff = carrierRadius + chargerRadius + 300;
    charger = BatteryCharger(robot.battery.nominalVolts, 3000, dockStandoff);
    tableTop = RobotArmFixture.TABLE_TOP + MobileBaseFixture.DECK_Z + MobileBaseFixture.DECK_THICKNESS;
    group("Robot");
    include("robot", robot, MobileBaseCellFixture.floorFrame(ORIGIN));
    group("Room");
    addComponent("floor",
      RoomBlock(8000, 6000, 50, "painted steel", "Floor"),
      AssemblyFrames.translation(0, 0, -50));
    group("Workholding");
    addComponent("table", ArmTable(300, 900, tableTop), AssemblyFrames.translation(2000, 0, 0));
    group("Weldment");
    include("work", work);
    group("Charging");
    addComponent("charger", charger, AssemblyFrames.translation(ORIGIN.x, ORIGIN.y + dockStandoff, charger.height / 2));
    final desired:AssemblyFrame = AssemblyFrame(2000, -150, tableTop, 0, 0,
      Math.sin(Math.PI / 4), Math.cos(Math.PI / 4));
    final tableFrame = solvedPoses().get("table");
    if (tableFrame == null) throw "Mobile welder cell has no solved pose for table";
    final seat = AssemblyFrames.compose(AssemblyFrames.inverse(tableFrame),
      AssemblyFrames.compose(desired, memberConnectorFrame("work/basePlate", "base")));
    addMemberConnector("table", "weldmentSeat", seat);
    addMate("work-mount", "fixed", "table", "weldmentSeat", "work/basePlate", "base");
    addComponent("clamp", WorkClamp());
    addMemberConnector("work/basePlate",
      "clampSeat",
      AssemblyFrames.axial(WeldingCellFixture.CLAMP_X, WeldingCellFixture.CLAMP_Y,
      WeldingWorkpieceFixture.PLATE_THICKNESS));
    addMate("work-clamp", "fixed", "work/basePlate", "clampSeat", "clamp", "contact");
    connectPorts("work-lead", "robot", "workLead", "clamp", "lead");
    final control = robot.port("control", "robot");
    exposePort("control", control.instanceId, control.portName);
  }

  public function weldment():Weldment return work.weldment().prefixed("work/");
  public function equipment():WeldingEquipmentData return WeldingEquipment.of(this, [weldment()]);
}
