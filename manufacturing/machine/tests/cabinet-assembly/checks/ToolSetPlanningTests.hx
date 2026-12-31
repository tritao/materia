import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.spatial.Quat;

/** Declared changer mounts and fitted tool frames, without BRep or dynamics. */
class ToolSetPlanningTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function run():Void {
    final product = CabinetProduct();
    final work = product.controllerMountingAssembly();
    final placed = AssemblyState(work.definition());
    final origin = AssemblyFrames.translation(0, -500, CabinetPlacementCell.TABLE_Z - 12);
    for (selected in ["gripper", "driver"]) {
      final provider = CabinetToolSet(selected);
      final arm = CobotArm(Reach850, provider);
      final assembly = MachineAssembly();
      assembly.include("arm", arm, AssemblyFrames.translation(0, 0, CabinetPlacementCell.TABLE_Z - 20));
      final definition = assembly.definition();
      final state = AssemblyState(definition);
      for (i in 0...6) state.setJoint('arm/j${i+1}', arm.ready()[i]);
      final configuration = arm.tool;
      if (configuration == null) throw "Changer configuration lost its fitted tool";
      final mount = configuration.mountReference();
      final upstream = selected == "driver" ? configuration.upstream("tool/payload/driver/body",
        "power") : configuration.upstream("tool/payload/valve", "P");
      check(upstream.external && upstream.port.instanceId == "robot/master"
        && upstream.port.portName == (selected == "driver" ? "powerIn" : "airIn1"),
        "Selected payload services must cross the declared typed changer channels");
      check(mount.instanceId == "robot/plate", "Cobot must accept the actual nested changer mount");
      final flange = state.worldConnector("arm/toolFlange", "face");
      final actualMount = state.worldConnector("arm/tool/" + mount.instanceId, mount.connectorName);
      check(distance(flange, actualMount) < 1e-8, "Declared EOAT mount must coincide with the actual flange");
      final master = state.worldConnector("arm/tool/robot/master", "tool");
      final half = state.worldConnector("arm/tool/tool/half", "master");
      check(distance(master, half) < 1e-8 && angle(master, half) < 1e-7, "Actual changer mating frames must coincide");
      final tools = materia.cadbridge.robot.RobotScene.robotTools(configuration, "arm/tool");
      final scene:materia.project.SceneArtifact.SceneArtifactData = {
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: [],
        assemblyDefinition: definition,
        assemblyState: state.record(),
        robotTools: tools
      };
      final robot = CabinetPlanningRobot(scene);
      final targets:Array<AssemblyFrame> = [];
      if (selected == "driver") {
        final screw = materia.machine.standard.SocketHeadCapScrew.metric("M3", 12);
        for (i in 1...3) {
          targets.push(AssemblyFrames.compose(origin,
            AssemblyFrames.compose(placed.worldPose('controller-screw$i'), screw.driveFrame())));
        }
        final old = CabinetPlanningRobot();
        check(distance(robot.toolMountTtcp, old.toolMountTtcp) > 20,
          "Changer reach checks must include the added stack length");
      } else {
        final targetBase = AssemblyFrames.compose(origin, placed.worldConnector("controller", "grasp"));
        final target:AssemblyFrame = AssemblyFrame(targetBase.x, targetBase.y,
          targetBase.z, 1, 0, 0, 0);
        targets.push(target);
      }
      for (target in targets) {
        check(robot.solveToolFrame(target), 'Actual changer-mounted $selected target must be reachable');
        final q = robot.coordinates();
        for (i in 0...6) state.setJoint('arm/j${i+1}', q[i]);
        final tip = state.worldConnector(tools[0].contact.occurrence, tools[0].contact.connector);
        check(distance(tip, target) < 0.005 && angle(tip, target) < 0.00005,
          'Independent CAD FK must agree with the fitted $selected calibration');
      }
      if (selected == "gripper") {
        final design:materia.machine.robotics.EndEffectorSet = provider.set ?? throw Exception("Missing set");
        final now = std.Int64.ofInt(0);
        final lock = materia.robot.tool.SimulatedChangerLock("gripper", "cabinet-tools");
        final bundle = materia.cadbridge.robot.EndEffectorRuntimeBridge.toChangerRuntimeFromDesign(design, "contact",
          "gripper", now,
          std.Int64.ofInt(100000000), null, lock);
        bundle.transaction.begin("driver", now, "cabinet-tools");
        bundle.transaction.confirmUnlocked(now);
        lock.detachTool(now);
        bundle.transaction.confirmDetached(now);
        lock.attachTool("driver", now);
        bundle.transaction.confirmAttached(now);
        bundle.transaction.confirmLocked(now);
        final expected:materia.cadbridge.robot.EndEffectorRuntimeBridge.EndEffectorRuntimeBundle =
          bundle.tools.get("driver")
          ?? throw Exception("Missing tool driver");
        check(bundle.selection.active() == expected.runtime,
          "The shared changer transaction must select the actual CAD driver's runtime");
      }
    }
    println("Cabinet actual changer mounts and gripper/driver full-frame reach passed.");
  }
  static function main():Void run();
  static function distance(a:AssemblyFrame,
      b:AssemblyFrame):Float
    return Math.sqrt(Math.pow(a.x - b.x, 2) + Math.pow(a.y - b.y, 2) + Math.pow(a.z - b.z, 2));
  static function angle(a:AssemblyFrame,
      b:AssemblyFrame):Float
    return Quat(a.qx, a.qy, a.qz, a.qw).angularDistance(Quat(b.qx, b.qy, b.qz, b.qw));
}
