package machinekit.testing;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.assembly.MachineAssembly;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.testing.RobotArmFixture.ArmBlock;
import machinekit.testing.RobotArmFixture.ArmTable;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** A block standing on the floor (z=0), centred on its origin: a wall, shelf, pillar or dock. */
class RoomBlock extends MachineComponent {
  public final length:Float;
  public final width:Float;
  public final height:Float;

  public function new(length:Float, width:Float, height:Float, material:String, name:String) {
    if (!(length > 0) || !(width > 0) || !(height > 0)) throw "Room block needs positive dimensions";
    super('${name.toUpperCase()}-${Dimension.format(length)}x${Dimension.format(width)}x${Dimension.format(height)}',
      name,
      material,
      true);
    this.length = length;
    this.width = width;
    this.height = height;
    addFacet(new machinekit.component.ProcurementIntent(NotSupplied));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function revisionFingerprint():Null<String> {
    var number = machinekit.component.ComponentNumberKey.encode;
    return machinekit.component.BomRevision.fingerprint([
      "RoomBlock",
      materialSpec(),
      number(length),
      number(width),
      number(height)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.boxBetween(-length / 2, length / 2, -width / 2, width / 2, 0, height), "Block");
}

/** A pose on the floor in millimetres and radians. */
typedef FloorPose = {x:Float, y:Float, yaw:Float};

/** One step of the cell's round: drive to a pose, pick the workpiece, or place it on a table's seat. */
enum CellStep {
  GoTo(pose:FloorPose);
  Pick(part:String, grasp:String);
  Place(table:String, seat:String);
}

/** The mobile manipulator at work in a small walled room. */
class MobileBaseCellFixture extends MachineAssembly {
  public static inline final ROOM_LENGTH:Float = 5000;
  public static inline final ROOM_WIDTH:Float = 4000;
  public static inline final WALL:Float = 100;
  public static inline final WALL_HEIGHT:Float = 400;
  public static inline final FLOOR:Float = 50;

  public static final ORIGIN:FloorPose = {x: -1500, y: -1000, yaw: 0};
  public static final AT_NORTH:FloorPose = {x: 800, y: 1000, yaw: Math.PI / 2};
  public static final AT_EAST:FloorPose = {x: 1450, y: -800, yaw: 0};
  public static final AT_DOCK:FloorPose = {x: -1750, y: 1000, yaw: Math.PI};
  public static final GOALS:Array<FloorPose> = [AT_NORTH, AT_EAST, AT_DOCK];
  public static final ROUND:Array<CellStep> = [
    GoTo(AT_NORTH),
    Pick("workpiece", "top"),
    GoTo(AT_EAST),
    Place("tableEast", "placeSeat"),
    Pick("workpiece", "top"),
    GoTo(AT_NORTH),
    Place("tableNorth", "placeSeat"),
    GoTo(AT_DOCK)
  ];
  public static final TABLE_TOP:Float = RobotArmFixture.TABLE_TOP
    + RobotArmFixture.PAD_HEIGHT + MobileBaseFixture.DECK_Z + MobileBaseFixture.DECK_THICKNESS;

  public final robot = new MobileBaseFixture(new RobotArmFixture(false));

  public function new() {
    super();
    group("Robot");
    include("robot", robot, floorFrame(ORIGIN));
    exposePort("compressedAir", "robot/arm/tool/ejector", "air");
    group("Room");
    var hx = ROOM_LENGTH / 2, hy = ROOM_WIDTH / 2;
    var wallX = new RoomBlock(ROOM_LENGTH + 2 * WALL, WALL, WALL_HEIGHT, "painted steel", "Wall");
    var wallY = new RoomBlock(WALL, ROOM_WIDTH, WALL_HEIGHT, "painted steel", "Wall");
    addComponent("floor",
      new RoomBlock(ROOM_LENGTH + 2 * WALL, ROOM_WIDTH + 2 * WALL, FLOOR, "painted steel", "Floor"),
      AssemblyFrames.translation(0, 0, -FLOOR));
    addComponent("wallNorth", wallX, AssemblyFrames.translation(0, hy + WALL / 2, 0));
    addComponent("wallSouth", wallX, AssemblyFrames.translation(0, -hy - WALL / 2, 0));
    addComponent("wallEast", wallY, AssemblyFrames.translation(hx + WALL / 2, 0, 0));
    addComponent("wallWest", wallY, AssemblyFrames.translation(-hx - WALL / 2, 0, 0));
    group("Workholding");
    table("tableNorth", 800, 500, AT_NORTH);
    table("tableEast", 500, 800, AT_EAST);
    var seat = seatAhead(AT_NORTH);
    addComponent("workpiece",
      new ArmBlock(RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_HEIGHT,
      "birch plywood",
      "Workpiece", true),
      AssemblyFrames.translation(seat.x, seat.y, TABLE_TOP));
    addComponent("pillar",
      new RoomBlock(300, 300, 1000, "painted steel", "Pillar"),
      AssemblyFrames.translation(0, 0, 0));
    addComponent("dock", new RoomBlock(200, 500, 300, "plastic", "Dock"), AssemblyFrames.translation(-2350, 1000, 0));
  }

  function table(id:String, width:Float, depth:Float, at:FloorPose):Void {
    var ahead = width < depth ? width : depth;
    var c = Math.cos(at.yaw), s = Math.sin(at.yaw);
    var centre = REACH - SEAT_INSET + ahead / 2;
    var x = at.x + c * centre, y = at.y + s * centre;
    addComponent(id, new ArmTable(width, depth, TABLE_TOP), AssemblyFrames.translation(x, y, 0));
    var seat = seatAhead(at);
    addMemberConnector(id, "placeSeat", AssemblyFrames.axial(seat.x - x, seat.y - y, TABLE_TOP));
  }

  public static inline final REACH:Float = 600;
  public static inline final SEAT_INSET:Float = 100;

  public static function seatAhead(at:FloorPose):{x:Float, y:Float} return {
    x: at.x + Math.cos(at.yaw) * (MobileBaseFixture.PAYLOAD_X + REACH),
    y: at.y + Math.sin(at.yaw) * (MobileBaseFixture.PAYLOAD_X + REACH)
  };

  public static function floorFrame(pose:FloorPose):AssemblyFrame return new AssemblyFrame(pose.x, pose.y, 0, 0, 0,
    Math.sin(pose.yaw / 2), Math.cos(pose.yaw / 2));
}
