package materia.machine.testing;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.robot.RobotScene;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.process.screwdriving.ScrewdrivingScene;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;

/** One explicitly qualified M6 cycle fixture, with the identified CAD screw staged in the presenter. */
class ScrewdrivingOnePreviewFixture {
  public static function scene():SceneArtifactData {
    final cell = ScrewdrivingCellFixture({
      bit: materia.machine.screwdriving.ScrewdriverBit(HexSocket(5), 45, 6, 0.05),
      bearing: materia.machine.standard.DeepGrooveBearing.metric("6003")
    });
    cell.work.declareFastening("flange/screw1",
      null,
      {minimum: 0.2, maximum: 1.0},
      {torqueNm: 9.9, source: "simulation-reference:robot-screwdriver/M6"});
    ScrewdrivingChecksFixture.check(cell);
    final found = [for (item in cell.work.fastenings().require()) if (item.screw.member == "flange/screw1") item];
    if (found.length != 1) throw "Drive-one cell needs its named screw1 fastening";
    var scene = AssemblyPreview.scene(cell, "screwdriving-one");
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: ScrewdrivingPreviewFixture.state(cell, "screwdriving-one").record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: RobotScene.robotTools(cell.arm.tool, "arm/tool"),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    SceneArtifact.assignToolControllers(scene);
    final job = ScrewdrivingScene.fromFastening(cell.work,
      found[0],
      "work/",
      scene,
      {
        presenter: "presenter/nest",
        presentedScrew: "presenter/screw",
        presentSensor: "presenter/part-present",
        slot: 1
      },
      {
        policy: {
          runDownSpeed: 20,
          finalSpeed: 2,
          runDownTorqueLimit: 1,
          finalTorqueLimit: 19.5,
          maximumRunDownAngle: 180,
          minimumStroke: 2,
          maximumStroke: 18
        },
        simulation: {
          leadInMm: 0.5,
          maximumAxisAngle: 0.1,
          prevailingTorque: 0.2,
          stiffnessNmPerRad: 40,
          stripTorque: 22
        }
      });
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Drive-one scene lost its assembly";
    var flat = AssemblyDefinitionFlattener.flatten(definition);
    final state = AssemblyState(flat, scene.assemblyState);
    ScrewdrivingExecutionFixture.align(cell, state, "presenter/screw");
    final alignedState = state.record();
    final pickupBody = state.worldPose("presenter/screw");
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: flat,
      assemblyState: alignedState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    scene = materia.project.SceneOccurrences.remove(scene, ["presenter/screw"]);
    flat = scene.assemblyDefinition ?? throw Exception("Drive-one scene lost its assembly");
    final updatedOccurrences = [for (item in flat.occurrences) {
      if (item.id == job.screw) {
        ({
          id: item.id,
          definition: item.definition,
          initialPose: pickupBody,
          assembly: item.assembly,
          grounded: item.grounded,
          includePath: item.includePath,
          visible: item.visible,
          groupPath: item.groupPath,
          selectionKinds: item.selectionKinds,
          includeFolder: item.includeFolder
        });
      } else {
        item;
      }
    }];
    final mates = flat.mates;
    flat = {
      schemaVersion: flat.schemaVersion,
      id: flat.id,
      lengthUnit: flat.lengthUnit,
      definitions: flat.definitions,
      occurrences: updatedOccurrences,
      joints: [for (edge in flat.joints) if (edge.parent != job.screw && edge.child != job.screw) edge],
      couplings: flat.couplings,
      assemblies: flat.assemblies,
      exposedConnectors: flat.exposedConnectors,
      mates: mates == null ? null : [for (mate in mates) if (mate.first != job.screw && mate.second != job.screw) mate],
      actuators: flat.actuators,
      encoders: flat.encoders,
      elasticNetworks: flat.elasticNetworks,
      sensors: flat.sensors,
      switches: flat.switches
    };
    final previous = scene.assemblyState;
    if (previous == null) throw "Drive-one scene lost its starting state";
    final execution = AssemblyState(flat);
    for (coordinate in previous.jointCoordinates) execution.setJoint(coordinate.joint, coordinate.value);
    for (root in previous.rootPoses) {
      if (root.occurrence != job.screw) {
        execution.setRootPose(root.occurrence,
          root.pose);
      }
    }
    var controllerId:Null<String> = null;
    final controllers = scene.controllers;
    if (controllers != null && controllers.length > 0) {
      final owners = [for (controller in controllers) if (controller.kind == "robot"
        && controller.joints.contains("arm/j1")) controller];
      if (owners.length != 1) throw "Drive-one cell needs its declared arm controller";
      controllerId = owners[0].id;
    }
    final primaryMission:materia.project.SceneArtifact.SceneArtifactMission = controllerId == null ? {
      steps: [{
        kind: "screw",
        extensions: [
          ScrewdrivingArtifact.screwExtension(materia.process
            .screwdriving.SceneScrewInvocation.ScrewInvocation.Single(job))
        ]
      }]
    } : {
      steps: [{
        kind: "screw",
        extensions: [
          ScrewdrivingArtifact.screwExtension(materia.process
            .screwdriving.SceneScrewInvocation.ScrewInvocation.Single(job))
        ]
      }],
      controllerId: controllerId
    };
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: flat,
      assemblyState: execution.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: [primaryMission],
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    return scene;
  }

  public static function one():Bytes return SceneArtifact.encode(scene());

  public static function check():Void {
    final restored = SceneArtifact.decode(ScrewdrivingOnePreviewFixture.one());
    if (restored.missions == null
      || ScrewdrivingArtifact.invocation(restored.missions[0].steps[0]) == null) {
      throw "Drive-one scene lost its fastening";
    }
    println("Screwdriving one-screw CAD mission passed");
  }
}
