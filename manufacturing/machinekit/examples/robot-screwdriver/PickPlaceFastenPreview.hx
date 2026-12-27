import cadkit.modeling.AssemblyState;
import machinekit.assembly.AssemblyPreview;
import machinekit.robot.RobotScene;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;

/** CAD cell and controller ownership for the two-arm assembly cycle. */
class PickPlaceFastenPreview {
  public static function scene():SceneArtifactData {
    var cell = new PickPlaceFastenCell();
    var scene = AssemblyPreview.scene(cell, "pick-place-fasten");
    scene = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: ScrewdrivingPreview.state(cell, "pick-place-fasten").record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: RobotScene.robotTools(cell.arm.tool, "arm/tool").concat(RobotScene.robotTools(cell.handling.tool,
        "handling/tool")),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    SceneArtifact.assignToolControllers(scene);
    return scene;
  }
  public static function cell():Bytes return SceneArtifact.encode(scene());

  /** First commissioning stage keeps the plate fixed; the full cycle also loads and unloads it. */
  public static function cycleScene(housingOnly:Bool = false):SceneArtifactData {
    var equipment = new PickPlaceFastenCell();
    var scene = ScrewdrivingAssemblyPreview.scene(false, false, false, false, false, equipment);
    var robotTools = scene.robotTools;
    if (robotTools == null) throw "Assembly cycle lost its robot tools";
    scene = {
      sheets: scene.sheets,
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
      missions: scene.missions,
      robotTools: robotTools.concat(RobotScene.robotTools(equipment.handling.tool, "handling/tool")),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    SceneArtifact.assignToolControllers(scene);
    var definition = scene.assemblyDefinition;
    var missions = scene.missions;
    if (definition == null || missions == null
      || missions.length != 1) {
      throw "Assembly cycle lost its fastening program or CAD definition";
    }
    var state = new AssemblyState(definition, scene.assemblyState);
    var fastening = missions[0];
    var steps = fastening.steps;
    for (i in 0...steps.length) {
      var step = steps[i];
      if (step.screw != null) {
        switch step.screw {
          case Single(job):
            steps[i] = {
              kind: step.kind,
              configuration: step.configuration,
              pose: step.pose,
              at: step.at,
              yaw: step.yaw,
              toolYaw: step.toolYaw,
              grasp: step.grasp,
              weld: step.weld,
              screw: materia.project.SceneScrewInvocation.ScrewInvocation.Required(job),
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
              bend: step.bend,
              regrip: step.regrip
            };
          case _:
            throw "Assembly cycle expects independently qualified single-pass fastenings";
        }
      }
    }
    var screwPark = [for (i in 1...7) {
      joint: 'arm/j$i', position: state.joint('arm/j$i')
    }];
    steps.insert(0,
      {kind: "waitFor", waitFor: {name: PickPlaceFastenCell.PART_READY, value: true, timeout: 180}});
    // Park the six arm axes independently of the tool's passive feed and process spindle.
    steps.push({
      kind: "moveJoints",
      at: {occurrence: "arm/toolFlange", connector: "face"},
      joints: screwPark,
      timeoutSeconds: 60
    });
    steps.push({kind: "signal", signal: {name: PickPlaceFastenCell.FASTENED, value: true}});
    steps.push({kind: "waitFor",
      waitFor: {name: PickPlaceFastenCell.PART_READY, value: false, timeout: 180}});
    steps.push({kind: "signal", signal: {name: PickPlaceFastenCell.FASTENED, value: false}});
    // A free plate must receive thread reactions through the physical screw joint.
    // These are the SD13 simulation commissioning limits, not a hardware clamp recipe.
    missions[0] = {
      screwFeeders: fastening.screwFeeders,
      blowFeeds: fastening.blowFeeds,
      screwEngagement: {
        mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread,
        maximumAxialForceN: 200,
        threadStiffnessNPerM: 1.0e7
      },
      toolChanger: fastening.toolChanger,
      screwEntrySearch: fastening.screwEntrySearch,
      steps: steps,
      loop: fastening.loop,
      powerUpOffsets: fastening.powerUpOffsets,
      powerUpSideOffsets: fastening.powerUpSideOffsets,
      controllerId: fastening.controllerId,
      expectedDurationSeconds: fastening.expectedDurationSeconds
    };
    missions.push({
      controllerId: PickPlaceFastenCell.HANDLING_CONTROLLER,
      loop: false,
      steps: PickPlaceFastenMission.handling(equipment, housingOnly)
    });
    var freed = ["work/flange/housing"];
    if (!housingOnly) freed.push("work/plate");
    var poses:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame> = [
      "work/flange/housing" => state.worldConnector("housingTray/seat-r0-c0-x-1-y-1", "seat"),
      "work/plate" => state.worldConnector("plateTray/seat-r0-c0-x-1-y-1", "seat")
    ];
    var updatedOccurrences = [for (occurrence in definition.occurrences) {
      if (freed.contains(occurrence.id)) {
        var pose = poses.get(occurrence.id);
        if (pose == null) throw 'Missing initial pose for "${occurrence.id}"';
        {
          id: occurrence.id,
          definition: occurrence.definition,
          initialPose: pose,
          assembly: occurrence.assembly,
          grounded: occurrence.grounded,
          includePath: occurrence.includePath,
          visible: occurrence.visible,
          groupPath: occurrence.groupPath,
          selectionKinds: occurrence.selectionKinds,
          includeFolder: occurrence.includeFolder
        };
      } else {
        occurrence;
      }
    }];
    definition = {
      schemaVersion: definition.schemaVersion,
      id: definition.id,
      lengthUnit: definition.lengthUnit,
      definitions: definition.definitions,
      occurrences: updatedOccurrences,
      joints: [for (joint in definition.joints) if (!freed.contains(joint.parent)
        && !freed.contains(joint.child)) joint],
      couplings: definition.couplings,
      assemblies: definition.assemblies,
      exposedConnectors: definition.exposedConnectors,
      mates: definition.mates == null ? null : [for (mate in definition.mates) if (!freed.contains(mate.first)
        && !freed.contains(mate.second)) mate],
      actuators: definition.actuators,
      encoders: definition.encoders,
      elasticNetworks: definition.elasticNetworks,
      sensors: definition.sensors,
      switches: definition.switches
    };
    var previous = state.record();
    var execution = new AssemblyState(definition,
      {
        schemaVersion: previous.schemaVersion,
        definition: definition.id,
        jointCoordinates: previous.jointCoordinates,
        rootPoses: [for (root in previous.rootPoses) if (!freed.contains(root.occurrence)) root]
      });
    scene = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: definition,
      assemblyState: execution.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: missions,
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
  public static function cycle():Bytes return SceneArtifact.encode(cycleScene());
  public static function housingOnly():Bytes return SceneArtifact.encode(cycleScene(true));

  public static function main():Void {

    var scene = SceneArtifact.decode(PickPlaceFastenPreview.cell());
    if (scene.controllers == null || scene.controllers.length != 2 || scene.robotTools == null
      || scene.robotTools.length != 3) {
      throw "Assembly cell needs its two controllers and three fixed tools";
    }
    for (tool in scene.robotTools) {
      if (tool.controller
        != (tool.kind == "screwdriver"
        ? PickPlaceFastenCell.FASTENING_CONTROLLER : PickPlaceFastenCell.HANDLING_CONTROLLER)) {
        throw "Every assembly-cell tool must belong to its physical arm's controller";
      }
    }
    if (scene.signals == null
      || scene.signals.length != 2) {
      throw "Assembly cell needs its part-ready and fastened controller handshakes";
    }
    trace("Pick, place and fasten CAD cell passed");
    var cycle = SceneArtifact.decode(PickPlaceFastenPreview.housingOnly());
    if (cycle.missions == null
      || cycle.missions.length != 2) {
      throw "Assembly cycle needs one program per robot controller";
    }
    trace("Pick, place and fasten controller programs passed");
  }
}
