import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.RobotController;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.robot.RobotScene;
import materia.machine.robotics.ArmGripperTool;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Optional overrides for constructing a cabinet controller placement cell. */
typedef CabinetPlacementCellOptions = {
  ?dx:Float,
  ?dy:Float,
  ?yaw:Float,
  ?fixtureDx:Float,
  ?fixtureDy:Float,
  ?pressurePa:Float,
  ?supportsInstalled:Bool,
  ?padContactTimeConstantSec:Float
}

/** One prepared backplate, one loose module and a real pneumatic parallel gripper. */
class CabinetPlacementCell extends MachineAssembly {
  public static inline final ID = "cabinet-controller-placement";
  public static inline final TABLE_Z = 240.0;
  /** Reference study settings, pending real module load specifications. */
  public static inline final GRIPPER_PRESSURE_PA = 60000.0;
  public static inline final MAX_PAIR_LOAD_N = 60.0;
  public final product = CabinetProduct();
  public final arm:CobotArm;
  public final tray:PartTray;
  public function new(?options:CabinetPlacementCellOptions) {
    super();
    final dx = options?.dx ?? 0.0;
    final dy = options?.dy ?? 0.0;
    final yaw = options?.yaw ?? 0.0;
    final fixtureDx = options?.fixtureDx ?? 0.0;
    final fixtureDy = options?.fixtureDy ?? 0.0;
    final pressurePa = options?.pressurePa ?? GRIPPER_PRESSURE_PA;
    final supportsInstalled = options?.supportsInstalled ?? true;
    final padContactTimeConstantSec = options?.padContactTimeConstantSec
      ?? materia.machine.robotics.ParallelGripperSpec.FINGER_PAD_CONTACT_TIME_CONSTANT_SEC;
    arm = CobotArm(Reach850, ArmGripperTool(32, 70, 40, 16, false, padContactTimeConstantSec));
    tray = PartTray(1, 1, 92, 70, 120, 90);
    include("arm", arm, AssemblyFrames.translation(0, 0, 220));
    addComponent("robotController", RobotController(6, 0, 0, 2), AssemblyFrames.translation(1000, 600, 0));
    for (i in 1...7) connectPorts('axis$i', "robotController", 'axis$i', 'arm/driver$i', "bus");
    addComponent("air", AirSupply(pressurePa), AssemblyFrames.translation(1000, 700, 0));
    connectPorts("gripper-air", "air", "air", "arm", "compressedAir");
    connectPorts("close-coil", "robotController", "valve1", "arm/tool/valve", "coilA");
    connectPorts("open-coil", "robotController", "valve2", "arm/tool/valve", "coilB");
    addComponent("fixture", CabinetParts("fixture", "CUSTOM-PLACEMENT-FIXTURE", 360, 320, 20),
      AssemblyFrames.translation(fixtureDx, -500 + fixtureDy, TABLE_Z - 20));
    addComponent("backplate", product.plate, AssemblyFrames.translation(fixtureDx, -500 + fixtureDy, TABLE_Z));
    product.plate.target("controller-miss", -85, 65, 13);
    product.plate.target("controller-coarse", -88.5, 65, 13);
    product.plate.target("controller-outside", -84, 65, 13);
    if (supportsInstalled) {
      for (i in 1...3) {
        final entry = product.member('controller-support$i');
        addComponent(entry.id, entry.component);
        addMate(entry.id + "-seat", "fixed", "backplate", entry.connector, entry.id, "mount");
      }
    }
    include("tray", tray, AssemblyFrames.translation(300, -500, TABLE_Z));
    final pose:AssemblyFrame = AssemblyFrame(300 + dx, -500 + dy,
      TABLE_Z + PartTray.SEAT_Z, 0, 0, Math.sin(yaw / 2), Math.cos(yaw / 2));
    addComponent("controller", product.member("controller").component, pose);
  }

  public static function scene(?options:CabinetPlacementCellOptions):SceneArtifact.SceneArtifactData {
    final cell = CabinetPlacementCell(options);
    final scene = AssemblyPreview.scene(cell, ID);
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Placement cell lost its CAD assembly";
    final state = AssemblyState(definition);
    final ready = cell.arm.ready();
    for (i in 0...6) state.setJoint('arm/j${i + 1}', ready[i]);
    final tool = cell.arm.tool;
    if (tool == null) throw "Placement cell needs its physical gripper";
    final updatedScene:SceneArtifact.SceneArtifactData = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: state.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: [{
        controllerId: "robotController",
        loop: false,
        steps: [
          {
            kind: "pick",
            at: {occurrence: "controller", connector: "grasp"},
            timeoutSeconds: 90.0,
            approachDistance: 0.08
          },
          {
            kind: "place",
            at: {occurrence: "backplate", connector: "controller"},
            yaw: 0.0,
            timeoutSeconds: 90.0,
            approachDistance: 0.08
          }
        ]
      }],
      robotTools: RobotScene.robotTools(tool, "arm/tool"),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    SceneArtifact.assignToolControllers(updatedScene);
    return updatedScene;
  }
  public static function preview():Bytes return SceneArtifact.encode(scene());
}
