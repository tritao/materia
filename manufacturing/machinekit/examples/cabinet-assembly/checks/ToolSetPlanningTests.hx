import cadkit.modeling.AssemblyState;
import machinekit.assembly.MachineAssembly;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Quat;

/** Declared changer mounts and fitted tool frames, without BRep or dynamics. */
class ToolSetPlanningTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function run():Void {
    var product = new CabinetProduct(), work = product.controllerMountingAssembly();
    var placed = new AssemblyState(work.definition()),
      origin = AssemblyFrames.translation(0, -500, CabinetPlacementCell.TABLE_Z - 12);
    for (selected in ["gripper", "driver"]) {
      var provider = new CabinetToolSet(selected),
        arm = new CobotArm(Reach850, provider),
        assembly = new MachineAssembly();
      assembly.include("arm", arm, AssemblyFrames.translation(0, 0, CabinetPlacementCell.TABLE_Z - 20));
      var definition = assembly.definition(), state = new AssemblyState(definition);
      for (i in 0...6) state.setJoint('arm/j${i+1}', arm.ready()[i]);
      var configuration = arm.tool;
      if (configuration == null) throw "Changer configuration lost its fitted tool";
      var mount = configuration.mountReference();
      var upstream = selected == "driver" ? configuration.upstream("tool/payload/driver/body",
        "power") : configuration.upstream("tool/payload/valve", "P");
      check(upstream.external && upstream.port.instanceId == "robot/master"
        && upstream.port.portName == (selected == "driver" ? "powerIn" : "airIn1"),
        "Selected payload services must cross the declared typed changer channels");
      check(mount.instanceId == "robot/plate", "Cobot must accept the actual nested changer mount");
      var flange = state.worldConnector("arm/toolFlange", "face"),
        actualMount = state.worldConnector("arm/tool/" + mount.instanceId, mount.connectorName);
      check(distance(flange, actualMount) < 1e-8, "Declared EOAT mount must coincide with the actual flange");
      var master = state.worldConnector("arm/tool/robot/master", "tool"),
        half = state.worldConnector("arm/tool/tool/half", "master");
      check(distance(master, half) < 1e-8 && angle(master, half) < 1e-7, "Actual changer mating frames must coincide");
      var tools = machinekit.robot.RobotScene.robotTools(configuration, "arm/tool");
      var scene:materia.project.SceneArtifact.SceneArtifactData = {
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: [],
        assemblyDefinition: definition,
        assemblyState: state.record(),
        robotTools: tools
      };
      var robot = new CabinetPlanningRobot(scene), targets:Array<materia.assembly.AssemblyRecord.AssemblyFrame> = [];
      if (selected == "driver") {
        var screw = machinekit.standard.SocketHeadCapScrew.metric("M3", 12);
        for (i in 1...3) targets.push(AssemblyFrames.compose(origin,
          AssemblyFrames.compose(placed.worldPose('controller-screw$i'), screw.driveFrame())));
        var old = new CabinetPlanningRobot();
        check(distance(robot.toolMountTtcp, old.toolMountTtcp) > 20,
          "Changer reach checks must include the added stack length");
      } else {
        var targetBase = AssemblyFrames.compose(origin, placed.worldConnector("controller", "grasp"));
        var target:materia.assembly.AssemblyRecord.AssemblyFrame = new AssemblyFrame(targetBase.x, targetBase.y,
          targetBase.z, 1, 0, 0, 0);
        targets.push(target);
      }
      for (target in targets) {
        check(robot.solveToolFrame(target), 'Actual changer-mounted $selected target must be reachable');
        var q = robot.coordinates();
        for (i in 0...6) state.setJoint('arm/j${i+1}', q[i]);
        var tip = state.worldConnector(tools[0].contact.occurrence, tools[0].contact.connector);
        check(distance(tip, target) < 0.005 && angle(tip, target) < 0.00005,
          'Independent CAD FK must agree with the fitted $selected calibration');
      }
      if (selected == "gripper") {
        var design:machinekit.robotics.EndEffectorSet = provider.set ?? throw new Exception("Missing set");
        var now = std.Int64.ofInt(0), lock = new robotkit.tool.SimulatedChangerLock("gripper", "cabinet-tools");
        var bundle = cadbridge.EndEffectorRuntimeBridge.toChangerRuntimeFromDesign(design, "contact", "gripper", now,
          std.Int64.ofInt(100000000), null, lock);
        bundle.transaction.begin("driver", now, "cabinet-tools");
        bundle.transaction.confirmUnlocked(now);
        lock.detachTool(now);
        bundle.transaction.confirmDetached(now);
        lock.attachTool("driver", now);
        bundle.transaction.confirmAttached(now);
        bundle.transaction.confirmLocked(now);
        var expected:cadbridge.EndEffectorRuntimeBridge.EndEffectorRuntimeBundle = bundle.tools.get("driver")
          ?? throw new Exception("Missing tool driver");
        check(bundle.selection.active() == expected.runtime,
          "The shared changer transaction must select the actual CAD driver's runtime");
      }
    }
    println("Cabinet actual changer mounts and gripper/driver full-frame reach passed.");
  }
  static function main():Void run();
  static function distance(a:materia.assembly.AssemblyRecord.AssemblyFrame,
      b:materia.assembly.AssemblyRecord.AssemblyFrame):Float
    return Math.sqrt(Math.pow(a.x - b.x, 2) + Math.pow(a.y - b.y, 2) + Math.pow(a.z - b.z, 2));
  static function angle(a:materia.assembly.AssemblyRecord.AssemblyFrame,
      b:materia.assembly.AssemblyRecord.AssemblyFrame):Float
    return new Quat(a.qx, a.qy, a.qz, a.qw).angularDistance(new Quat(b.qx, b.qy, b.qz, b.qw));
}
