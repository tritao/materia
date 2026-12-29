package materia.machine.testing;

import materia.machine.assembly.AssemblyPreview;
import materia.machine.robot.RobotScene;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import std.bytes.Bytes;

/** Shared scene preview fixture for the differential-drive mobile base. */
class MobileBasePreviewFixture {
  public static inline final ASSEMBLY_ID:String = "mobile-base";
  public static inline final CELL_ID:String = "mobile-base-cell";

  public static function base():Bytes {
    final robot = MobileBaseFixture();
    var scene = AssemblyPreview.scene(robot, ASSEMBLY_ID);
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: drive(robot, ""),
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: RobotScene.robotSensors(robot, ""),
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }

  public static function cell():Bytes {
    final cell = MobileBaseCellFixture();
    var scene = AssemblyPreview.scene(cell, CELL_ID);
    final baseSection = drive(cell.robot, "robot/");
    final section:SceneArtifactMobileBase = {
      leftWheel: baseSection.leftWheel,
      rightWheel: baseSection.rightWheel,
      wheelRadius: baseSection.wheelRadius,
      trackWidth: baseSection.trackWidth,
      maxLinearSpeed: baseSection.maxLinearSpeed,
      maxAngularSpeed: baseSection.maxAngularSpeed,
      maxLinearAcceleration: baseSection.maxLinearAcceleration,
      maxAngularAcceleration: baseSection.maxAngularAcceleration,
      footprintLength: baseSection.footprintLength,
      footprintWidth: baseSection.footprintWidth,
      robot: "robot",
      origin: metres(MobileBaseCellFixture.ORIGIN),
      energy: baseSection.energy
    };
    scene = {extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: section,
      missions: [{loop: true, steps: [for (step in MobileBaseCellFixture.ROUND) switch step {
        case GoTo(pose):
          {kind: "goTo", pose: metres(pose)};
        case Pick(part, grasp):
          {kind: "pick", at: {occurrence: part, connector: grasp}};
        case Place(table, seat):
          {kind: "place", at: {occurrence: table, connector: seat}};
      }]}],
        robotTools: robotTools(cell.robot, "robot/"),
        robotSensors: RobotScene.robotSensors(cell.robot, "robot/"),
        machineMotion: scene.machineMotion,
        controllers: scene.controllers,
        signals: scene.signals,
        project: scene.project,
        printing: scene.printing,
        wireCutting: scene.wireCutting};
    return SceneArtifact.encode(scene);
  }

  static function robotTools(robot:MobileBaseFixture,
      prefix:String):Array<materia.project.SceneArtifact.SceneArtifactRobotTool> return robot.arm == null
    ? [] : RobotScene.robotTools(robot.arm.tool,
    prefix + "arm/tool");

  static function drive(robot:MobileBaseFixture, prefix:String):SceneArtifactMobileBase return {
    leftWheel: prefix + "wheel_l",
    rightWheel: prefix + "wheel_r",
    wheelRadius: robot.wheel.radius / 1000,
    trackWidth: robot.trackWidth() / 1000,
    maxLinearSpeed: MobileBaseFixture.MAX_LINEAR_SPEED,
    maxAngularSpeed: MobileBaseFixture.MAX_ANGULAR_SPEED,
    maxLinearAcceleration: MobileBaseFixture.MAX_LINEAR_ACCELERATION,
    maxAngularAcceleration: MobileBaseFixture.MAX_ANGULAR_ACCELERATION,
    footprintLength: robot.length / 1000,
    footprintWidth: robot.width / 1000
  };

  static function metres(pose:MobileBaseCellFixture.FloorPose):materia.project.SceneArtifact.SceneArtifactFloorPose
    return {
      x: pose.x / 1000,
      y: pose.y / 1000,
      yaw: pose.yaw
    };
}
