package materia.machine.testing;

import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.power.BatteryStorage;
import materia.machine.robot.RobotScene;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Mobile welding scene fixture. */
class MobileWelderPreviewFixture {
  public static inline final ASSEMBLY_ID:String = "mobile-welder";

  public static function cell():Bytes return SceneArtifact.encode(design(MobileWelderCellFixture()));

  public static function plannedCell(tracking:Bool = false):Bytes {
    final cell = MobileWelderCellFixture(tracking);
    var scene = design(cell);
    final steps = MobileWeldStationsFixture(cell, scene).mission();
    if (tracking) {
      final lasers = scene.robotSensors == null
        ? [] : [for (sensor in scene.robotSensors) if (sensor.kind == "laser") sensor];
      if (lasers.length != 1) throw "The tracked mobile welding mission requires one CAD-mounted laser profiler";
      for (i in 0...steps.length) {
        final step = steps[i];
        if (step.kind == "weld") {
          final weld:SceneArtifact.SceneArtifactWeld = step.weld ?? throw Exception("Missing weld");
          steps[i] = {
            kind: step.kind,
            configuration: step.configuration,
            pose: step.pose,
            at: step.at,
            yaw: step.yaw,
            toolYaw: step.toolYaw,
            grasp: step.grasp,
            weld: {
              frame: weld.frame,
              trackingSensor: lasers[0].id,
              metal: weld.metal,
              path: weld.path,
              legSize: weld.legSize,
              passes: weld.passes
            },
            screw: step.screw,
            joints: step.joints,
            contactWork: step.contactWork,
            signal: step.signal,
            waitFor: step.waitFor,
            poses: step.poses,
            timeoutSeconds: step.timeoutSeconds,
            approachDistance: step.approachDistance,
            tool: step.tool,
            targetToolId: step.targetToolId,
            look: step.look,
            toolRotation: step.toolRotation,
            approachAxis: step.approachAxis,
            extensions: step.extensions
          };
        }
      }
    }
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
      mobileBase: scene.mobileBase,
      missions: [{steps: steps}],
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }

  public static function trackedCell():Bytes return plannedCell(true);

  public static function design(cell:MobileWelderCellFixture):materia.project.SceneArtifact.SceneArtifactData {
    var scene = AssemblyPreview.scene(cell, ASSEMBLY_ID);
    final model = AssemblyModel("mm");
    cell.addTo(model, "");
    final state = AssemblyState(model.definition(ASSEMBLY_ID));
    final shoulder = 0.25;
    final elbow = Math.PI / 2 - 1.4;
    final ready = [0.0, shoulder, elbow, 0.0, Math.PI / 2 - shoulder + elbow, 0.0];
    for (index in 0...6) state.setJoint('robot/arm/j${index + 1}', ready[index]);
    final arm:RobotArmFixture = cell.robot.arm ?? throw Exception("Missing arm");
    scene = {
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
      missions: scene.missions,
      robotTools: RobotScene.robotTools(arm.tool, "robot/arm/tool", cell.equipment()),
      robotSensors: RobotScene.robotSensors(cell.robot, "robot/"),
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    final robot = cell.robot;
    final mass = robot.massProperties().mass;
    final acceleration = 0.8 * 2 * robot.wheelTorque() / (robot.wheel.radius / 1000) / mass;
    final mobile:SceneArtifact.SceneArtifactMobileBase = {
      robot: "robot",
      leftWheel: "robot/wheel_l",
      rightWheel: "robot/wheel_r",
      wheelRadius: robot.wheel.radius / 1000,
      trackWidth: robot.trackWidth() / 1000,
      maxLinearSpeed: MobileBaseFixture.MAX_LINEAR_SPEED,
      maxAngularSpeed: MobileBaseFixture.MAX_ANGULAR_SPEED,
      maxLinearAcceleration: Math.min(MobileBaseFixture.MAX_LINEAR_ACCELERATION, acceleration),
      maxAngularAcceleration: Math.min(MobileBaseFixture.MAX_ANGULAR_ACCELERATION,
        acceleration * 6 * robot.trackWidth() / 1000 / (Math.pow(robot.length / 1000, 2) + Math.pow(robot.width / 1000,
        2))),
      footprintLength: robot.length / 1000,
      footprintWidth: robot.width / 1000,
      origin: {
        x: MobileWelderCellFixture.ORIGIN.x / 1000,
        y: MobileWelderCellFixture.ORIGIN.y / 1000,
        yaw: MobileWelderCellFixture.ORIGIN.yaw
      }
    };
    final storage:BatteryStorage = BatteryStorage.of(robot.battery) ?? throw Exception("Missing battery storage");
    final chargerPose = cell.solvedPoses().get("charger");
    if (chargerPose == null) throw "Mobile welder cell has no solved pose for charger";
    final dock = materia.assembly.AssemblyFrames.compose(chargerPose, cell.charger.dockApproach);
    final dockYaw = Math.atan2(2 * (dock.qw * dock.qz + dock.qx * dock.qy),
      1 - 2 * (dock.qy * dock.qy + dock.qz * dock.qz));
    final driveSupply = robot.driveSupply;
    if (driveSupply == null) throw "The mobile welder needs a modeled drive supply";
    final mobileWithEnergy:SceneArtifact.SceneArtifactMobileBase = {
      leftWheel: mobile.leftWheel,
      rightWheel: mobile.rightWheel,
      wheelRadius: mobile.wheelRadius,
      trackWidth: mobile.trackWidth,
      maxLinearSpeed: mobile.maxLinearSpeed,
      maxAngularSpeed: mobile.maxAngularSpeed,
      maxLinearAcceleration: mobile.maxLinearAcceleration,
      maxAngularAcceleration: mobile.maxAngularAcceleration,
      footprintLength: mobile.footprintLength,
      footprintWidth: mobile.footprintWidth,
      robot: mobile.robot,
      origin: mobile.origin,
      energy: {
        initialChargeFraction: 1.0,
        batteryOccurrence: "robot/battery",
        nominalVolts: storage.nominalVolts,
        capacityWh: storage.capacityWh,
        fullVoltage: storage.fullVoltage,
        emptyVoltage: storage.emptyVoltage,
        cutoffVoltage: storage.cutoffVoltage,
        internalResistanceOhms: storage.internalResistanceOhms,
        maxDischargeCurrentA: storage.maxDischargeCurrentA,
        maxChargePowerW: storage.maxChargePowerW,
        chargeEfficiency: storage.chargeEfficiency,
        inverterContinuousWatts: robot.inverter.continuousWatts,
        inverterEfficiency: robot.inverter.efficiency,
        armSupplyEfficiency: robot.armSupply.efficiency,
        driveSupplyEfficiency: driveSupply.efficiency,
        computerSupplyEfficiency: robot.computerSupply.efficiency,
        armDriveEfficiency: MobileWeldingRobotFixture.ARM_DRIVE_EFFICIENCY,
        driveMotorEfficiency: MobileWeldingRobotFixture.DRIVE_MOTOR_EFFICIENCY,
        driveGearEfficiency: MobileBaseFixture.WHEEL_GEARBOX.efficiency,
        computerLoadWatts: MobileWeldingRobotFixture.COMPUTER_LOAD_WATTS,
        chargerOccurrence: "charger",
        chargerPowerWatts: cell.charger.outputWatts,
        dockPose: {x: dock.x / 1000, y: dock.y / 1000, yaw: dockYaw},
        dockPositionToleranceMeters: cell.charger.dockPositionToleranceMm / 1000,
        dockHeadingToleranceRadians: cell.charger.dockHeadingToleranceRad
      }
    };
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
      mobileBase: mobileWithEnergy,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return scene;
  }
}
