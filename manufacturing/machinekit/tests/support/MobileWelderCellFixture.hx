package machinekit.testing;

import machinekit.assembly.MachineAssembly;
import machinekit.power.BatteryCharger;
import machinekit.testing.MobileBaseCellFixture.RoomBlock;
import machinekit.testing.RobotArmFixture.ArmTable;
import machinekit.welding.WeldingEquipment;
import machinekit.welding.WeldingEquipment.WeldingEquipmentData;
import machinekit.welding.Weldment;
import machinekit.welding.WorkClamp;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** A mobile welding robot and an independently grounded workpiece on a narrow welding table. */
class MobileWelderCellFixture extends MachineAssembly {
  public static final ORIGIN:MobileBaseCellFixture.FloorPose = {x: -1500, y: -800, yaw: 0};
  public final robot:MobileWeldingRobotFixture;
  public final work:WeldingWorkpieceFixture;
  public final charger:BatteryCharger;
  public final tableTop:Float;

  public function new(tracking:Bool = false) {
    super();
    robot = new MobileWeldingRobotFixture(null, null, null, tracking);
    work = new WeldingWorkpieceFixture();
    var carrierRadius = Math.sqrt(Math.pow(robot.length, 2) + Math.pow(robot.width, 2)) / 2;
    var chargerRadius = Math.sqrt(Math.pow(BatteryCharger.DEFAULT_LENGTH,
      2) + Math.pow(BatteryCharger.DEFAULT_WIDTH, 2)) / 2;
    var dockStandoff = carrierRadius + chargerRadius + 300;
    charger = new BatteryCharger(robot.battery.nominalVolts, 3000, dockStandoff);
    tableTop = RobotArmFixture.TABLE_TOP + MobileBaseFixture.DECK_Z + MobileBaseFixture.DECK_THICKNESS;
    group("Robot");
    include("robot", robot, MobileBaseCellFixture.floorFrame(ORIGIN));
    group("Room");
    addComponent("floor",
      new RoomBlock(8000, 6000, 50, "painted steel", "Floor"),
      AssemblyFrames.translation(0, 0, -50));
    group("Workholding");
    addComponent("table", new ArmTable(300, 900, tableTop), AssemblyFrames.translation(2000, 0, 0));
    group("Weldment");
    include("work", work);
    group("Charging");
    addComponent("charger", charger, AssemblyFrames.translation(ORIGIN.x, ORIGIN.y + dockStandoff, charger.height / 2));
    var desired:AssemblyFrame = new AssemblyFrame(2000, -150, tableTop, 0, 0,
      Math.sin(Math.PI / 4), Math.cos(Math.PI / 4));
    var tableFrame = solvedPoses().get("table");
    if (tableFrame == null) throw "Mobile welder cell has no solved pose for table";
    var seat = AssemblyFrames.compose(AssemblyFrames.inverse(tableFrame),
      AssemblyFrames.compose(desired, memberConnectorFrame("work/basePlate", "base")));
    addMemberConnector("table", "weldmentSeat", seat);
    addMate("work-mount", "fixed", "table", "weldmentSeat", "work/basePlate", "base");
    addComponent("clamp", new WorkClamp());
    addMemberConnector("work/basePlate",
      "clampSeat",
      AssemblyFrames.axial(WeldingCellFixture.CLAMP_X, WeldingCellFixture.CLAMP_Y,
      WeldingWorkpieceFixture.PLATE_THICKNESS));
    addMate("work-clamp", "fixed", "work/basePlate", "clampSeat", "clamp", "contact");
    connectPorts("work-lead", "robot", "workLead", "clamp", "lead");
    var control = robot.port("control", "robot");
    exposePort("control", control.instanceId, control.portName);
  }

  public function weldment():Weldment return work.weldment().prefixed("work/");
  public function equipment():WeldingEquipmentData return WeldingEquipment.of(this, [weldment()]);
}
