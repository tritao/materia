import ProjectKitTestSupport.check;
import ProjectKitTestSupport.definition;
import ProjectKitTestSupport.near;
import ProjectKitTestSupport.refusal;
import ProjectKitTestSupport.rejects;
import ProjectKitTestSupport.rejectsSheet;
import ProjectKitTestSupport.sceneData;
import ProjectKitTestSupport.withData;
import ProjectKitTestSupport.withDef;
import ProjectKitTestSupport.withFrame;
import ProjectKitTestSupport.withJoint;
import ProjectKitTestSupport.withLimits;
import ProjectKitTestSupport.withMotion;
import ProjectKitTestSupport.withOcc;
import ProjectKitTestSupport.withPart;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.project.CabinetKind;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactSuction.SuctionModels;
import std.bytes.Bytes;

/** Missions of robots and mobile bases, and the controllers that run them. */
class SceneMissionTests {
  public static function mobileBase():Void {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    final frame = AssemblyFrames.identity();
    function wheel(id:String,
        child:String, type:AssemblyJointType):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: AssemblyJointRole.Tree,
          parent: "chassis",
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: AssemblyVector(0.0, 1.0, 0.0),
          limits: {lower: null, upper: null, velocity: 10.0, effort: 1.0},
          defaultValue: 0.0
        };
    final robot:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "robot",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "chassis",
        "left",
        "right",
        "mast"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: [
        wheel("wheel_l", "left", AssemblyJointType.Continuous),
        wheel("wheel_r", "right", AssemblyJointType.Continuous),
        wheel("lift", "mast", AssemblyJointType.Prismatic)
      ]
    };
    final base:materia.project.SceneArtifact.SceneArtifactMobileBase = {
      leftWheel: "wheel_l",
      rightWheel: "wheel_r",
      wheelRadius: 0.075,
      trackWidth: 0.3,
      maxLinearSpeed: 0.8,
      maxAngularSpeed: 2.0,
      maxLinearAcceleration: 0.5,
      maxAngularAcceleration: 1.5,
      footprintLength: 0.6,
      footprintWidth: 0.44
    };
    final data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "body",
        red: 0.5,
        green: 0.5,
        blue: 0.5,
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }],
      assemblyDefinition: robot,
      mobileBase: base
    };
    final restored = SceneArtifact.decode(SceneArtifact.encode(data)).mobileBase;
    if (restored == null) throw "mobile base round trip lost the base";
    check(restored.leftWheel == "wheel_l" && restored.rightWheel == "wheel_r" && restored.wheelRadius == 0.075
      && restored.trackWidth == 0.3 && restored.maxAngularAcceleration == 1.5 && restored.footprintWidth == 0.44,
      "mobile base round trip");
    robot.occurrences.push({id: "battery", definition: "body", initialPose: frame});
    robot.occurrences.push({id: "charger", definition: "body", initialPose: frame});
    final energy:materia.project.SceneArtifact.SceneArtifactMobileEnergy = {
      initialChargeFraction: 1.0,
      batteryOccurrence: "battery",
      nominalVolts: 48,
      capacityWh: 25000,
      fullVoltage: 54.6,
      emptyVoltage: 40,
      cutoffVoltage: 42,
      internalResistanceOhms: 0.02,
      maxDischargeCurrentA: 250,
      maxChargePowerW: 5000,
      chargeEfficiency: 0.95,
      inverterContinuousWatts: 10000,
      inverterEfficiency: 0.92,
      armSupplyEfficiency: 0.95,
      driveSupplyEfficiency: 0.95,
      computerSupplyEfficiency: 0.95,
      armDriveEfficiency: 0.72,
      driveMotorEfficiency: 0.68,
      driveGearEfficiency: 0.9,
      computerLoadWatts: 120,
      chargerOccurrence: "charger",
      chargerPowerWatts: 3000,
      dockPose: {x: -3.35, y: 0, yaw: Math.PI / 2},
      dockPositionToleranceMeters: 0.015,
      dockHeadingToleranceRadians: 0.02
    };
    function withEnergy(e:materia.project.SceneArtifact.SceneArtifactMobileEnergy, ?batteryOccurrence:String,
        ?dockPositionToleranceMeters:Float,
        ?dockHeadingToleranceRadians:Float):materia.project.SceneArtifact.SceneArtifactMobileEnergy return {
          initialChargeFraction: e.initialChargeFraction,
          batteryOccurrence: batteryOccurrence ?? e.batteryOccurrence,
          nominalVolts: e.nominalVolts,
          capacityWh: e.capacityWh,
          fullVoltage: e.fullVoltage,
          emptyVoltage: e.emptyVoltage,
          cutoffVoltage: e.cutoffVoltage,
          internalResistanceOhms: e.internalResistanceOhms,
          maxDischargeCurrentA: e.maxDischargeCurrentA,
          maxChargePowerW: e.maxChargePowerW,
          chargeEfficiency: e.chargeEfficiency,
          inverterContinuousWatts: e.inverterContinuousWatts,
          inverterEfficiency: e.inverterEfficiency,
          armSupplyEfficiency: e.armSupplyEfficiency,
          driveSupplyEfficiency: e.driveSupplyEfficiency,
          computerSupplyEfficiency: e.computerSupplyEfficiency,
          armDriveEfficiency: e.armDriveEfficiency,
          driveMotorEfficiency: e.driveMotorEfficiency,
          driveGearEfficiency: e.driveGearEfficiency,
          computerLoadWatts: e.computerLoadWatts,
          chargerOccurrence: e.chargerOccurrence,
          chargerPowerWatts: e.chargerPowerWatts,
          dockPose: e.dockPose,
          dockPositionToleranceMeters: dockPositionToleranceMeters ?? e.dockPositionToleranceMeters,
          dockHeadingToleranceRadians: dockHeadingToleranceRadians ?? e.dockHeadingToleranceRadians
        };
    function withBase(b:SceneArtifactMobileBase, ?rightWheel:String, ?trackWidth:Float,
        ?footprintWidth:Float, clearFootprintW:Bool = false, ?robotId:String, clearRobot:Bool = false,
        ?origin:SceneArtifactFloorPose,
        ?e:materia.project.SceneArtifact.SceneArtifactMobileEnergy):SceneArtifactMobileBase return {
          leftWheel: b.leftWheel,
          rightWheel: rightWheel ?? b.rightWheel,
          wheelRadius: b.wheelRadius,
          trackWidth: trackWidth ?? b.trackWidth,
          maxLinearSpeed: b.maxLinearSpeed,
          maxAngularSpeed: b.maxAngularSpeed,
          maxLinearAcceleration: b.maxLinearAcceleration,
          maxAngularAcceleration: b.maxAngularAcceleration,
          footprintLength: b.footprintLength,
          footprintWidth: clearFootprintW ? null : (footprintWidth ?? b.footprintWidth),
          robot: clearRobot ? null : (robotId ?? b.robot),
          origin: origin ?? b.origin,
          energy: e ?? b.energy
        };
    function withStep(s:SceneArtifactMissionStep, ?kind:String, ?yaw:Float, clearYaw:Bool = false,
        ?toolYaw:Float, clearToolYaw:Bool = false, ?toolRotation:Array<Float>, clearRot:Bool = false,
        ?approachAxis:Array<Float>, clearAxis:Bool = false, ?tool:String, clearTool:Bool = false,
        ?configuration:SceneArtifactArmConfiguration, clearConfig:Bool = false,
        ?joints:Array<SceneArtifactJointTarget>,
        ?pose:SceneArtifactFloorPose):SceneArtifactMissionStep return {
          kind: kind ?? s.kind,
          pose: pose ?? s.pose,
          at: s.at,
          yaw: clearYaw ? null : (yaw ?? s.yaw),
          toolYaw: clearToolYaw ? null : (toolYaw ?? s.toolYaw),
          toolRotation: clearRot ? null : (toolRotation ?? s.toolRotation),
          approachAxis: clearAxis ? null : (approachAxis ?? s.approachAxis),
          tool: clearTool ? null : (tool ?? s.tool),
          configuration: clearConfig ? null : (configuration ?? s.configuration),
          joints: joints ?? s.joints,
          waitFor: s.waitFor,
          signal: s.signal,
          weld: s.weld,
          screw: s.screw,
          contactWork: s.contactWork,
          targetToolId: s.targetToolId,
          timeoutSeconds: s.timeoutSeconds
        };
    function withSuctionTool(t:SceneArtifactRobotTool, ?connector:String,
        ?s:materia.project.SceneArtifactSuction):SceneArtifactRobotTool return {
          kind: t.kind,
          members: t.members,
          suction: s ?? t.suction,
          contact: {occurrence: t.contact.occurrence, connector: connector ?? t.contact.connector},
          suctionContacts: t.suctionContacts,
          channel: t.channel,
          sensor: t.sensor
        };
    function withSuction(s:materia.project.SceneArtifactSuction, ?sealedVacuumKpa:Float,
        ?graspThresholdKpa:Float,
        ?pickupPressDepthMetres:Float):materia.project.SceneArtifactSuction return {
          sealedVacuumKpa: sealedVacuumKpa ?? s.sealedVacuumKpa,
          graspThresholdKpa: graspThresholdKpa ?? s.graspThresholdKpa,
          pickupPressDepthMetres: pickupPressDepthMetres ?? s.pickupPressDepthMetres
        };
    final energyBase = withBase(base, null, null, null, false, null, false, null, energy);
    final energyData = withData(data, null, null, null, false, null, null, null, false, energyBase);
    final energyRestored = SceneArtifact.decode(SceneArtifact.encode(energyData)).mobileBase;
    if (energyRestored == null || energyRestored.energy == null) throw "mobile battery profile round trip lost data";
    check(energyRestored.energy.batteryOccurrence == "battery"
      && energyRestored.energy.chargerOccurrence == "charger" && energyRestored.energy.capacityWh == 25000
      && energyRestored.energy.inverterContinuousWatts == 10000 && energyRestored.energy.inverterEfficiency == 0.92
      && energyRestored.energy.dockPose.yaw == Math.PI / 2 && energyRestored.energy.dockPositionToleranceMeters == 0.015
      && energyRestored.energy.dockHeadingToleranceRadians == 0.02 && energyRestored.energy.initialChargeFraction == 1,
      "mobile battery, conversion and CAD dock profile round trip");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, false, null, false, null, withEnergy(energy, "missing")))),
      "mobile energy profile with no battery occurrence");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, false, null, false, null, withEnergy(energy, null, 0)))),
      "mobile energy profile with no physical dock alignment tolerance");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, false, null, false, null, withEnergy(energy, null, null, Math.PI / 2)))),
      "mobile energy profile with unbounded dock heading tolerance");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, "lift"))), "mobile base wheel on a sliding joint");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, "wheel_l"))), "mobile base with one wheel twice");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, "missing"))), "mobile base wheel outside the assembly");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, 0))), "mobile base without a track");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, true))), "mobile base footprint with one side");
    // A robot in a scene of its own: its subtree, where it stands, and where it drives.
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, false, "missing"))), "mobile base robot subtree without occurrences");
    final placedBase = withBase(energyBase, null, null, null, false, null, true, {x: 1.0, y: -0.5, yaw: 0.25});
    final placedData = withData(data, null, null, null, false, null, null, null, false, placedBase);
    final jointTargets = [{joint: "lift", position: 0.02}];
    final jointStep:materia.project.SceneArtifact.SceneArtifactMissionStep = {
      kind: "moveJoints",
      at: {occurrence: "mast", connector: "pin"},
      joints: jointTargets
    };
    final prediction:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [jointStep],
      expectedDurationSeconds: 12.5
    };
    final timedMissions = SceneArtifact.decode(SceneArtifact.encode(withData(placedData, null, null, null, false, null,
      null, null, false, null, false, [prediction]))).missions;
    final timedMission = timedMissions == null ? null : timedMissions[0];
    check(timedMission != null && timedMission.expectedDurationSeconds == 12.5,
      "mission prediction survives artifact round trip");
    for (invalid in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
        false, [{steps: [jointStep], expectedDurationSeconds: invalid}])),
        "mission rejects an invalid duration prediction");
    }
    final jointBackMissions = SceneArtifact.decode(SceneArtifact.encode(withData(placedData, null, null, null, false,
      null, null, null, false, null, false, [{steps: [jointStep]}]))).missions;
    final jointBack = jointBackMissions == null ? null : jointBackMissions[0];
    final jointBackJoints = jointBack == null ? null : jointBack.steps[0].joints;
    check(jointBackJoints != null
      && jointBackJoints[0].position == 0.02 && jointBackJoints[0].joint == "lift",
      "absolute joint mission round trip in metres");
    final pinnedStep = withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      {shoulder: "front", elbow: "up", wrist: "no-flip", turns: [0, 0, 0, 0, 0, 2]});
    final pinnedMissions = SceneArtifact.decode(SceneArtifact.encode(withData(placedData, null, null, null, false, null,
      null, null, false, null, false, [{steps: [pinnedStep]}]))).missions;
    final pinnedMission = pinnedMissions == null ? null : pinnedMissions[0];
    if (pinnedMission == null || pinnedMission.steps[0].configuration == null) throw "Mission configuration was lost";
    final restoredPin:materia.project.SceneArtifact.SceneArtifactArmConfiguration =
      pinnedMission.steps[0].configuration ?? throw Exception("Missing restored pin");
    final restoredTurns:Array<Int> = restoredPin.turns ?? throw Exception("Missing restored turns");
    check(restoredTurns[5] == 2, "mission configuration and physical turns round trip");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      {shoulder: "front", elbow: "up", wrist: "no-flip", turns: [0]})]}])),
      "mission rejects malformed configuration turns");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      {shoulder: "left", elbow: "up", wrist: "no-flip"})]}])),
      "mission rejects an unknown shoulder configuration");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      null, false, [{joint: "lift", position: 0.02}, {joint: "lift", position: 0.03}])]}])),
      "joint mission repeats a joint");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      null, false, [{joint: "missing", position: 0.02}])]}])), "joint mission names an unknown joint");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      null, false, [{joint: "lift", position: Math.NaN}])]}])), "joint mission targets a nonfinite position");
    final limitedRobot = withDef(robot, null, null, null, null, null,
      [
        robot.joints[0],
        robot.joints[1],
        withJoint(robot.joints[2], null, null, null, null, null, withLimits(robot.joints[2].limits, null, 10.0))
      ]);
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, limitedRobot, false, null, null, null, false,
      null, false, [{steps: [jointStep]}])), "joint mission respects millimetre mechanical limits");
    final mission:materia.project.SceneArtifact.SceneArtifactMission = {
      loop: true,
      steps: [{kind: "goTo", pose: {x: 2.0, y: 1.0, yaw: Math.PI}}, {kind: "goTo", pose: {x: 0.0, y: 0.0, yaw: 0.0}}]
    };
    final missionData = withData(placedData, null, null, null, false, null, null, null, false, null, false, [mission]);
    final decoded = SceneArtifact.decode(SceneArtifact.encode(missionData));
    final placed = decoded.mobileBase;
    final decodedMissions = decoded.missions;
    final restoredMission = decodedMissions == null ? null : decodedMissions[0];
    if (placed == null
      || placed.origin == null || restoredMission == null) {
      throw "mobile base mission round trip lost data";
    }
    final firstPose:materia.project.SceneArtifact.SceneArtifactFloorPose = restoredMission.steps[0].pose
      ?? throw Exception("Missing first pose");
    final origin:materia.project.SceneArtifact.SceneArtifactFloorPose = placed.origin
      ?? throw Exception("Missing origin");
    check(origin.yaw == 0.25 && restoredMission.steps.length == 2
      && restoredMission.steps[0].kind == "goTo" && firstPose.yaw == Math.PI && restoredMission.loop == true,
      "mobile base origin and mission round trip");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], {kind: "goTo", pose: {x: 0.0, y: Math.NaN, yaw: 0.0}}]}])),
      "mission pose that is not finite");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], {kind: "fly", pose: {x: 0.0, y: 0.0, yaw: 0.0}}]}])),
      "mission step of an unknown kind");
    // Picking and placing name connectors of occurrences, and the tool that holds.
    final pickStep:SceneArtifactMissionStep = {
      kind: "pick", at: {occurrence: "mast", connector: "pin"}, yaw: 0.3, toolYaw: Math.PI / 2
    };
    final pickMission:SceneArtifactMission = {loop: true, steps: [mission.steps[0], mission.steps[1], pickStep]};
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [pickMission])), "picking mission without a suction tool");
    final baseSuctionTool:materia.project.SceneArtifact.SceneArtifactRobotTool = {
      kind: "suction",
      members: ["chassis"],
      suction: SuctionModels.standard(),
      contact: {occurrence: "chassis", connector: "pin"},
      suctionContacts: [{occurrence: "chassis", connector: "pin"}],
      channel: "tool/cup.enable",
      sensor: "tool/sensor.pressureSignal"
    };
    final pickData = withData(placedData, null, null, null, false, null, null, null, false, null, false,
      [pickMission], false, [baseSuctionTool]);
    final picked = SceneArtifact.decode(SceneArtifact.encode(pickData));
    final pickedMissions = picked.missions;
    final picking = pickedMissions == null ? null : pickedMissions[0];
    final tools = picked.robotTools;
    if (picking == null || tools == null || picking.steps[2].at == null) throw "picking mission round trip lost data";
    final pickAt:materia.project.SceneArtifact.SceneArtifactPlace = picking.steps[2].at
      ?? throw Exception("Missing pick place");
    check(pickAt.occurrence == "mast" && picking.steps[2].yaw == 0.3
      && picking.steps[2].toolYaw == Math.PI / 2 && tools.length == 1 && tools[0].channel == "tool/cup.enable"
      && tools[0].contact.connector == "pin" && tools[0].sensor == "tool/sensor.pressureSignal",
      "picking mission and tool round trip");
    final baseSuction = baseSuctionTool.suction;
    if (baseSuction == null) throw "suction fixture lost its ideal pressure model";
    final model = withSuction(baseSuction, 60.0, null, 0.0);
    final orientedTool = withSuctionTool(baseSuctionTool, null, model);
    final orientedStep = withStep(pickStep, null, null, true, null, true, [1.0, 0.0, 0.0, 0.0], false,
      [0.0, 0.0, -1.0]);
    final orientedData = withData(pickData, null, null, null, false, null, null, null, false, null, false,
      [{loop: true, steps: [mission.steps[0], mission.steps[1], orientedStep]}], false, [orientedTool]);
    final oriented = SceneArtifact.decode(SceneArtifact.encode(orientedData));
    final orientedMissions = oriented.missions;
    final orientedTools = oriented.robotTools;
    if (orientedMissions == null || orientedTools == null || orientedTools[0].suction == null)
      throw "oriented handling round trip lost its model";
    final orientedRot = orientedMissions[0].steps[2].toolRotation;
    final orientedAxis = orientedMissions[0].steps[2].approachAxis;
    final orientedSuction = orientedTools[0].suction;
    check(orientedRot != null && orientedRot[0] == 1.0 && orientedAxis != null && orientedAxis[2] == -1.0
      && orientedSuction != null && orientedSuction.sealedVacuumKpa == 60.0
      && orientedSuction.pickupPressDepthMetres == 0.0,
      "oriented handling retains its explicit seal model and approach");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], mission.steps[1], withStep(orientedStep, null, null, false,
      0.0)]}])), "quaternion handling cannot also override yaw");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, [{
        loop: true,
        steps: [
          mission.steps[0],
          mission.steps[1],
          withStep(orientedStep, null, null, false,
            null, false, [0.0, 0.0, 0.0, 2.0])
        ]
      }])), "handling quaternion must be unit length");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, [{
        loop: true,
        steps: [
          mission.steps[0],
          mission.steps[1],
          withStep(orientedStep, null, null, false,
            null, false, null, false, [0.0, 0.0, 0.0])
        ]
      }])), "handling approach must be unit length");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, null, false, [withSuctionTool(orientedTool, null, withSuction(model, null, 60.0))])),
      "grasp threshold must be below sealed pressure");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, null, false, [withSuctionTool(orientedTool, null, withSuction(model, null, null, -0.001))])),
      "pickup penetration cannot be negative");
    final secondCup:SceneArtifactRobotTool = {
      kind: "suction",
      members: ["mast"],
      suction: SuctionModels.standard(),
      contact: {occurrence: "mast", connector: "pin"},
      suctionContacts: [{occurrence: "mast", connector: "pin"}],
      channel: "tool/cup2.enable"
    };
    final selectedData = withData(pickData, null, null, null, false, null, null, null, false, null, false,
      [{
        loop: true,
        steps: [
          mission.steps[0],
          mission.steps[1],
          withStep(pickStep, null, null, false, null, false,
            null, false, null, false, "tool/cup2.enable")
        ]
      }], false, [
        baseSuctionTool,
        secondCup
      ]);
    final selectedMissions = SceneArtifact.decode(SceneArtifact.encode(selectedData)).missions;
    final selectedTool = selectedMissions == null ? null : selectedMissions[0];
    check(selectedTool != null && selectedTool.steps[2].tool == "tool/cup2.enable",
      "handling mission can select one of multiple physical tools");
    rejects(() -> SceneArtifact.encode(withData(selectedData, null, null, null, false, null, null, null, false, null,
      false, [pickMission])), "multi-tool handling step must select a tool");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], mission.steps[1],
      withStep(pickStep, null, null, false, Math.NaN)]}])), "handling mission has a finite tool yaw");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], withStep(mission.steps[1], null, null, false, 0.0),
      pickStep]}])), "non-handling mission cannot set a tool yaw");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, [{
        loop: true,
        steps: [
          mission.steps[0],
          mission.steps[1],
          pickStep,
          {kind: "place", at: {occurrence: "mast", connector: "seat"}}
        ]
      }])),
      "placing on a connector the occurrence lacks");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, null, false, [withSuctionTool(baseSuctionTool, "nowhere")])),
      "suction tool touching with a missing connector");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, null, false, [
        baseSuctionTool,
        {
          kind: "suction",
          members: ["mast"],
          suction: SuctionModels.standard(),
          contact: {occurrence: "mast", connector: "pin"},
          suctionContacts: [{occurrence: "mast", connector: "pin"}],
          channel: "tool/cup.enable"
        }
      ])), "two tools on one channel");
    // Sensors name the connector they scan from.
    final lidarSensor:materia.project.SceneArtifact.SceneArtifactRobotSensor = {
      kind: "lidar",
      id: "chassis/scanner",
      mount: {occurrence: "chassis", connector: "pin"},
      updateRate: 10.0,
      lidar: {rayCount: 64, maxRange: 6.0}
    };
    final sensedData = withData(missionData, null, null, null, false, null, null, null, false, null, false, null,
      false, null, true, [lidarSensor]);
    final sensed = SceneArtifact.decode(SceneArtifact.encode(sensedData)).robotSensors;
    if (sensed == null || sensed.length != 1) throw "robot sensor round trip lost data";
    final sensedLidar = sensed[0].lidar;
    check(sensed[0].id == "chassis/scanner" && sensed[0].mount.connector == "pin"
      && sensedLidar != null && sensedLidar.rayCount == 64 && sensedLidar.maxRange == 6.0
      && sensed[0].updateRate == 10.0 && sensed[0].camera == null,
      "robot sensor round trip");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [{
        kind: lidarSensor.kind,
        id: lidarSensor.id,
        mount: {occurrence: "chassis", connector: "nowhere"},
        updateRate: lidarSensor.updateRate,
        lidar: lidarSensor.lidar
      }])), "sensor mounted on a missing connector");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [{
        kind: lidarSensor.kind,
        id: lidarSensor.id,
        mount: lidarSensor.mount,
        updateRate: lidarSensor.updateRate,
        lidar: {rayCount: 361, maxRange: 6.0}
      }])), "sensor with more rays than a runtime reports");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [lidarSensor, lidarSensor])), "two sensors with one id");
    // A camera carries its pinhole model, and only a camera does.
    final cameraModel:materia.project.SceneArtifact.SceneArtifactCameraModel = {
      width: 640,
      height: 480,
      fx: 600,
      fy: 600,
      cx: 319.5,
      cy: 239.5,
      nearPlane: 0.05,
      farPlane: 2.0,
      imageNoise: 0.01,
      depthNoiseConstant: 0.0005,
      depthNoiseQuadratic: 0.001,
      depthQuantization: 0.0001
    };
    final camSensor:SceneArtifactRobotSensor = {
      kind: "camera",
      id: "chassis/camera",
      mount: {occurrence: "chassis", connector: "pin"},
      updateRate: 5.0,
      camera: cameraModel
    };
    final seen = SceneArtifact.decode(SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null,
      null, false, null, false, null, false, null, false, [lidarSensor, camSensor]))).robotSensors;
    final seenCamera = seen == null || seen.length != 2 ? null : seen[1].camera;
    check(seen != null && seenCamera != null && seenCamera.fx == 600 && seenCamera.cy == 239.5
      && seenCamera.depthNoiseQuadratic == 0.001 && seen[1].lidar == null,
      "camera sensor round trip");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [
        lidarSensor,
        {
          kind: camSensor.kind,
          id: camSensor.id,
          mount: camSensor.mount,
          updateRate: camSensor.updateRate,
          camera: cameraModel,
          lidar: {rayCount: 64, maxRange: 6.0}
        }
      ])), "camera carrying a lidar model");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [
        lidarSensor,
        {
          kind: camSensor.kind,
          id: camSensor.id,
          mount: camSensor.mount,
          updateRate: camSensor.updateRate,
          camera: {
            width: 640,
            height: 480,
            fx: 0,
            fy: 600,
            cx: 319.5,
            cy: 239.5,
            nearPlane: 0.05,
            farPlane: 2.0,
            imageNoise: 0,
            depthNoiseConstant: 0,
            depthNoiseQuadratic: 0,
            depthQuantization: 0
          }
        }
      ])), "camera without a focal length");
    final laser:materia.project.SceneArtifact.SceneArtifactLaser = {
      width: 256,
      height: 64,
      fovY: 0.6,
      nearMeters: 0.02,
      farMeters: 0.3,
      sheetNormal: [0, 0, 1],
      sheetOffsetMeters: 0,
      transverseAxis: [0, -1, 0],
      maxSurfaceStepMeters: 0.01,
      deliveryLatencySeconds: 0.02
    };
    function withLaser(l:SceneArtifactLaser, ?width:Int, ?sheetNormal:Array<Float>,
        ?transverseAxis:Array<Float>, ?deliveryLatencySeconds:Float,
        ?extraLidar:SceneArtifactLidarModel):SceneArtifactData
      return withData(sensedData, null, null, null, false, null, null, null, false, null, false, null, false, null,
        false, [
          lidarSensor,
          {
            kind: "laser",
            id: "chassis/profiler",
            mount: {occurrence: "chassis", connector: "pin"},
            updateRate: 50,
            lidar: extraLidar,
            laser: {
              width: width ?? l.width,
              height: l.height,
              fovY: l.fovY,
              nearMeters: l.nearMeters,
              farMeters: l.farMeters,
              sheetNormal: sheetNormal ?? l.sheetNormal,
              sheetOffsetMeters: l.sheetOffsetMeters,
              transverseAxis: transverseAxis ?? l.transverseAxis,
              maxSurfaceStepMeters: l.maxSurfaceStepMeters,
              deliveryLatencySeconds: deliveryLatencySeconds ?? l.deliveryLatencySeconds
            }
          }
        ]);
    final restoredSensors = SceneArtifact.decode(SceneArtifact.encode(withLaser(laser))).robotSensors;
    final restoredLaser = restoredSensors == null || restoredSensors.length != 2 ? null : restoredSensors[1].laser;
    check(restoredSensors != null && restoredSensors[1].kind == "laser" && restoredSensors[1].lidar == null
      && restoredLaser != null && restoredLaser.width == 256 && restoredLaser.height == 64
      && restoredLaser.sheetNormal[2] == 1 && restoredLaser.transverseAxis[1] == -1
      && restoredLaser.deliveryLatencySeconds == 0.02,
      "CAD laser mounting and metric calibration round trip");
    rejects(() -> SceneArtifact.encode(withLaser(laser, 1)), "Laser with invalid depth dimensions");
    rejects(() -> SceneArtifact.encode(withLaser(laser, null, [0.1, 0, 1])), "Laser sheet with a nonunit normal");
    rejects(() -> SceneArtifact.encode(withLaser(laser, null, null, [0, 0, 1])),
      "Laser transverse axis outside its sheet");
    rejects(() -> SceneArtifact.encode(withLaser(laser, null, null, null, null, {rayCount: 64, maxRange: 6.0})),
      "Sensor carrying two kind payloads");
    rejects(() -> SceneArtifact.encode(withLaser(laser, null, null, null, -0.01)),
      "Laser delivery preceding capture");
    // A robot zone's field is the union of its boxes, each a centre and three positive half extents.
    function zoneData(boxes:Null<Array<Float>>):SceneArtifactData
      return withData(sensedData, null, null, withDef(robot, null, null, null, null, null, null, null, null, null,
        [{id: "chassis/zone", kind: "robot_zone", occurrence: "chassis", connector: "pin", zoneBoxes: boxes}]));
    final zoneDefinition =
      SceneArtifact.decode(SceneArtifact.encode(zoneData([0, 0, 0, 10, 20, 30, 50, 0, 5, 5, 5, 5]))).assemblyDefinition;
    final zoneSensors = zoneDefinition?.sensors;
    final zoneBoxes = zoneSensors == null || zoneSensors.length != 1 ? null : zoneSensors[0].zoneBoxes;
    check(zoneBoxes != null && zoneBoxes.length == 12 && zoneBoxes[6] == 50 && zoneBoxes[11] == 5,
      "robot zone round trip keeps every box");
    rejects(() -> SceneArtifact.encode(zoneData([0, 0, 0, 10, 20])), "robot zone box of fewer than six numbers");
    rejects(() -> SceneArtifact.encode(zoneData([0, 0, 0, 10, -20, 30])),
      "robot zone box with a negative half extent");
    rejects(() -> SceneArtifact.encode(zoneData(null)), "robot zone without boxes");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, withDef(robot, null, null, null, null, null,
      null, null, null, null, [{
        id: "chassis/presence",
        kind: "presence",
        occurrence: "chassis",
        connector: "pin",
        range: 0.02,
        zoneBoxes: [0, 0, 0, 1, 1, 1]
      }]))), "presence sensor with zone boxes");
    final presenceData = withData(sensedData, null, null, withDef(robot, null, null, null, null, null, null, null, null,
      null, [{id: "chassis/presence", kind: "presence", occurrence: "chassis", connector: "pin", range: 0.02}]),
      false, null, null, null, false, null, false, [{
        controllerId: "robotController",
        steps: [{kind: "waitFor", waitFor: {name: "chassis/presence", value: true, timeout: 1.0}}]
      }], false, null, false, null, false, null, [{
        id: "robotController",
        kind: CabinetKind.Robot,
        joints: ["wheel_l", "wheel_r", "lift"],
        sensors: ["chassis/presence"],
        channels: [],
        analogChannels: []
      }], false, []);
    final localSensorMissions = SceneArtifact.decode(SceneArtifact.encode(presenceData)).missions;
    final localSensorMission = localSensorMissions == null ? null : localSensorMissions[0];
    var localSensorWaitName = "";
    if (localSensorMission != null && localSensorMission.steps.length > 0) {
      final localSensorWait = localSensorMission.steps[0].waitFor;
      if (localSensorWait != null) localSensorWaitName = localSensorWait.name;
    }
    check(localSensorWaitName == "chassis/presence", "robot mission can wait on a locally owned field sensor");
    final unownedInput = refusal(() -> SceneArtifact.encode(withData(presenceData, null, null, null, false, null, null,
      null, false, null, false, [{
        controllerId: "robotController",
        steps: [{kind: "waitFor", waitFor: {name: "unowned/presence", value: true, timeout: 1.0}}]
      }])));
    check(unownedInput.contains("reads no input signal or sensor"),
      "robot mission cannot wait on an input owned by no signal or sensor");
    rejects(() -> SceneArtifact.encode(withData(missionData, null, null, null, false, null, null, null, false, null,
      true)), "driving mission without a mobile base");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, true)),
      "mobile base without its robot");
  }

  /** Each robot controller runs its own program with its own tools; programs meet only through wired signals. */
  public static function perControllerPrograms():Void {
    final assembly = definition();
    final frame = AssemblyFrames.identity();
    for (id in ["arm2", "toolA", "toolB", "fixture"]) {
      assembly.occurrences.push({
        id: id,
        definition: "body",
        initialPose: frame
      });
    }
    assembly.joints.push({
      id: "hinge2",
      type: AssemblyJointType.Revolute,
      role: AssemblyJointRole.Tree,
      parent: "base",
      parentConnector: "pin",
      child: "arm2",
      childConnector: "pin",
      axis: AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
      defaultValue: 0.0
    });
    for (mount in [["arm", "toolA"], ["arm2", "toolB"]]) {
      assembly.joints.push({
        id: mount[1] + "-mount",
        type: AssemblyJointType.Fixed,
        role: AssemblyJointRole.Tree,
        parent: mount[0],
        parentConnector: "pin",
        child: mount[1],
        childConnector: "pin",
        axis: AssemblyVector(0.0, 0.0, 1.0),
        limits: {lower: null, upper: null, velocity: null, effort: null},
        defaultValue: 0.0
      });
    }
    final programTools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool> = [
      {
        kind: "suction",
        members: ["toolA"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "toolA", connector: "pin"},
        suctionContacts: [{occurrence: "toolA", connector: "pin"}],
        channel: "grip-a"
      },
      {
        kind: "suction",
        members: ["toolB"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "toolB", connector: "pin"},
        suctionContacts: [{occurrence: "toolB", connector: "pin"}],
        channel: "grip-b"
      }
    ];
    final data = withData(sceneData(), null, [withPart(sceneData().parts[0], "body")], assembly, false, null, null,
      null,
      false, null, false, null, false, programTools, false, null, false, null, [
        {
          id: "handler",
          kind: CabinetKind.Robot,
          joints: ["hinge"],
          sensors: [],
          channels: ["placed"],
          analogChannels: []
        },
        {id: "driver", kind: CabinetKind.Robot, joints: ["hinge2"], sensors: [], channels: [], analogChannels: []}
      ], false, [{
        name: "placed",
        analog: false,
        from: {controller: "handler", port: "placed"},
        to: {controller: "driver", port: "placed"}
      }]);
    SceneArtifact.assignToolControllers(data);
    check(programTools[0].controller == "handler" && programTools[1].controller == "driver",
      "Each tool belongs to the controller whose arm carries it");
    final handling:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "handler",
      steps: [
        {kind: "pick", at: {occurrence: "fixture", connector: "pin"}},
        {kind: "signal", signal: {name: "placed", value: true}}
      ]
    };
    final driving:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "driver",
      steps: [
        {kind: "waitFor", waitFor: {name: "placed", value: true, timeout: 30}},
        {kind: "pick", at: {occurrence: "fixture", connector: "pin"}}
      ]
    };
    final pairData = withData(data, null, null, null, false, null, null, null, false, null, false,
      [handling, driving]);
    final back = SceneArtifact.decode(SceneArtifact.encode(pairData));
    final backTools = back.robotTools;
    check(back.missions != null && back.missions.length == 2 && back.missions[0].controllerId == "handler"
      && back.missions[1].controllerId == "driver" && backTools != null && backTools[1].controller == "driver",
      "Two robot controllers keep their own programs and tools through the wire");
    rejects(() -> SceneArtifact.encode(withData(pairData, null, null, null, false, null, null, null, false, null,
      false, [
        handling,
        {
          controllerId: "driver",
          steps: [driving.steps[0],
            {kind: "pick", at: {occurrence: "fixture", connector: "pin"}, tool: "grip-a"}]
        }
      ])), "A program cannot use another controller's tool");
    rejects(() -> SceneArtifact.encode(withData(pairData, null, null, null, false, null, null, null, false, null,
      false, [
        handling,
        {controllerId: "handler", steps: [{kind: "pick", at: {occurrence: "fixture", connector: "pin"}}]}
      ])), "A controller runs one program");
    final badToolB:SceneArtifactRobotTool = {
      kind: programTools[1].kind,
      controller: "handler",
      members: programTools[1].members,
      suction: programTools[1].suction,
      contact: programTools[1].contact,
      suctionContacts: programTools[1].suctionContacts,
      channel: programTools[1].channel
    };
    rejects(() -> SceneArtifact.encode(withData(pairData, null, null, null, false, null, null, null, false, null,
      false, null, false, [programTools[0], badToolB])), "A tool cannot name a controller that does not carry it");
    final bareTools:Array<SceneArtifactRobotTool> = [for (t in programTools) {
      kind: t.kind,
      members: t.members,
      suction: t.suction,
      contact: t.contact,
      suctionContacts: t.suctionContacts,
      channel: t.channel
    }];
    rejects(() -> SceneArtifact.encode(withData(pairData, null, null, null, false, null, null, null, false, null,
      false, [{steps: handling.steps.slice(0, 1)}, {steps: driving.steps.slice(1)}], false, bareTools, false, null,
      false, null, null, true, null, true)), "Without controllers the scene's one robot runs one program");
  }

  public static function toolChangerMission():Void {
    final baseData = sceneData();
    final baseAssembly = definition();
    final frame = AssemblyFrames.identity();
    final occs = baseAssembly.occurrences.copy();
    final joints = baseAssembly.joints.copy();
    for (id in ["master", "toolA", "toolB", "dockA", "dockB"]) {
      occs.push({
        id: id,
        definition: "body",
        initialPose: frame
      });
    }
    // The changer master is fixed on the arm; changeable tools ride it.
    joints.push({
      id: "master-mount",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: "arm",
      parentConnector: "pin",
      child: "master",
      childConnector: "pin",
      axis: AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    final assembly = withDef(baseAssembly, null, null, null, null, occs, joints, null, null, null, [
      {id: "changer/locked", kind: "presence", occurrence: "master", connector: "pin", range: 0.01},
      {id: "changer/id0", kind: "presence", occurrence: "master", connector: "pin", range: 0.01},
      {id: "changer/id1", kind: "presence", occurrence: "master", connector: "pin", range: 0.01}
    ]);
    final data = withData(baseData, null, [withPart(baseData.parts[0], "body")], assembly, false, null, null, null,
      false, null, false, null, false, [
        {
          kind: "suction",
          controller: "robotController",
          members: ["toolA"],
          suction: SuctionModels.standard(),
          contact: {occurrence: "toolA", connector: "pin"},
          suctionContacts: [{occurrence: "toolA", connector: "pin"}],
          channel: "grip-a"
        },
        {
          kind: "suction",
          controller: "robotController",
          members: ["toolB"],
          suction: SuctionModels.standard(),
          contact: {occurrence: "toolB", connector: "pin"},
          suctionContacts: [{occurrence: "toolB", connector: "pin"}],
          channel: "grip-b"
        }
      ], false, null, false, null, [{
        id: "robotController",
        kind: CabinetKind.Robot,
        joints: ["hinge"],
        sensors: ["changer/locked", "changer/id0", "changer/id1"],
        channels: ["changer.lock"],
        analogChannels: []
      }], false, [{
        name: "changer.lock",
        analog: false,
        from: {controller: "robotController", port: "lock"},
        to: {controller: "robotController", port: "lock-command"}
      }]);
    final changer:materia.project.SceneArtifact.SceneArtifactToolChanger = {
      master: {occurrence: "master", connector: "pin"},
      lockOutput: "changer.lock",
      lockedInput: "changer/locked",
      identityInputs: ["changer/id0", "changer/id1"],
      initialToolId: "gripper",
      maximumObservationAgeSeconds: 0.1,
      tools: [
        {
          id: "gripper",
          channel: "grip-a",
          occurrence: "toolA",
          connector: "pin",
          dock: {occurrence: "dockA", connector: "pin"},
          identityCode: 1
        },
        {
          id: "cup",
          channel: "grip-b",
          occurrence: "toolB",
          connector: "pin",
          dock: {occurrence: "dockB", connector: "pin"},
          identityCode: 2
        }
      ]
    };
    final mission:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "robotController",
      toolChanger: changer,
      steps: [
        {kind: "pick", at: {occurrence: "arm", connector: "pin"}},
        {kind: "changeTool", targetToolId: "cup", timeoutSeconds: 30},
        {kind: "pick", at: {occurrence: "arm", connector: "pin"}}
      ]
    };
    final restoredMissions = SceneArtifact.decode(SceneArtifact.encode(withData(data, null, null, null, false, null,
      null, null, false, null, false, [mission]))).missions;
    final restored = restoredMissions == null ? null : restoredMissions[0];
    check(restored != null && restored.toolChanger != null && restored.steps.length == 3
      && restored.steps[1].kind == "changeTool" && restored.steps[1].targetToolId == "cup",
      "CAD tool changer validates and round trips an explicit handling-tool exchange");

    assembly.occurrences.push({id: "toolB/tip", definition: "body", initialPose: frame});
    assembly.joints.push({
      id: "parked-tool",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: "dockB",
      parentConnector: "pin",
      child: "toolB",
      childConnector: "pin",
      axis: AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    assembly.joints.push({
      id: "tool-tip",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: "toolB",
      parentConnector: "pin",
      child: "toolB/tip",
      childConnector: "pin",
      axis: AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    final tools = data.robotTools;
    if (tools == null) throw "Expected robot tools";
    final nestedTools:Array<SceneArtifactRobotTool> = [
      tools[0],
      {
        kind: tools[1].kind,
        controller: tools[1].controller,
        members: tools[1].members.concat(["toolB/tip"]),
        suction: tools[1].suction,
        contact: {occurrence: "toolB/tip", connector: "pin"},
        suctionContacts: tools[1].suctionContacts,
        channel: tools[1].channel
      }
    ];
    final nestedData = withData(data, null, null, null, false, null, null, null, false, null, false, [mission], false,
      nestedTools);
    SceneArtifact.assignToolControllers(nestedData);
    final decodedTools = SceneArtifact.decode(SceneArtifact.encode(nestedData)).robotTools;
    check(nestedTools[1].controller == "robotController" && decodedTools != null
      && decodedTools[1].contact.occurrence == "toolB/tip",
      "A parked tool's nested TCP belongs to the changer arm, not the dock's kinematic tree");

    function changerWith(target:String, ?stepTool:String, ?id1:Int,
        ?sigs:Array<SceneArtifactCellSignal>):SceneArtifactData {
      final ch:SceneArtifactToolChanger = {
        master: changer.master,
        lockOutput: changer.lockOutput,
        lockedInput: changer.lockedInput,
        identityInputs: changer.identityInputs,
        initialToolId: changer.initialToolId,
        maximumObservationAgeSeconds: changer.maximumObservationAgeSeconds,
        tools: [
          changer.tools[0],
          {
            id: changer.tools[1].id,
            channel: changer.tools[1].channel,
            occurrence: changer.tools[1].occurrence,
            connector: changer.tools[1].connector,
            dock: changer.tools[1].dock,
            identityCode: id1 ?? changer.tools[1].identityCode
          }
        ]
      };
      return withData(nestedData, null, null, null, false, null, null, null, false, null, false, [{
        controllerId: "robotController",
        toolChanger: ch,
        steps: [
          mission.steps[0],
          {kind: "changeTool", targetToolId: target, timeoutSeconds: 30},
          {kind: "pick", at: {occurrence: "arm", connector: "pin"}, tool: stepTool}
        ]
      }], false, null, false, null, false, null, null, false, sigs);
    }
    rejects(() -> SceneArtifact.encode(changerWith("cup", "grip-a")),
      "handling step cannot select a parked physical tool channel");
    rejects(() -> SceneArtifact.encode(changerWith("gripper")),
      "tool changer cannot exchange to its already-mounted identity");
    rejects(() -> SceneArtifact.encode(changerWith("cup", null, 1)), "tool changer identity codes are unique");
    rejects(() -> SceneArtifact.encode(changerWith("cup", null, null, [])),
      "tool changer lock command must be wired from the robot controller");
  }
}
