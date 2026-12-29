import materia.machine.testing.GantryPickerPreviewFixture;
import materia.project.SceneArtifact;

/** Smoke checks for the belt-driven Cartesian gantry picker fixture. */
class GantryPickerChecks {
  public static function run():Void {
    final scene = SceneArtifact.decode(GantryPickerPreviewFixture.picker());
    final definition = scene.assemblyDefinition;
    if (definition == null || scene.missions == null
      || scene.missions[0].steps.length != 12) {
      throw "Gantry picker needs six pick/place pairs";
    }
    if (scene.robotTools == null || scene.robotTools.length != 1
      || scene.robotTools[0].sensor == null) {
      throw "Gantry picker needs a sensed suction tool";
    }
    final axes = [for (joint in definition.joints) if ('${joint.type}' == "prismatic") joint.id];
    if (axes.length != 3 || !axes.contains("x") || !axes.contains("y")
      || !axes.contains("z")) {
      throw "Gantry picker needs three physical translational leaders";
    }
    var rejected = false;
    final withMachining:materia.project.SceneArtifact.SceneArtifactData = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: {
        program: "M30",
        axes: ["x", "y", "z"],
        spindle: "tool",
        channelScope: "gantry-picker-test",
        workOffset: [0.0, 0.0, 0.0],
        tools: [],
        stocks: []
      },
      mobileBase: scene.mobileBase,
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
    try {
      SceneArtifact.encode(withMachining);
    } catch (error:Exception) rejected = '$error'
      == "Scene artifact CNC job and mission need distinct controller owners";
    if (!rejected) throw "A picker mission must reject simultaneous machining";
    final yawScene = SceneArtifact.decode(GantryPickerPreviewFixture.yawPicker());
    final yawMissions = yawScene.missions;
    if (yawMissions == null
      || yawMissions[0].steps[1].yaw != Math.PI / 2 || yawMissions[0].steps[3].yaw
      != -Math.PI / 2) {
      throw "The C-head picker must retain its requested pallet headings";
    }
    final yawMission:materia.project.SceneArtifact.SceneArtifactMission = yawMissions[0];
    final yawDefinition = yawScene.assemblyDefinition;
    if (yawDefinition == null || [for (joint in yawDefinition.joints) if (joint.id
      == "head/c") joint].length != 1) {
      throw "The yaw picker needs an included C head";
    }
    final yawSteps = yawMission.steps.copy();
    final firstStep = yawSteps[0];
    yawSteps[0] = {
      kind: firstStep.kind,
      configuration: firstStep.configuration,
      pose: firstStep.pose,
      at: firstStep.at,
      yaw: Math.NaN,
      toolYaw: firstStep.toolYaw,
      grasp: firstStep.grasp,
      weld: firstStep.weld,
      screw: firstStep.screw,
      joints: firstStep.joints,
      contactWork: firstStep.contactWork,
      signal: firstStep.signal,
      waitFor: firstStep.waitFor,
      poses: firstStep.poses,
      timeoutSeconds: firstStep.timeoutSeconds,
      approachDistance: firstStep.approachDistance,
      tool: firstStep.tool,
      targetToolId: firstStep.targetToolId,
      look: firstStep.look,
      toolRotation: firstStep.toolRotation,
      approachAxis: firstStep.approachAxis,
      bend: firstStep.bend,
      regrip: firstStep.regrip
    };
    final badYawMissions = yawMissions.copy();
    badYawMissions[0] = {
      screwFeeders: yawMission.screwFeeders,
      blowFeeds: yawMission.blowFeeds,
      screwEngagement: yawMission.screwEngagement,
      toolChanger: yawMission.toolChanger,
      screwEntrySearch: yawMission.screwEntrySearch,
      steps: yawSteps,
      loop: yawMission.loop,
      powerUpOffsets: yawMission.powerUpOffsets,
      powerUpSideOffsets: yawMission.powerUpSideOffsets,
      controllerId: yawMission.controllerId,
      expectedDurationSeconds: yawMission.expectedDurationSeconds
    };
    final badYawScene:materia.project.SceneArtifact.SceneArtifactData = {
      sheets: yawScene.sheets,
      lengthUnit: yawScene.lengthUnit,
      metresPerUnit: yawScene.metresPerUnit,
      parts: yawScene.parts,
      assemblyDefinition: yawScene.assemblyDefinition,
      assemblyState: yawScene.assemblyState,
      presentation: yawScene.presentation,
      recipeDocument: yawScene.recipeDocument,
      recipeDiagnostics: yawScene.recipeDiagnostics,
      machining: yawScene.machining,
      mobileBase: yawScene.mobileBase,
      missions: badYawMissions,
      robotTools: yawScene.robotTools,
      robotSensors: yawScene.robotSensors,
      machineMotion: yawScene.machineMotion,
      controllers: yawScene.controllers,
      signals: yawScene.signals,
      project: yawScene.project,
      printing: yawScene.printing,
      wireCutting: yawScene.wireCutting
    };
    rejected = false;
    try {
      SceneArtifact.encode(badYawScene);
    } catch (_:Exception) {
      rejected = true;
    }
    if (!rejected) throw "A pick must reject a non-finite heading";
    println("gantry picker: 1500 x 1000 x 500 mm, six cartons, dual Y, belt drives");
  }
}
