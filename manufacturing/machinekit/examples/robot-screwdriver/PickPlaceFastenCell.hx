import RobotArm.ArmTable;
import machinekit.control.DigitalSensor;
import machinekit.control.RobotController;
import machinekit.milling.FixtureBlock;
import machinekit.pneumatic.AirSupply;
import machinekit.robotics.DualArmGripperTool;
import machinekit.robotics.ParallelGripperSpec;
import machinekit.screwdriving.ScrewdriverBit;
import machinekit.standard.DeepGrooveBearing;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Separate handling and fastening controllers, with fixed tools and sensed tray pockets. */
class PickPlaceFastenCell extends ScrewdrivingCell {
  // Both coplanar grippers need clearance below the plate's bottom grasp datum.
  static inline final FIXTURE_LIFT_MM = 15.0;
  // Twice the IK position tolerance: release the free body above its CAD seat.
  static inline final RELEASE_CLEARANCE_MM = 0.2;
  public static inline final HANDLING_CONTROLLER = "handlingController";
  public static inline final FASTENING_CONTROLLER = "fasteningController";
  public static inline final PART_READY = "part-ready";
  public static inline final FASTENED = "fastened";
  public final handling:RobotArm;
  public final gripper:DualArmGripperTool;
  public final housingTray:PartTray;
  public final plateTray:PartTray;
  public final outfeedTray:PartTray;
  public private(set) var handlingPark:Array<Float> = [];
  final wiredPresenters:Map<String, Bool> = [];

  public function new() {
    super(new ScrewdriverBit(HexSocket(5), 45, 6, 0.05),
      0,
      DeepGrooveBearing.metric("6003"),
      false,
      false,
      30,
      15,
      180,
      -450,
      false,
      false,
      true,
      FIXTURE_LIFT_MM);
    var housing = work.flange.housing;
    gripper = new DualArmGripperTool(32,
      housing.face,
      60,
      16,
      false,
      12,
      6,
      null,
      new ParallelGripperSpec(32, work.plate.width, 60, 16, false, 12, 6));
    handling = new RobotArm(false, gripper);
    housingTray = new PartTray(1, 1, housing.face, housing.face, housing.face + 20, housing.face + 20, 0);
    plateTray = new PartTray(1, 1, work.plate.width, work.plate.width, work.plate.width + 20, work.plate.width + 20, 4);
    outfeedTray = new PartTray(1,
      1,
      work.plate.width,
      work.plate.width,
      work.plate.width + 20,
      work.plate.width + 20,
      8);
    replaceComponent("table", new ArmTable(800, 400, RobotArm.TABLE_TOP));
    group("Handling robot");
    include("handling",
      handling,
      new AssemblyFrame(-550, -450, 0, 0, 0, Math.sin(Math.PI / 4), Math.cos(Math.PI / 4)));
    // Keep a 25 mm gap from the fastening table while supporting all three tray footprints.
    group("Material handling");
    addComponent("handlingTable",
      new ArmTable(800, 350, RobotArm.TABLE_TOP), AssemblyFrames.translation(-400, -920, 0));
    include("housingTray", housingTray, AssemblyFrames.translation(-650, -850, RobotArm.TABLE_TOP));
    include("plateTray", plateTray, AssemblyFrames.translation(-400, -850, RobotArm.TABLE_TOP));
    include("outfeedTray", outfeedTray, AssemblyFrames.translation(-150, -850, RobotArm.TABLE_TOP));
    addMemberConnector("work/plate", "grasp", AssemblyFrames.alongY(0, 0, work.plate.thickness, 0, 0, 1));
    addMemberConnector("work/flange/housing", "grasp", AssemblyFrames.alongY(0, 0, housing.depth, 0, 0, 1));
    // The placement targets are bottom datums; the runtime preserves the measured grasp offset.
    addMemberConnector("table", "plateSeat", AssemblyFrames.translation(0, 20, workSeatZMm));
    addMemberConnector("work/plate", "housingSeat", AssemblyFrames.alongY(0, 0, work.plate.thickness, 0, 0, 1));
    // Keep release frames separate from the CAD seats used for measurements.
    addMemberConnector("table", "plateRelease", AssemblyFrames.translation(0, 20, workSeatZMm + RELEASE_CLEARANCE_MM));
    addMemberConnector("work/plate",
      "housingRelease",
      AssemblyFrames.alongY(0, 0, work.plate.thickness + RELEASE_CLEARANCE_MM, 0, 0, 1));
    addMemberConnector("outfeedTray/seat-r0-c0-x-1-y-1",
      "release",
      AssemblyFrames.compose(AssemblyFrames.translation(0, 0, RELEASE_CLEARANCE_MM),
      memberConnectorFrame("outfeedTray/seat-r0-c0-x-1-y-1", "seat")));
    group("Controls and services");
    addComponent(HANDLING_CONTROLLER, new RobotController(6, 5, 1, 4), AssemblyFrames.translation(-1100, -450, 0));
    addComponent(FASTENING_CONTROLLER, new RobotController(6, 9, 9, 0), AssemblyFrames.translation(-450, 200, 0));
    for (axis in 1...7) {
      connectPorts('handling-axis$axis', HANDLING_CONTROLLER, 'axis$axis', 'handling/driver$axis', "bus");
      connectPorts('fastening-axis$axis', FASTENING_CONTROLLER, 'axis$axis', 'arm/driver$axis', "bus");
    }
    for (index in 0...4) {
      connectPorts('handling-valve${index+1}',
        HANDLING_CONTROLLER,
        'valve${index+1}',
        index < 2 ? "handling/tool/valveA" : "handling/tool/valveB",
        index % 2 == 0 ? "coilA" : "coilB");
    }
    addComponent("handlingAir", new AirSupply(), AssemblyFrames.translation(-1100, -250, 0));
    connectPorts("handling-air", "handlingAir", "air", "handling", "compressedAir");
    connectPorts(PART_READY, HANDLING_CONTROLLER, "output1", FASTENING_CONTROLLER, "input1");
    connectPorts(FASTENED, FASTENING_CONTROLLER, "output1", HANDLING_CONTROLLER, "input1");
    presence("housing-present", "housingTray", housing.face, housing.depth + 5, 2, gripper.spec.fingerDepth);
    presence("plate-present", "plateTray", work.plate.width, work.plate.thickness + 5, 3, gripper.specB.fingerDepth);
    presence("outfeed-present",
      "outfeedTray", work.plate.width, work.plate.thickness + 5, 4, gripper.specB.fingerDepth);
    // Leave the middle of the plate edge clear for B's contact pad during unload.
    var fixtureHeadX = gripper.specB.fingerDepth / 2 + DigitalSensor.BODY_WIDTH / 2 + 5;
    addComponent("fixturePresenceRiser",
      new FixtureBlock(DigitalSensor.BODY_WIDTH, DigitalSensor.BODY_DEPTH, workSeatZMm - RobotArm.TABLE_TOP),
      AssemblyFrames.translation(fixtureHeadX, -500 - work.plate.width / 2 - 9, RobotArm.TABLE_TOP));
    addComponent("fixture-present",
      new DigitalSensor("presence"),
      AssemblyFrames.translation(fixtureHeadX, -500 - work.plate.width / 2 - 9, workSeatZMm));
    addPresence("fixture-present", "table/plateSeat", work.plate.thickness + 5);
    connectPorts("fixture-presence-input", "fixture-present", "signal", HANDLING_CONTROLLER, "input5");
    configureSupplies();
  }

  override public function configureSupplies():Void {
    var names =
      [for (entry in components()) if (entry.id.endsWith("/escapement")) entry.id.removeSuffix("/escapement")];
    std.Comparison.sort(names);
    for (name in names) {
      if (!wiredPresenters.exists(name)) {
        var terminal = [for (_ in wiredPresenters) true].length + 2;
        connectPorts(name + "-gate-control", FASTENING_CONTROLLER, 'output$terminal', name + "/escapement", "control");
        connectPorts(name + "-presence-input", name + "/part-present", "signal", FASTENING_CONTROLLER,
          'input$terminal');
        wiredPresenters.set(name, true);
      }
    }
  }

  function presence(name:String, tray:String, depth:Float, range:Float, input:Int, fingerDepth:Float):Void {
    var seat = connector(tray + "/slot-0-0");
    var parentPose = solvedPoses().get(seat.instanceId);
    if (parentPose == null) throw 'Missing solved pose for "${seat.instanceId}"';
    var frame = AssemblyFrames.compose(parentPose,
      memberConnectorFrame(seat.instanceId, seat.connectorName));
    // Keep the physical head outside the finger sweep; the sensed volume stays on the pocket datum.
    addComponent(name,
      new DigitalSensor("presence"),
      AssemblyFrames.translation(frame.x + fingerDepth / 2 + DigitalSensor.BODY_WIDTH / 2 + 5,
      frame.y - depth / 2 - 9,
      frame.z));
    addPresence(name, tray + "/slot-0-0", range);
    connectPorts(name + "-input", name, "signal", HANDLING_CONTROLLER, 'input$input');
  }

  override public function initializeState(state:cadkit.modeling.AssemblyState):Void {
    super.initializeState(state);
    var joints = [for (i in 1...7) 'handling/j$i'];
    var limits = [for (spec in handling.specs) {
      lower: spec.lower, upper: spec.upper
    }];
    var park = machinekit.robot.ToolAxisReach.solve(state,
      joints,
      limits,
      {x: -450, y: -850, z: 500},
      {x: 0, y: 0, z: -1},
      [for (spec in handling.specs) spec.initial],
      "handling/tool/gripperA/body",
      "tcp",
      {x: -1, y: 0, z: 0});
    if (park == null) throw "Handling arm has no reachable park clear of the fastening fixture";
    handlingPark = park;
    for (i in 0...park.length) state.setJoint(joints[i], park[i]);
  }
}
