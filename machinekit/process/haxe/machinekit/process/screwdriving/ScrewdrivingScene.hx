package machinekit.process.screwdriving;

import cadkit.modeling.AssemblyState;
import machinekit.assembly.MachineAssembly;
import machinekit.process.screwdriving.ScrewStaging;
import machinekit.process.screwdriving.TighteningPrograms.TighteningPolicy;
import machinekit.screwdriving.Fastening;
import machinekit.standard.ScrewFastener;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneScrewDefinition;
import materia.project.SceneScrewDefinition.SceneScrew;
import materia.project.SceneScrewDefinition.ScrewSimulationSettings;
import materia.project.ThreadRenderData;

/** Fresh mission geometry from a qualified connection and the exported named thread packet. */
class ScrewdrivingScene {
  static function hole(thread:ThreadRenderData, metres:Float):AssemblyFrame {
    var x = thread.xDirection, z = thread.direction;
    var y = [z[1] * x[2] - z[2] * x[1], z[2] * x[0] - z[0] * x[2], z[0] * x[1] - z[1] * x[0]];
    return AssemblyFrames.fromRotationMatrix(thread.origin[0] * metres,
      thread.origin[1] * metres,
      thread.origin[2] * metres,
      [x[0], y[0], z[0], x[1], y[1], z[1], x[2], y[2], z[2]]);
  }
  public static function fromFastening(source:MachineAssembly,
      fastening:Fastening,
      prefix:String,
      scene:SceneArtifactData,
      presenter:String,
      presentedScrew:String,
      presentSensor:String,
      slot:Int,
      policy:TighteningPolicy,
      simulation:ScrewSimulationSettings,
      approach:Float = 0.04):SceneScrew {
    var definition = scene.assemblyDefinition;
    if (definition == null) throw '${fastening.name()}: screw mission needs an exported assembly';
    var flat = AssemblyDefinitionFlattener.flatten(definition);
    var state = new AssemblyState(flat, scene.assemblyState);
    var screwId = prefix + fastening.screw.member,
      frameId = prefix + fastening.threaded.member,
      clampedId = prefix + fastening.clamped.member;
    var members = [for (item in source.components()) if (item.id == fastening.screw.member) item.component];
    if (members.length != 1 || !(members[0] is ScrewFastener)) throw '${fastening.name()}: driven component is missing';
    var screw = cast(members[0], ScrewFastener);
    var occurrences = [for (item in flat.occurrences) if (item.id == frameId) item];
    if (occurrences.length != 1) throw '${fastening.name()}: threaded occurrence "$frameId" is missing';
    var clampedOccurrences = [for (item in flat.occurrences) if (item.id == clampedId) item];
    if (clampedOccurrences.length != 1) throw '${fastening.name()}: clamped occurrence "$clampedId" is missing';
    var packets:Array<ThreadRenderData> = [];
    for (part in scene.parts) if (part.id == occurrences[0].definition) {
      var threads = part.threads;
      if (threads
        != null) for (thread in threads) if (thread.faceName == fastening.threaded.faceName) packets.push(thread);
    }
    if (packets.length != 1) throw '${fastening.name()}: exact named thread packet is missing or ambiguous';
    var metres = scene.metresPerUnit, thread = packets[0];
    var socket = screw.driveFrame(), target = state.worldPose(frameId);
    var seat =
      AssemblyFrames.fromTransform(AssemblyFrames.toTransform(AssemblyFrames.compose(AssemblyFrames.inverse(target),
      AssemblyFrames.compose(state.worldPose(screwId), socket)),
      metres));
    var lead = hole(thread, metres), axis = AssemblyFrames.transformVector(lead, 0, 0, 1);
    var local = source.solvedPoses().get(fastening.threaded.member);
    if (local == null) throw '${fastening.name()}: source threaded pose is missing';
    var tip = AssemblyFrames.transformPoint(AssemblyFrames.inverse(local),
      fastening.tip.x,
      fastening.tip.y,
      fastening.tip.z);
    var runDown = (tip.x
      * metres - lead.x) * axis.x + (tip.y * metres - lead.y) * axis.y + (tip.z * metres - lead.z) * axis.z;
    var entry:AssemblyFrame = {
      x: seat.x - axis.x * runDown,
      y: seat.y - axis.y * runDown,
      z: seat.z - axis.z * runDown,
      qx: seat.qx,
      qy: seat.qy,
      qz: seat.qz,
      qw: seat.qw
    };
    var pickup =
      AssemblyFrames.fromTransform(AssemblyFrames.toTransform(AssemblyFrames.compose(AssemblyFrames.inverse(state.worldPose(presenter)),
      AssemblyFrames.compose(state.worldPose(presentedScrew), socket)),
      metres));
    var job:SceneScrew = {delivery: Presented,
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
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Screw execution needs its CAD assembly";
    var flat = AssemblyDefinitionFlattener.flatten(definition), state = new AssemblyState(flat, scene.assemblyState);
    var removed:Array<String> = [], removedSet:Map<String, Bool> = [];
    var freed:Array<String> = [];
    for (supply in supplies) {
      if (!removedSet.exists(supply.template)) {
        removedSet.set(supply.template, true);
        removed.push(supply.template);
      }
      freed.push(supply.body);
    }
    var stagedOccurrences = flat.occurrences.copy();
    for (supply in supplies) {
      var bodyIndices = [for (i in 0...stagedOccurrences.length) if (stagedOccurrences[i].id == supply.body) i];
      var originals = [for (item in stagedOccurrences) if (item.id == supply.like) item];
      if (originals.length != 1) throw 'Supply "${supply.body}" has no exact source component';
      var pose = state.worldPose(supply.template);
      if (bodyIndices.length == 0) stagedOccurrences.push({
        id: supply.body,
        definition: originals[0].definition,
        initialPose: pose
      });
      else if (bodyIndices.length == 1) {
        var existing = stagedOccurrences[bodyIndices[0]];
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
        else throw 'Supply "${supply.body}" has ambiguous body identity';
    }
    var stagedJoints =
      [for (joint in flat.joints) if (freed.indexOf(joint.parent) < 0 && freed.indexOf(joint.child) < 0) joint];
    var mates = flat.mates;
    var stagedMates = mates == null ? null
      : [for (mate in mates) if (freed.indexOf(mate.first) < 0 && freed.indexOf(mate.second) < 0) mate];
    var stagedFlat:materia.assembly.AssemblyDefinition = {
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
      sheets: scene.sheets,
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
    var previous = stagedScene.assemblyState;
    if (previous == null) throw "Screw execution lost its initial state";
    // Restore through the record boundary: driven follower coordinates are
    // observations, not independent commands (the shared main staging rule).
    var joints = [for (joint in stagedFlat.joints) joint.id];
    var execution = new AssemblyState(stagedFlat,
      {
        schemaVersion: previous.schemaVersion,
        definition: stagedFlat.id,
        jointCoordinates: [for (coordinate in previous.jointCoordinates)
          if (joints.indexOf(coordinate.joint) >= 0) coordinate],
        rootPoses: [for (root in previous.rootPoses) if (freed.indexOf(root.occurrence) < 0) root]
      });
    return {
      sheets: stagedScene.sheets,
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
