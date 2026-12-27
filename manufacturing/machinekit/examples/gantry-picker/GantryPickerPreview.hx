import machinekit.assembly.AssemblyPreview;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Materia project entrypoint for the belt-driven Cartesian picker. */
class GantryPickerPreview {
  public static function picker():Bytes return build(false);
  public static function yawPicker():Bytes return build(true);

  static function build(yaw:Bool):Bytes {
    var picker = new GantryPicker(yaw
      ? machinekit.gantry.GantrySpec.GantryHead.C : machinekit.gantry.GantrySpec.GantryHead.None);
    var baseScene = AssemblyPreview.scene(picker, "gantry-picker");
    var steps:Array<materia.project.SceneArtifact.SceneArtifactMissionStep> = [];
    for (index in 0...GantryPicker.BOX_COUNT) {
      var pick:materia.project.SceneArtifact.SceneArtifactMissionStep = yaw
        ? {
          kind: "pick",
          at: {occurrence: "box" + index, connector: "top"},
          yaw: 0.0
        }
        : {
          kind: "pick",
          at: {occurrence: "box" + index, connector: "top"}
        };
      var place:materia.project.SceneArtifact.SceneArtifactMissionStep = yaw
        ? {
          kind: "place",
          at: {occurrence: "slot" + index, connector: "top"},
          yaw: (index % 2 == 0 ? 1 : -1) * Math.PI / 2
        }
        : {
          kind: "place",
          at: {occurrence: "slot" + index, connector: "top"}
        };
      steps.push(pick);
      steps.push(place);
    }
    var scene:materia.project.SceneArtifact.SceneArtifactData = {
      sheets: baseScene.sheets,
      lengthUnit: baseScene.lengthUnit,
      metresPerUnit: baseScene.metresPerUnit,
      parts: baseScene.parts,
      assemblyDefinition: baseScene.assemblyDefinition,
      assemblyState: baseScene.assemblyState,
      presentation: baseScene.presentation,
      recipeDocument: baseScene.recipeDocument,
      recipeDiagnostics: baseScene.recipeDiagnostics,
      machining: baseScene.machining,
      mobileBase: baseScene.mobileBase,
      missions: [{loop: false,
        steps: steps, powerUpSideOffsets: [{homeSwitch: "switchYRighthome", offset: 0.001}]}],
      robotTools: machinekit.robot.RobotScene.robotTools(picker.tool, "tool"),
      robotSensors: baseScene.robotSensors,
      machineMotion: baseScene.machineMotion,
      controllers: baseScene.controllers,
      signals: baseScene.signals,
      project: baseScene.project,
      printing: baseScene.printing,
      wireCutting: baseScene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }
}

class GantryPickerChecks {
  public static function run():Void {
    var scene = SceneArtifact.decode(GantryPickerPreview.picker());
    var definition = scene.assemblyDefinition;
    if (definition == null || scene.missions == null
      || scene.missions[0].steps.length != 12) {
      throw "Gantry picker needs six pick/place pairs";
    }
    if (scene.robotTools == null || scene.robotTools.length != 1
      || scene.robotTools[0].sensor == null) {
      throw "Gantry picker needs a sensed suction tool";
    }
    var axes = [for (joint in definition.joints) if ('${joint.type}' == "prismatic") joint.id];
    if (axes.length != 3 || !axes.contains("x") || !axes.contains("y")
      || !axes.contains("z")) {
      throw "Gantry picker needs three physical translational leaders";
    }
    var rejected = false;
    var withMachining:materia.project.SceneArtifact.SceneArtifactData = {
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
    var yawScene = SceneArtifact.decode(GantryPickerPreview.yawPicker());
    var yawMissions = yawScene.missions;
    if (yawMissions == null
      || yawMissions[0].steps[1].yaw != Math.PI / 2 || yawMissions[0].steps[3].yaw
      != -Math.PI / 2) {
      throw "The C-head picker must retain its requested pallet headings";
    }
    var yawMission:materia.project.SceneArtifact.SceneArtifactMission = yawMissions[0];
    var yawDefinition = yawScene.assemblyDefinition;
    if (yawDefinition == null || [for (joint in yawDefinition.joints) if (joint.id
      == "head/c") joint].length != 1) {
      throw "The yaw picker needs an included C head";
    }
    var yawSteps = yawMission.steps.copy();
    var firstStep = yawSteps[0];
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
    var badYawMissions = yawMissions.copy();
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
    var badYawScene:materia.project.SceneArtifact.SceneArtifactData = {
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

function main():Void GantryPickerChecks.run();
