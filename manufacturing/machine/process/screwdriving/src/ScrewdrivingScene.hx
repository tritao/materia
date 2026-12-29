package materia.machine.process.screwdriving;

import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.process.screwdriving.TighteningPrograms.TighteningPolicy;
import materia.machine.screwdriving.Fastening;
import materia.machine.standard.ScrewFastener;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneScrewDefinition;
import materia.project.SceneScrewDefinition.SceneScrew;
import materia.project.SceneScrewDefinition.ScrewSimulationSettings;
import materia.project.ThreadRenderData;

/** Presented screw supply source for `ScrewdrivingScene.fromFastening`. */
typedef ScrewSupplySource = {
  presenter:String,
  presentedScrew:String,
  presentSensor:String,
  slot:Int
}

/** Tightening policy, simulation model and approach distance for `ScrewdrivingScene.fromFastening`. */
typedef ScrewJobSettings = {
  policy:TighteningPolicy,
  simulation:ScrewSimulationSettings,
  ?approach:Float
}

/** Fresh mission geometry from a qualified connection and the exported named thread packet. */
class ScrewdrivingScene {
  static function hole(thread:ThreadRenderData, metres:Float):AssemblyFrame {
    final x = thread.xDirection;
    final z = thread.direction;
    final y = [z[1] * x[2] - z[2] * x[1], z[2] * x[0] - z[0] * x[2], z[0] * x[1] - z[1] * x[0]];
    return AssemblyFrames.fromRotationMatrix(thread.origin[0] * metres,
      thread.origin[1] * metres,
      thread.origin[2] * metres,
      [x[0], y[0], z[0], x[1], y[1], z[1], x[2], y[2], z[2]]);
  }
  public static function fromFastening(source:MachineAssembly,
      fastening:Fastening,
      prefix:String,
      scene:SceneArtifactData,
      supply:ScrewSupplySource,
      settings:ScrewJobSettings):SceneScrew {
    final presenter = supply.presenter;
    final presentedScrew = supply.presentedScrew;
    final presentSensor = supply.presentSensor;
    final slot = supply.slot;
    final policy = settings.policy;
    final simulation = settings.simulation;
    final approach = settings.approach ?? 0.04;
    final definition = scene.assemblyDefinition;
    if (definition == null) throw '${fastening.name()}: screw mission needs an exported assembly';
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final state = AssemblyState(flat, scene.assemblyState);
    final screwId = prefix + fastening.screw.member;
    final frameId = prefix + fastening.threaded.member;
    final clampedId = prefix + fastening.clamped.member;
    final members = [for (item in source.components()) if (item.id == fastening.screw.member) item.component];
    final screw = members.length == 1 ? members[0] as? ScrewFastener : null;
    if (screw == null) throw '${fastening.name()}: driven component is missing';
    final occurrences = [for (item in flat.occurrences) if (item.id == frameId) item];
    if (occurrences.length != 1) throw '${fastening.name()}: threaded occurrence "$frameId" is missing';
    final clampedOccurrences = [for (item in flat.occurrences) if (item.id == clampedId) item];
    if (clampedOccurrences.length != 1) throw '${fastening.name()}: clamped occurrence "$clampedId" is missing';
    final packets:Array<ThreadRenderData> = [];
    for (part in scene.parts) {
      if (part.id == occurrences[0].definition) {
        final threads = part.threads;
        if (threads
          != null) {
          for (thread in threads) {
            if (thread.faceName == fastening.threaded.faceName) packets.push(thread);
          }
        }
      }
    }
    if (packets.length != 1) throw '${fastening.name()}: exact named thread packet is missing or ambiguous';
    final metres = scene.metresPerUnit;
    final thread = packets[0];
    final socket = screw.driveFrame();
    final target = state.worldPose(frameId);
    final seat =
      AssemblyFrames.fromTransform(AssemblyFrames.toTransform(AssemblyFrames.compose(AssemblyFrames.inverse(target),
      AssemblyFrames.compose(state.worldPose(screwId), socket)),
      metres));
    final lead = hole(thread, metres);
    final axis = AssemblyFrames.transformVector(lead, 0, 0, 1);
    final local = source.solvedPoses().get(fastening.threaded.member);
    if (local == null) throw '${fastening.name()}: source threaded pose is missing';
    final tip = AssemblyFrames.transformPoint(AssemblyFrames.inverse(local),
      fastening.tip.x,
      fastening.tip.y,
      fastening.tip.z);
    final runDown = (tip.x
      * metres - lead.x) * axis.x + (tip.y * metres - lead.y) * axis.y + (tip.z * metres - lead.z) * axis.z;
    final entry:AssemblyFrame = AssemblyFrame(seat.x - axis.x * runDown, seat.y - axis.y * runDown,
      seat.z - axis.z * runDown, seat.qx, seat.qy, seat.qz, seat.qw);
    final pickup =
      AssemblyFrames.fromTransform(AssemblyFrames.toTransform(AssemblyFrames.compose(AssemblyFrames.inverse(state.worldPose(presenter)),
      AssemblyFrames.compose(state.worldPose(presentedScrew), socket)),
      metres));
    final job:SceneScrew = {delivery: Presented,
      fastening: fastening.name(), screw: screwId, frame: frameId, threadFace: fastening.threaded.faceName,
      clamped: clampedId, presenter: presenter, presentSensor: presentSensor,
      socket: AssemblyFrames.fromTransform(AssemblyFrames.toTransform(socket,
      metres)), pickup: pickup, entry: entry, seat: seat,
      hole: lead, leadMm: fastening.thread.pitch * fastening.thread.starts, hand: switch fastening.thread.hand {
        case RightHand:
          1;
        case LeftHand:
          -1;
      }, slot: slot,
        program: TighteningPrograms.fromFastening(fastening, policy).settings, simulation: simulation,
        approach: approach};
    SceneScrewDefinition.validateScene(job, flat, scene);
    return job;
  }

  public static function stage(scene:SceneArtifactData, supplies:Array<ScrewStaging>):SceneArtifactData {
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Screw execution needs its CAD assembly";
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final state = AssemblyState(flat, scene.assemblyState);
    final removed:Array<String> = [];
    final removedSet:Map<String, Bool> = [];
    final freed:Array<String> = [];
    for (supply in supplies) {
      if (!removedSet.exists(supply.template)) {
        removedSet.set(supply.template, true);
        removed.push(supply.template);
      }
      freed.push(supply.body);
    }
    final stagedOccurrences = flat.occurrences.copy();
    for (supply in supplies) {
      final bodyIndices = [for (i in 0...stagedOccurrences.length) if (stagedOccurrences[i].id == supply.body) i];
      final originals = [for (item in stagedOccurrences) if (item.id == supply.like) item];
      if (originals.length != 1) throw 'Supply "${supply.body}" has no exact source component';
      final pose = state.worldPose(supply.template);
      if (bodyIndices.length == 0) {
        stagedOccurrences.push({
          id: supply.body,
          definition: originals[0].definition,
          initialPose: pose
        });
      }
      else if (bodyIndices.length == 1) {
        final existing = stagedOccurrences[bodyIndices[0]];
        stagedOccurrences[bodyIndices[0]] = {
          id: existing.id,
          definition: existing.definition,
          initialPose: pose,
          assembly: existing.assembly,
          grounded: existing.grounded,
          includePath: existing.includePath,
          visible: existing.visible,
          groupPath: existing.groupPath,
          selectionKinds: existing.selectionKinds,
          includeFolder: existing.includeFolder
        };
      }
      else {
        throw 'Supply "${supply.body}" has ambiguous body identity';
      }
    }
    final stagedJoints =
      [for (joint in flat.joints) if (!freed.contains(joint.parent) && !freed.contains(joint.child)) joint];
    final mates = flat.mates;
    final stagedMates = mates == null ? null
      : [for (mate in mates) if (!freed.contains(mate.first) && !freed.contains(mate.second)) mate];
    final stagedFlat:materia.assembly.AssemblyDefinition = {
      schemaVersion: flat.schemaVersion,
      id: flat.id,
      lengthUnit: flat.lengthUnit,
      definitions: flat.definitions,
      occurrences: stagedOccurrences,
      joints: stagedJoints,
      couplings: flat.couplings,
      assemblies: flat.assemblies,
      exposedConnectors: flat.exposedConnectors,
      mates: stagedMates,
      actuators: flat.actuators,
      encoders: flat.encoders,
      elasticNetworks: flat.elasticNetworks,
      sensors: flat.sensors,
      switches: flat.switches
    };
    var stagedScene:SceneArtifactData = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: stagedFlat,
      assemblyState: scene.assemblyState,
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
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    stagedScene = materia.project.SceneOccurrences.remove(stagedScene, removed);
    final previous = stagedScene.assemblyState;
    if (previous == null) throw "Screw execution lost its initial state";
    // Restore through the record boundary: driven follower coordinates are
    // observations, not independent commands (the shared main staging rule).
    final joints = [for (joint in stagedFlat.joints) joint.id];
    final execution = AssemblyState(stagedFlat,
      {
        schemaVersion: previous.schemaVersion,
        definition: stagedFlat.id,
        jointCoordinates: [for (coordinate in previous.jointCoordinates)
          if (joints.contains(coordinate.joint)) coordinate],
        rootPoses: [for (root in previous.rootPoses) if (!freed.contains(root.occurrence)) root]
      });
    return {
      extensions: stagedScene.extensions,
      lengthUnit: stagedScene.lengthUnit,
      metresPerUnit: stagedScene.metresPerUnit,
      parts: stagedScene.parts,
      assemblyDefinition: stagedScene.assemblyDefinition,
      assemblyState: execution.record(),
      presentation: stagedScene.presentation,
      recipeDocument: stagedScene.recipeDocument,
      recipeDiagnostics: stagedScene.recipeDiagnostics,
      machining: stagedScene.machining,
      mobileBase: stagedScene.mobileBase,
      missions: stagedScene.missions,
      robotTools: stagedScene.robotTools,
      robotSensors: stagedScene.robotSensors,
      machineMotion: stagedScene.machineMotion,
      controllers: stagedScene.controllers,
      signals: stagedScene.signals,
      project: stagedScene.project,
      printing: stagedScene.printing,
      wireCutting: stagedScene.wireCutting
    };
  }
}
