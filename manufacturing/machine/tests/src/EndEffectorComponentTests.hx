import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cad.modeling.Vector;
import materia.cad.parametric.GeometricConnectors;
import eoat.SchmalzEndEffectorExample;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.MassProperties.MassSource;
import materia.machine.component.PortInterface;
import materia.machine.component.PortInterfaces;
import materia.machine.fluid.FluidManifold;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.fluid.pneumatic.PushInFitting;
import materia.machine.fluid.pneumatic.RoutedHose;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.robot.EndEffectorControls;
import materia.machine.robot.RobotScene;
import materia.machine.robotics.ArmGripperTool;
import materia.machine.robotics.BayonetChangerMaster;
import materia.machine.robotics.BayonetChangerTool;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.machine.robotics.DualArmGripperTool;
import materia.machine.robotics.FrameBar;
import materia.machine.robotics.ParallelGripper;
import materia.machine.robotics.ParallelGripperBody;
import materia.machine.robotics.ParallelGripperFinger;
import materia.machine.robotics.ParallelGripperJaw;
import materia.machine.robotics.ParallelGripperSpec;
import materia.machine.robotics.RobotFlange;
import materia.machine.robotics.ToolChangerMaster;
import materia.machine.robotics.ToolChangerTool;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.robot.execution.ProcessEventValue;
import materia.robot.manipulation.Grasp;
import materia.robot.manipulation.Grasp.GraspPlane;
import materia.robot.tool.GripperChannels;
import materia.spatial.Quat;
import materia.spatial.Vec3;

class EndEffectorComponentTests {
  static function ratedArea(cup:SuctionCup):Float
    return cup.effectiveAreaMm2 ?? throw "Suction cup has no rated area: " + cup.designation;

  public static function run():Void {
    final vendorCup = SuctionCup.model("10.01.01.11401");
    final vendorEjector = VacuumGenerator.model("10.02.01.00563");
    final vendorFitting = PushInFitting("10.08.02.00203");
    final cup30 = SuctionCup.model("10.01.01.11400");
    final cup50 = SuctionCup.model("10.01.01.11441");
    if (cup30.massProperties().mass >= vendorCup.massProperties().mass
      || cup50.massProperties().mass <= vendorCup.massProperties().mass || ratedArea(cup30)
      >= ratedArea(vendorCup) || ratedArea(cup50)
      <= ratedArea(vendorCup)) {
      throw "Catalog cup sizes must have distinct mass and rated area";
    }
    final sxtMaster = BayonetChangerMaster("10.07.13.00013");
    final sxtTool = BayonetChangerTool("10.07.13.00018");
    final masterHalf = sxtMaster.coupling();
    final toolHalf = sxtTool.coupling();
    if (masterHalf == null || toolHalf == null || masterHalf.key != toolHalf.key
      || !PortInterfaces.compatible(sxtMaster.port("airOut2").iface,
      sxtTool.port("airIn2").iface) || PortInterfaces.compatible(sxtMaster.port("airOut2").iface,
      sxtTool.port("airIn3").iface) || Math.abs(sxtMaster.massProperties().mass - 1.7) > 1e-9
      || Math.abs(sxtTool.massProperties().mass - 0.55)
      > 1e-9) {
      throw "Schmalz SXT pair has incorrect fit, channels or mass";
    }
    final hose = RoutedHose.stock("10.07.09.00001",
      [Vector(0, 0, 0), Vector(0, 0, 100), Vector(100, 0, 100)]);
    if (Math.abs(hose.lengthMm - 200) > 1e-9 || Math.abs(hose.massProperties().mass - 0.0022) > 1e-9
      || hose.bom.partNumber.indexOf("10.07.09.00001-L200") != 0 || !PortInterfaces.compatible(hose.port("input").iface,
      vendorFitting.port("hose").iface)) {
      throw "Cut hose must retain routed length, mass and tube fit";
    }
    final mismatch = MachineAssembly();
    mismatch.addComponent("fitting", vendorFitting);
    mismatch.addComponent("hose", hose);
    mismatch.exposePort("inlet", "fitting", "hose");
    mismatch.connectPorts("bad-fit", "fitting", "thread", "hose", "input");
    mismatch.validateStructure();
    var rejectedFit = false;
    try mismatch.validate() catch (error:Exception) rejectedFit = '$error'.contains("mismatched interfaces");
    if (!rejectedFit) throw "Mismatched physical service interfaces must fail validation";
    if (!PortInterfaces.compatible(vendorCup.port("vacuum").iface,
      vendorFitting.port("thread").iface) || PortInterfaces.compatible(Thread("G1/4-F"),
      Thread("G1/4-F")) || PortInterfaces.compatible(Thread("G1/4-F"),
      Thread("G1/8-M"))) {
      throw "Threaded vacuum connections need matching size and opposite sex";
    }
    if (vendorCup.codeOnly || vendorEjector.codeOnly || vendorFitting.codeOnly
      || !vendorCup.bom.description.contains("SAF 40") || !vendorEjector.bom.description.contains("SBP 05")
      || vendorCup.bom.material != "nitrile rubber NBR" || vendorEjector.bom.material != "plastic"
      || vendorFitting.bom.material != "brass" || vendorCup.bom.partNumber != "10.01.01.11401"
      || vendorEjector.bom.partNumber != "10.02.01.00563" || vendorFitting.bom.partNumber
      != "10.08.02.00203") {
      throw "Schmalz parts must retain catalog identity in the BOM";
    }
    if (Math.abs(ratedArea(vendorCup) - 1150) > 1e-9
      || Math.abs(vendorCup.massProperties().mass - 0.0136) > 1e-9
      || Math.abs(vendorEjector.massProperties().mass - 0.0075) > 1e-9 || Math.abs(vendorFitting.massProperties().mass
      - 0.015) > 1e-9) {
      throw "Schmalz force-derived area or declared masses are incorrect";
    }
    final example = SchmalzEndEffectorExample.build();
    if (example.validate().length != 0 || !example.upstreamChain("cup", "vacuum").join(" ← ").contains("fitting/thread")
      || example.billOfMaterials().lines().length != 6 || example.massPropertiesAtMount().unaccounted.length
      != 0) {
      throw "Schmalz EOAT must validate with a complete service chain, BOM and mass";
    }
    final master = ToolChangerMaster(2);
    final tool = ToolChangerTool(2);
    if (master.port("airOut2").name != "airOut2" || tool.port("airIn2").name != "airIn2" || master.port("lock").required
      != true || tool.port("signalIn").required != true) {
      throw "Changer channels or required ports are missing";
    }
    final gripper = ParallelGripper(ParallelGripperSpec(32, 50, 60, 12));
    final gripperHousing = [for (entry in gripper.components()) if (entry.id == "body") entry.component][0];
    final gripperFinger = [for (entry in gripper.components()) if (entry.id == "fingerLeft") entry.component][0];
    final fingerRecipe = gripperFinger.componentType();
    if (fingerRecipe == null) throw "A replaceable finger must have a saved component recipe";
    final rebuiltFinger = fingerRecipe.create(gripperFinger.values());
    if (!(rebuiltFinger is ParallelGripperFinger)) throw "Saved gripper fingers must rebuild as physical finger parts";
    final rebuiltFingerSpec = rebuiltFinger.spec;
    if (rebuiltFingerSpec.expectedPartWidth != 50
      || rebuiltFingerSpec.openingTravel != 12 || rebuiltFingerSpec.fingerDepth != gripper.spec.fingerDepth) {
      throw "A saved finger recipe must retain its gripper width and opening-derived envelope";
    }
    final toolJawAxis = AssemblyFrames.transformVector(gripperHousing.connector("tcp").frame, 1, 0, 0);
    final toolFingerAxis = AssemblyFrames.transformVector(gripperHousing.connector("tcp").frame, 0, 0, 1);
    final gripperState = materia.cad.modeling.AssemblyState(gripper.definition());
    final fingerPose = gripperState.worldPose("fingerLeft");
    final fingerTip = AssemblyFrames.transformPoint(fingerPose, 0, 0, gripper.spec.fingerLength);
    final tcpFrame = gripperState.worldConnector("body", "tcp");
    final gripperIssues:Array<String> = [];
    if (gripper.spec.totalJawTravel != 24) gripperIssues.push("jaw stroke");
    if (gripper.spec.fingerDepth != gripper.spec.bodyDepth) gripperIssues.push("pad depth");
    if (gripper.connector("tcp").connectorName != "tcp") gripperIssues.push("TCP exposure");
    if (Math.abs(gripperFinger.connector("mount").frame.z) > 1e-9) gripperIssues.push("finger mount frame");
    if (Math.abs(fingerTip.z - tcpFrame.z) > 1e-9) gripperIssues.push('finger/TCP gap ${fingerTip.z - tcpFrame.z}');
    if (Math.abs(toolJawAxis.x - 1) > 1e-9 || Math.abs(toolJawAxis.y) > 1e-9 || Math.abs(toolJawAxis.z)
      > 1e-9) {
      gripperIssues.push('jaw axis ${toolJawAxis.x},${toolJawAxis.y},${toolJawAxis.z}');
    }
    if (Math.abs(toolFingerAxis.x) > 1e-9 || Math.abs(toolFingerAxis.y) > 1e-9 || Math.abs(toolFingerAxis.z - 1)
      > 1e-9) {
      gripperIssues.push('finger axis ${toolFingerAxis.x},${toolFingerAxis.y},${toolFingerAxis.z}');
    }
    if (Math.abs((gripper.spec.expectedPartWidth + gripper.spec.openingTravel - gripper.spec.bodyWidth)
      / 2 - ParallelGripperSpec.HOUSING_SIDE_CLEARANCE) > 1e-9) {
      gripperIssues.push("housing clearance");
    }
    if (gripperHousing.port("open").kind != materia.machine.component.PortKind.Signal
      || gripperHousing.port("close").kind != materia.machine.component.PortKind.Signal) {
      gripperIssues.push("signal ports");
    }
    if (gripper.components().count(entry -> entry.id == "jawLeft"
      || entry.id == "jawRight") != 2) {
      gripperIssues.push("paired jaws");
    }
    if (gripperIssues.length
      > 0) {
      throw 'Pneumatic gripper assembly interface is incomplete: ${gripperIssues.join(", ")}';
    }
    final tendingSpec = ParallelGripperSpec(32, 60, 60, 16, {fingerDepth: 40, fingerWidth: 6});
    final tendingFinger = ParallelGripperFinger(tendingSpec, -1);
    final tendingFingerRecipe = tendingFinger.componentType();
    final tendingJaw = ParallelGripperJaw(tendingSpec, -1);
    final tendingJawRecipe = tendingJaw.componentType();
    if (tendingSpec.fingerDepth != 40 || tendingSpec.fingerDepth >= tendingSpec.bodyDepth
      || tendingSpec.fingerWidth != 6 || tendingFingerRecipe == null || tendingJawRecipe == null
      || cast(tendingFingerRecipe.create(tendingFinger.values()), ParallelGripperFinger).spec.fingerDepth != 40
      || cast(tendingFingerRecipe.create(tendingFinger.values()), ParallelGripperFinger).spec.fingerWidth != 6
      || Math.abs(tendingJawRecipe.create(tendingJaw.values()).connector("fingerSeat").frame.x
      - tendingJaw.connector("fingerSeat").frame.x)
      > 1e-9) {
      throw "Tending contact finger dimensions must survive saved part recipes";
    }
    final supportedGripper = ParallelGripper(ParallelGripperSpec(32, 60, 60, 16, {supportStep: true}));
    final leftFinger = [for (entry in supportedGripper.components()) if (entry.id == "fingerLeft") entry.component][0];
    final rightFinger =
      [for (entry in supportedGripper.components()) if (entry.id == "fingerRight") entry.component][0];
    final leftStep = CollisionHullFacet.of(leftFinger);
    final rightStep = CollisionHullFacet.of(rightFinger);
    if (leftStep == null || rightStep == null
      || leftStep.hulls.length != 2 || rightStep.hulls.length != 2 || !(leftFinger.massProperties().mass
      > gripper.components().filter(entry -> entry.id == "fingerLeft")[0].component
      .massProperties().mass)) {
      throw "A supported gripper needs separate convex pad and load-bearing step shapes";
    }
    var leftToeMinX = Math.POSITIVE_INFINITY;
    var rightToeMaxX = Math.NEGATIVE_INFINITY;
    var leftToeMinZ = Math.POSITIVE_INFINITY;
    var leftToeMaxZ = Math.NEGATIVE_INFINITY;
    for (index in 0...leftStep.hulls[1].length) {
      final coordinate = index % 3;
      final value = leftStep.hulls[1][index];
      if (coordinate == 0) leftToeMinX = Math.min(leftToeMinX, value);
      if (coordinate == 2) {
        leftToeMinZ = Math.min(leftToeMinZ, value);
        leftToeMaxZ = Math.max(leftToeMaxZ, value);
      }
    }
    for (valueIndex in 0...rightStep.hulls[1].length) {
      if (valueIndex % 3 == 0) {
        rightToeMaxX = Math.max(rightToeMaxX,
          rightStep.hulls[1][valueIndex]);
      }
    }
    if (leftToeMinX <= 0 || rightToeMaxX >= 0 || Math.abs(leftToeMinZ - 60) > 1e-9
      || Math.abs(leftToeMaxZ - (60 + ParallelGripperSpec.FINGER_SUPPORT_STEP_PROJECTION))
      > 1e-9) {
      throw "The mirrored support steps must extend inward beneath the fingertip plane";
    }
    final gripperBody = ParallelGripperBody(ParallelGripperSpec(32, 50, 60, 12));
    final customBody = ParallelGripperBody(ParallelGripperSpec(32, 70, 60, 16, {fingerDepth: 46, fingerWidth: 6}));
    final customRecipe = customBody.componentType();
    if (customRecipe == null) throw "Gripper housing needs a saved component recipe";
    final restoredBody = cast(customRecipe.create(customBody.values()), ParallelGripperBody);
    if (restoredBody.spec.fingerWidth != 6 || restoredBody.spec.fingerDepth != 46)
      throw "Gripper housing reconstruction must preserve the custom contact-pad dimensions";
    final restoredGrips =
      [for (facet in restoredBody.facets()) if ((facet is materia.machine.robotics.GripFacet)) cast(facet,
      materia.machine.robotics.GripFacet)];
    if (restoredGrips.length != 1 || restoredGrips[0].fingerPadTorsionalFrictionMm != 4.5)
      throw "A saved 6 mm pad must retain its 1.5-times-half-width torsional friction, not the 8 mm default";
    final gripperTool = ArmGripperTool(32, 50, 60, 12).build(RobotFlange(50));
    final gripperControls = EndEffectorControls.derive(gripperTool, "tool");
    if (gripperControls.grippers.length != 1 || gripperControls.grippers[0].sensor != "tool/gripper/gripped"
      || gripperControls.gripperChannel(gripperControls.grippers[0].member) != "tool/gripper/body.close"
      || gripperControls.grippers[0].minimumPartWidthMm != 38 || gripperControls.grippers[0].maximumPartWidthMm != 62
      || gripperControls.grippers[0].fingerPadFrictionCoefficient
      != ParallelGripperSpec.FINGER_PAD_FRICTION_COEFFICIENT) {
      throw "Arm gripper tool must publish its logical command and physical jaw switch";
    }
    final gripperSceneTools = RobotScene.robotTools(gripperTool, "tool");
    if (gripperSceneTools.length != 1 || gripperSceneTools[0].kind != "gripper"
      || gripperSceneTools[0].contact.occurrence != "tool/gripper/body" || gripperSceneTools[0].sensor
      != "tool/gripper/gripped") {
      throw "Robot scene must bind the physical TCP, close channel and jaw switch";
    }
    final gripperChannel = gripperControls.gripperChannel(gripperControls.grippers[0].member);
    if (gripperChannel == null) throw "Missing gripper channel";
    final logicalGripper = GripperChannels(gripperChannel);
    final logicalDeclaration = logicalGripper.declarations()[0];
    final safeOpen = switch logicalDeclaration.safeValue {
      case Digital(value):
        !value;
      case _:
        false;
    };
    if (logicalDeclaration.id != "tool/gripper/body.close" || !safeOpen || !logicalDeclaration.keepOnStop)
      throw "Gripper command must default open on a fault and retain a grasp through an ordinary stop";
    final faces:Array<GraspPlane> = [
      GraspPlane(origin: Vec3(-30, 0, 15), normal: Vec3(-1, 0, 0)),
      GraspPlane(origin: Vec3(30, 0, 15), normal: Vec3(1, 0, 0)),
      GraspPlane(origin: Vec3(0, -25, 15), normal: Vec3(0, -1, 0)),
      GraspPlane(origin: Vec3(0, 25, 15), normal: Vec3(0, 1, 0)),
      GraspPlane(origin: Vec3(0, 0, 0), normal: Vec3(0, 0, -1)),
      GraspPlane(origin: Vec3(0, 0, 30), normal: Vec3(0, 0, 1))
    ];
    final hull:Array<Vec3> = [];
    for (x in [-30.0, 30.0]) {
      for (y in [-25.0, 25.0]) {
        for (z in [0.0, 30.0]) hull.push(Vec3(x, y, z));
      }
    }
    final grasp = Grasp.find(faces, hull, Vec3(0, 0, 1), {
      minimumWidthMm: 44,
      nominalWidthMm: 60,
      maximumWidthMm: 76,
      fingerLengthMm: 60
    });
    final jawAxis = grasp.toolRotation.rotate(Vec3(1, 0, 0));
    final fingerAxis = grasp.toolRotation.rotate(Vec3(0, 0, 1));
    if (Math.abs(grasp.widthMm - 60) > 1e-6
      || Math.abs(grasp.contact.z) > 1e-6 || Math.abs(jawAxis.x - 1) > 1e-6 || Math.abs(fingerAxis.z + 1)
      > 1e-6) {
      throw "Grasp must choose nominal opposing faces and put the inserted finger TCP at the far-side plane, pointing into the blank";
    }
    final sideGrasp = Grasp.find(faces, hull, Vec3(0, 1, 0), {
      minimumWidthMm: 44,
      nominalWidthMm: 60,
      maximumWidthMm: 76,
      fingerLengthMm: 60
    }, Vec3(1, 0, 0));
    final sideJawAxis = sideGrasp.toolRotation.rotate(Vec3(1, 0, 0));
    final sideFingerAxis = sideGrasp.toolRotation.rotate(Vec3(0, 0, 1));
    if (Math.abs(sideGrasp.widthMm - 60) > 1e-6 || Math.abs(sideGrasp.contact.y + 25) > 1e-6
      || Math.abs(sideJawAxis.x - 1) > 1e-6 || Math.abs(sideFingerAxis.y + 1)
      > 1e-6) {
      throw "Side-entry grasp must preserve the jaw axis and point the fingers into the blank";
    }
    // A tool roll must remain a spin at the grasp even when the workpiece has settled at a tilt.
    for (selected in [grasp, sideGrasp]) {
      for (tilt in [
        Quat.identity(),
        Quat.fromAxisAngle(Vec3(1, 2, 0), 0.055),
        Quat.fromAxisAngle(Vec3(1, -2, 3), 0.6)
      ]) {
        final approach = tilt.rotate(selected.approachAxis);
        final base = tilt.multiply(selected.toolRotation);
        for (roll in [0.0, Math.PI / 2, -Math.PI / 2, Math.PI]) {
          final rolled = Grasp.rolledOrientation(base, approach, roll);
          if (rolled.rotate(Vec3(0, 0, 1)).dot(approach) > -1 + 1e-9
            || Math.abs(rolled.rotate(Vec3(1, 0, 0)).dot(approach)) > 1e-9) {
            throw "Tool roll tilted the fingers away from the live grasp normal";
          }
        }
        final reversed = Grasp.rolledOrientation(base, approach, Math.PI).rotate(Vec3(1, 0, 0));
        if (reversed.dot(base.rotate(Vec3(1, 0, 0))) > -1 + 1e-9)
          throw "A half turn must reverse the jaw axis without changing the insertion axis";
      }
    }
    var noFit = false;
    try Grasp.find(faces, hull, Vec3(0, 0, 1), {
      minimumWidthMm: 61,
      nominalWidthMm: 65,
      maximumWidthMm: 70,
      fingerLengthMm: 60
    }) catch (_:Exception) noFit = true;
    if (!noFit) throw "Grasp planner accepted a blank outside the jaw opening range";
    final squareFaces:Array<GraspPlane> = [
      GraspPlane(origin: Vec3(-30, 0, 15), normal: Vec3(-1, 0, 0)),
      GraspPlane(origin: Vec3(30, 0, 15), normal: Vec3(1, 0, 0)),
      GraspPlane(origin: Vec3(0, -30, 15), normal: Vec3(0, -1, 0)),
      GraspPlane(origin: Vec3(0, 30, 15), normal: Vec3(0, 1, 0)),
      GraspPlane(origin: Vec3(0, 0, 0), normal: Vec3(0, 0, -1)),
      GraspPlane(origin: Vec3(0, 0, 30), normal: Vec3(0, 0, 1))
    ];
    final squareHull:Array<Vec3> = [];
    for (x in [-30.0, 30.0]) {
      for (y in [-30.0, 30.0]) {
        for (z in [0.0, 30.0]) squareHull.push(Vec3(x, y, z));
      }
    }
    final preferred = Grasp.find(squareFaces, squareHull, Vec3(0, 0, 1), {
      minimumWidthMm: 44,
      nominalWidthMm: 60,
      maximumWidthMm: 76,
      fingerLengthMm: 60
    }, Vec3(1, 0, 0));
    if (Math.abs(preferred.widthAxis.x - 1.0)
      > 1e-9) {
      throw "An equal-width grasp must use the cell's preferred jaw axis";
    }
    final measuredBox = materia.machine.component.PartRecordings.evaluate(b -> b.block(60, 50, 30));
    final measuredFaces = GeometricConnectors.planarFaces(GeometricConnectors.describeFaces(measuredBox.shape));
    measuredBox.close();
    if (measuredFaces.length != 6) throw "Saved CAD face descriptors must decode as typed planar faces";
    final dualTool = DualArmGripperTool(32, 60, 60, 16);
    final mixedTool = DualArmGripperTool(32,
      50,
      60,
      16,
      {
        fingerDepth: 20,
        fingerWidth: 6,
        secondSpec: ParallelGripperSpec(25, 90, 45, 12, {fingerDepth: 15, fingerWidth: 6})
      });
    final mixedEffector = mixedTool.build(RobotFlange(50));
    final mixedTools = RobotScene.robotTools(mixedEffector, "tool");
    final mixedA = [for (entry in mixedTools) if (entry.channel == "tool/gripperA/body.close") entry.gripper][0];
    final mixedB = [for (entry in mixedTools) if (entry.channel == "tool/gripperB/body.close") entry.gripper][0];
    if (mixedA == null || mixedB == null || mixedA.nominalPartWidthMm != 50
      || mixedB.nominalPartWidthMm != 90 || mixedA.fingerLengthMm != 60 || mixedB.fingerLengthMm
      != 45) {
      throw "Independently commissioned grippers must preserve their distinct physical width feedback";
    }
    final dualEffector = dualTool.build(RobotFlange(50));
    final dualControls = EndEffectorControls.derive(dualEffector, "tool");
    final dualPoses = dualEffector.solvedPoses();
    final dualA = dualPoses.get("gripperA/body");
    final dualB = dualPoses.get("gripperB/body");
    if (dualA == null || dualB == null) throw "Dual gripper adapter lost one of its two mounted bodies";
    if (dualControls.grippers.length != 2 || dualControls.gripperChannel("gripperA/body") != "tool/gripperA/body.close"
      || dualControls.gripperChannel("gripperB/body")
      != "tool/gripperB/body.close") {
      throw "Dual gripper controls must derive two independently supplied close channels";
    }
    final dualSceneTools = RobotScene.robotTools(dualEffector, "tool");
    if (dualSceneTools.length != 2
      || dualSceneTools[0].channel != "tool/gripperA/body.close" || dualSceneTools[1].channel
      != "tool/gripperB/body.close") {
      throw "Robot scene must expose both supplied gripper controls";
    }
    final stationX = dualA.x - dualB.x;
    final stationY = dualA.y - dualB.y;
    final stationDistance = Math.sqrt(stationX * stationX + stationY * stationY);
    if (Math.abs(dualA.z - dualB.z) > 1e-6 || Math.abs(stationDistance - 2 * dualTool.mountOffsetMm)
      > 1e-6) {
      throw "Dual grippers must sit at opposing stations in the adapter plate plane";
    }
    final mountedArm = CobotArm(Reach850, ArmGripperTool(32, 60, 60, 16, true));
    final armCell = MachineAssembly();
    armCell.include("arm", mountedArm);
    armCell.addComponent("airSupply", AirSupply(), AssemblyFrames.translation(1200, -500, 0));
    armCell.connectPorts("gripper-air", "airSupply", "air", "arm", "compressedAir");
    final mountedTool = mountedArm.tool;
    if (mountedTool == null) throw "Cobot gripper assembly has no tool";
    final baseGripperArtifact = AssemblyPreview.scene(armCell, "physical-gripper-tool");
    final gripperArtifact:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: baseGripperArtifact.extensions,
      lengthUnit: baseGripperArtifact.lengthUnit,
      metresPerUnit: baseGripperArtifact.metresPerUnit,
      parts: baseGripperArtifact.parts,
      assemblyDefinition: baseGripperArtifact.assemblyDefinition,
      assemblyState: baseGripperArtifact.assemblyState,
      presentation: baseGripperArtifact.presentation,
      recipeDocument: baseGripperArtifact.recipeDocument,
      recipeDiagnostics: baseGripperArtifact.recipeDiagnostics,
      machining: baseGripperArtifact.machining,
      mobileBase: baseGripperArtifact.mobileBase,
      missions: baseGripperArtifact.missions,
      robotTools: RobotScene.robotTools(mountedTool, "arm/tool"),
      robotSensors: baseGripperArtifact.robotSensors,
      machineMotion: baseGripperArtifact.machineMotion,
      controllers: baseGripperArtifact.controllers,
      signals: baseGripperArtifact.signals,
      project: baseGripperArtifact.project,
      printing: baseGripperArtifact.printing,
      wireCutting: baseGripperArtifact.wireCutting
    };
    final restoredGripper = SceneArtifact.decode(SceneArtifact.encode(gripperArtifact));
    final restoredTools = restoredGripper.robotTools;
    if (restoredTools == null || restoredTools.length
      != 1) {
      throw "Physical gripper tool capability must survive scene artifact validation and round trip";
    }
    final restoredTool = restoredTools[0];
    final restoredCapability = restoredTool.gripper;
    if (restoredTool.kind != "gripper" || restoredCapability == null || restoredTool.sensor
      != "arm/tool/gripper/gripped"
      || restoredCapability.fingerPadFrictionCoefficient != ParallelGripperSpec.FINGER_PAD_FRICTION_COEFFICIENT) {
      throw "Physical gripper tool capability must survive scene artifact validation and round trip";
    }
    final savedAssemblyDefinition = restoredGripper.assemblyDefinition;
    if (savedAssemblyDefinition == null) throw "Physical gripper round trip lost its assembly definition";
    final savedLeftFinger = [for (entry in savedAssemblyDefinition.definitions) if (entry.id
      == "arm/tool/gripper/fingerLeft") entry][0];
    final savedRightFinger = [for (entry in savedAssemblyDefinition.definitions) if (entry.id
      == "arm/tool/gripper/fingerRight") entry][0];
    if (savedLeftFinger.collisionHulls == null || savedRightFinger.collisionHulls == null
      || savedLeftFinger.collisionHulls.length != 2 || savedRightFinger.collisionHulls.length
      != 2) {
      throw "Scene artifact round trips must retain both convex support-step collision pieces per finger";
    }
    final convertedTool = AssemblySimulationBridge.toRobotModel(savedAssemblyDefinition,
      AssemblyPhysicalPartView.fromSceneArtifact(restoredGripper),
      restoredGripper.assemblyState);
    if (convertedTool.jointInterfaces.count(pair -> (pair.first == "arm/tool/gripper/body"
      && pair.second == "arm/tool/gripper/rod")
      || (pair.first == "arm/tool/gripper/rod" && pair.second == "arm/tool/gripper/body"))
      != 1) {
      throw "A gripper's piston rod and housing are recognized as its prismatic mechanical interface";
    }
    if (convertedTool.jointInterfaces.count(pair -> (pair.first == "arm/tool/valve" && pair.second
      == "arm/tool/gripper/rod") || (pair.first == "arm/tool/gripper/rod" && pair.second == "arm/tool/valve"))
      != 1) {
      throw "A valve mounted on the cylinder body is recognized against the moving piston rod";
    }
    final suppliedGripper = MachineAssembly();
    suppliedGripper.includeAsGroup("Tool", "tool", gripperTool);
    suppliedGripper.withGroup("Air supply",
      () -> suppliedGripper.addComponent("airSupply", AirSupply()));
    suppliedGripper.addMate("air-source-mount", "fixed", "tool/plate", "robot", "airSupply", "mount");
    suppliedGripper.connectPorts("tool-air", "airSupply", "air", "tool", "compressedAir");
    if (suppliedGripper.validate().length != 0) throw "Pneumatic gripper and routed hoses do not validate";
    final gripperModel = materia.cad.modeling.AssemblyModel("mm");
    suppliedGripper.addTo(gripperModel, "");
    final gripperDefinition = gripperModel.definition("physical-gripper");
    final compiledActuators = gripperDefinition.actuators ?? [];
    if (compiledActuators.length
      != 1) {
      throw "Arm gripper must compile its actual cylinder force through the routed valve circuit";
    }
    final physicalDrive = compiledActuators[0];
    final pneumatic = physicalDrive.cylinder;
    final force = physicalDrive.maxEffort;
    if (pneumatic == null || force == null || Math.abs(force - gripper.spec.ratedGripForce)
      > 1e-6) {
      throw "Arm gripper must compile its actual cylinder force through the routed valve circuit";
    }
    final normallyToA = switch pneumatic.control {
      case Pneumatic(_, value, _): value;
      case _: throw "Expected pneumatic cylinder control";
    };
    if (pneumatic.channelA != "tool/valve/coilA" || pneumatic.channelB != "tool/valve/coilB" || normallyToA
      || pneumatic.extendSign != 1 || pneumatic.stroke != gripper.spec.jawTravel() || pneumatic.pressurePa
      != 600000) {
      throw "Gripper close must extend the cylinder, with the double valve resting at its open outlet";
    }
    final switches = gripperDefinition.sensors ?? [];
    final gripSwitch = [for (sensor in switches) if (sensor.id == "tool/gripper/gripped") sensor];
    final emptySwitch = [for (sensor in switches) if (sensor.id == "tool/gripper/jaw-closed-empty") sensor];
    final openSwitch = [for (sensor in switches) if (sensor.id == "tool/gripper/jaw-open") sensor];
    if (gripSwitch.length != 1 || emptySwitch.length != 1
      || openSwitch.length != 1 || gripSwitch[0].joint != physicalDrive.joint
      || openSwitch[0].joint != physicalDrive.joint) {
      throw "Jaw feedback must distinguish the expected blank width from an empty full-stroke close";
    }
    final gripLower = gripSwitch[0].windowLower;
    final gripUpper = gripSwitch[0].windowUpper;
    final emptyLower = emptySwitch[0].windowLower;
    final emptyUpper = emptySwitch[0].windowUpper;
    final openUpper = openSwitch[0].windowUpper;
    final expectedGripWindow = gripper.spec.grippedTravelWindow();
    if (gripLower == null || gripUpper == null || emptyLower == null
      || emptyUpper == null || openUpper == null || Math.abs(gripLower - expectedGripWindow.lower) > 1e-9
      || Math.abs(gripUpper - expectedGripWindow.upper) > 1e-9 || gripLower <= 0.0
      || gripUpper >= gripper.spec.jawTravel() || gripLower - openUpper < ParallelGripperSpec.SWITCH_EDGE_CLEARANCE
      || emptyLower - gripUpper < ParallelGripperSpec.SWITCH_EDGE_CLEARANCE || gripUpper
      >= emptyUpper) {
      throw "Jaw feedback must span supported part widths while excluding open and empty end-switch bands";
    }
    final components:Array<MachineComponent> = [
      master,
      tool,
      gripperBody,
      FrameBar(30, 20, 90),
      FluidManifold(Pneumatic, 2),
      VacuumGenerator(),
      SuctionCup(25, 18)
    ];
    final ratedCup = SuctionCup(40, 18, 1000, 5);
    final ratedGenerator = VacuumGenerator(60);
    if (ratedCup.effectiveAreaMm2 != 1000 || ratedCup.ratedMomentNm != 5
      || ratedGenerator.ratedVacuumKpa != 60 || ratedCup.designation == SuctionCup(40,
      18).designation || ratedGenerator.designation
      == VacuumGenerator().designation) {
      throw "Rated suction components must retain distinct design data";
    }
    var rejected = false;
    try SuctionCup(40, 18, 2000) catch (_:Exception) rejected = true;
    if (!rejected) throw "Suction cup accepted an effective area larger than its face";
    for (component in components) {
      final properties = component.massProperties();
      if (properties.mass <= 0
        || properties.inertia == null) {
        throw 'Missing geometry-derived mass for ${component.designation}';
      }
      // From the drawing, or from the simplified solid that stands in for it (`massGeometry`).
      switch properties.source {
        case Computed(Preview):
        case Modelled:
        case _:
          throw 'Mass is not computed from geometry for ${component.designation}';
      }
    }
  }
}
