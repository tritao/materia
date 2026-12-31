import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;

/** Source CAD reach and tooling gate; continuous backplate execution is separate. */
class BackplateLayoutTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(work:() -> Void):Void {
    var failed = false;
    try work() catch (_:Exception) failed = true;
    check(failed, "Invalid kit/tool configuration must refuse");
  }
  public static function main():Void {
    PartTray.PartTrayChecks.run();
    check(PartTray(1, 1, 92, 70, 120, 90).placeTarget(0, 0).connector == "seat",
      "Existing controller placement trays must retain their original seat interface");
    final layout = CabinetBackplateLayout();
    final product = layout.product;
    final work = product.moduleMountingAssembly(product.modules);
    final state = AssemblyState(work.definition());
    final policies:Map<String, materia.machine.screwdriving.FastenedAssembly.FasteningPolicy> = [];
    for (id in product.modules) {
      for (i in 1...3) {
        policies.set('$id-screw$i', {
          minimumDiameters: null,
          angleWindow: {minimum: 0.2, maximum: 1},
          torqueTarget: {torqueNm: 2.15, source: "simulation-reference:cabinet-backplate/M3"}
        });
      }
    }
    final connections = materia.machine.screwdriving.Fastenings.find(work, policies).require();
    check(connections.length == 12, "All six actual CAD modules must expose both intended threaded fastenings");
    refuses(() -> product.moduleMountingAssembly(["controller", "controller"]));
    refuses(() -> product.moduleMountingAssembly(["unknown"]));
    refuses(() -> product.moduleMountingAssembly([]));
    refuses(() -> product.moduleMountingAssembly(["controller"], [1, 1]));
    refuses(() -> layout.grip("terminals", "gripper"));
    check(layout.grip("terminals").tool == "terminals", "Terminals require the actual smaller gripper configuration");
    final screw = materia.machine.standard.SocketHeadCapScrew.metric("M3", 12);
    final nest = materia.machine.screwdriving.ScrewPresenter(screw, false);
    final nestState = AssemblyState(nest.definition());
    for (selected in ["gripper", "terminals", "driver"]) {
      final provider = CabinetToolSet(selected, CabinetToolSet.backplateTools());
      final arm = CobotArm(Reach850, provider);
      final assembly = MachineAssembly();
      assembly.include("arm", arm, AssemblyFrames.translation(0, 0, CabinetPlacementCell.TABLE_Z - 20));
      final definition = assembly.definition();
      final actual = AssemblyState(definition);
      for (i in 0...6) actual.setJoint('arm/j${i+1}', arm.ready()[i]);
      final mountedTool = arm.tool;
      if (mountedTool == null) throw "Cabinet tool set arm needs a built tool";
      final tools = materia.cadbridge.robot.RobotScene.robotTools(mountedTool, "arm/tool");
      final scene:materia.project.SceneArtifact.SceneArtifactData = {
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: [],
        assemblyDefinition: definition,
        assemblyState: actual.record(),
        robotTools: tools
      };
      if (selected == "terminals") {
        final design:materia.machine.robotics.EndEffectorSet = provider.set ?? throw Exception("Missing set");
        final now = std.Int64.ofInt(0);
        final lock = materia.robot.tool.SimulatedChangerLock("gripper", "backplate-tools");
        final bundle = materia.cadbridge.robot.EndEffectorRuntimeBridge.toChangerRuntimeFromDesign(design, "contact",
          "gripper", now,
          std.Int64.ofInt(100000000), null, lock);
        bundle.transaction.begin("terminals", now, "backplate-tools");
        bundle.transaction.confirmUnlocked(now);
        lock.detachTool(now);
        bundle.transaction.confirmDetached(now);
        lock.attachTool("terminals", now);
        bundle.transaction.confirmAttached(now);
        bundle.transaction.confirmLocked(now);
        final expected:materia.cadbridge.robot.EndEffectorRuntimeBridge.EndEffectorRuntimeBundle =
          bundle.tools.get("terminals")
          ?? throw Exception("Missing tool terminals");
        check(bundle.selection.active() == expected.runtime,
          "The shared changer must select the actual smaller gripper runtime");
        final air = mountedTool.upstream("tool/payload/valve", "P");
        check(air.external && air.port.instanceId == "robot/master" && air.port.portName == "airIn1",
          "Smaller gripper air must cross the declared changer service");
      }
      final robot = CabinetPlanningRobot(scene);
      final targets:Array<materia.assembly.AssemblyRecord.AssemblyFrame> = [];
      if (selected == "driver") {
        for (connection in connections) {
          targets.push(AssemblyFrames.compose(layout.origin(),
            AssemblyFrames.compose(state.worldPose(connection.screw.member), screw.driveFrame())));
        }
        for (slot in 0...12) {
          final pickup = AssemblyFrames.compose(layout.presenterOrigin(slot),
            AssemblyFrames.compose(nestState.worldPose("screw"), screw.driveFrame()));
          targets.push(pickup);
        }
      } else {
        for (id in product.modules) {
          if (layout.grip(id).tool == selected) {
            targets.push(layout.graspFrame(id, layout.presentation(id)));
            targets.push(layout.graspFrame(id, layout.target(id)));
          }
        }
      }
      for (target in targets) {
        check(robot.solveToolFrame(target),
          'Actual $selected kit/assembly frame must be reachable: ${target.x},${target.y},${target.z}');
        final q = robot.coordinates();
        for (i in 0...6) actual.setJoint('arm/j${i+1}', q[i]);
        final tcp = actual.worldConnector(tools[0].contact.occurrence, tools[0].contact.connector);
        check(Math.sqrt(Math.pow(tcp.x - target.x, 2) + Math.pow(tcp.y - target.y, 2) + Math.pow(tcp.z - target.z, 2))
          < 0.005,
          "Independent source CAD FK must agree with every selected target");
        check(materia.spatial.Quat(tcp.qx, tcp.qy, tcp.qz,
          tcp.qw).angularDistance(materia.spatial.Quat(target.qx, target.qy, target.qz, target.qw)) < 0.00005,
          "Every selected target must preserve full tool attitude");
      }
    }
    println("Backplate layout: six module grasps, twelve screw seats/presenters and actual gripper travel passed CAD reach/FK.");
  }
}
