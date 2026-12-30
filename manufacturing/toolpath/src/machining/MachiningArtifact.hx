package materia.toolpath.machining;

import materia.assembly.AssemblyDefinition;
import materia.project.CabinetKind;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifactExtension;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.project.SceneArtifactValidator;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachining;
import std.wire.MessagePack;

/**
 * A machining job as a scene artifact extension. `validate` checks it against the artifact that carries it; the artifact
 * codec itself does not.
 */
class MachiningArtifact {
  public static inline final ID:String = "materia.process.machining";
  static inline final MAX_BYTES:Int = 8000000;

  public static function machiningExtension(job:SceneArtifactMachining):SceneArtifactExtension {
    final payload = MessagePack.encode(job);
    if (payload.length > MAX_BYTES) throw "Scene artifact machining job is too large";
    return {id: ID, payload: payload};
  }

  public static function machining(extensions:Null<Array<SceneArtifactExtension>>):Null<SceneArtifactMachining> {
    final payload = SceneArtifactExtensions.find(extensions, ID);
    if (payload == null) return null;
    return switch MessagePack.decode<SceneArtifactMachining>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene machining payload is corrupt";
    };
  }

  /**
   * Returns a copy of `data` with the job attached and the parts it compares the stock with marked as comparison
   * targets, so that no consumer renders or simulates them as bodies.
   */
  public static function attach(data:SceneArtifactData, job:SceneArtifactMachining):SceneArtifactData {
    final targets = targetParts(job);
    final parts = [
      for (part in data.parts)
        if (targets.exists(part.id)) {
          id: part.id,
          name: part.name,
          closed: part.closed,
          comparisonTarget: true,
          red: part.red,
          green: part.green,
          blue: part.blue,
          appearance: part.appearance,
          materialId: part.materialId,
          materialDensity: part.materialDensity,
          materialSpec: part.materialSpec,
          volume: part.volume,
          centerOfMass: part.centerOfMass,
          inertia: part.inertia,
          physicalMassKg: part.physicalMassKg,
          physicalMassDeclared: part.physicalMassDeclared,
          physicalInertiaKgM2: part.physicalInertiaKgM2,
          vertexCount: part.vertexCount,
          indexCount: part.indexCount,
          vertices: part.vertices,
          normals: part.normals,
          indices: part.indices,
          edgeSegments: part.edgeSegments,
          edgeIds: part.edgeIds,
          faceRanges: part.faceRanges,
          faceDescriptors: part.faceDescriptors,
          threads: part.threads,
          details: part.details
        } else part
    ];
    return SceneArtifactExtensions.withExtension({
      extensions: data.extensions,
      lengthUnit: data.lengthUnit,
      metresPerUnit: data.metresPerUnit,
      parts: parts,
      assemblyDefinition: data.assemblyDefinition,
      assemblyState: data.assemblyState,
      presentation: data.presentation,
      recipeDocument: data.recipeDocument,
      recipeDiagnostics: data.recipeDiagnostics,
      mobileBase: data.mobileBase,
      missions: data.missions,
      robotTools: data.robotTools,
      robotSensors: data.robotSensors,
      machineMotion: data.machineMotion,
      controllers: data.controllers,
      signals: data.signals,
      project: data.project
    }, machiningExtension(job));
  }

  static function targetParts(job:SceneArtifactMachining):Map<String, Bool> {
    final targets = Map<String, Bool>();
    if (job.target != null) targets.set(job.target, true);
    if (job.targets != null) {
      for (entry in job.targets) targets.set(entry.part, true);
    }
    return targets;
  }

  public static function validator():SceneArtifactExtensionValidator return validate;

  /** Check the machining job of an artifact whose header the project core has already validated. */
  public static function validate(data:SceneArtifactData):Void {
    final job = machining(data.extensions);
    if (job == null) return;
    final motion = data.machineMotion;
    if (motion != null && (motion.digitalProgram != null || motion.hobbing != null || motion.enclosureGuard != null))
      throw "Scene artifact machining job needs exclusive execution ownership";
    final parts = Map<String, Bool>();
    for (part in data.parts) parts.set(part.id, true);
    validateJob(job, parts, data.assemblyDefinition);
    final targets = targetParts(job);
    for (part in data.parts) {
      if (targets.exists(part.id) && part.comparisonTarget != true)
        throw 'Scene artifact machining target "${part.id}" must be marked as a comparison target';
    }
    validateOwnership(job, data);
  }

  /** The job runs on its own CNC controller, which drives all of its axes. */
  static function validateOwnership(job:SceneArtifactMachining, data:SceneArtifactData):Void {
    final missions = data.missions;
    if (missions != null) {
      for (program in missions) {
        if (job.controllerId == null || program.controllerId == null || job.controllerId == program.controllerId)
          throw "Scene artifact CNC job and mission need distinct controller owners";
      }
    }
    final controllers = data.controllers;
    if (controllers == null) return;
    final owners = [for (c in controllers) if (c.id == job.controllerId && c.kind == Cnc) c];
    if (job.controllerId == null || owners.length != 1)
      throw "Scene artifact machining job needs its CNC controller";
    for (axis in job.axes) {
      if (!owners[0].joints.contains(axis)) throw 'Scene artifact CNC axis "$axis" belongs to a different controller';
    }
  }

  static function validateJob(machining:SceneArtifactMachining,
      parts:Map<String, Bool>,
      definition:Null<AssemblyDefinition>):Void {
    function fail(detail:String):Void throw 'Scene artifact machining job $detail';
    if (machining.mission != null) {
      for (text in [machining.mission.id, machining.mission.label]) {
        if (text == null
          || text.trim() == "" || text.byteLength() > 500) {
          fail("has an invalid mission identity");
        }
        final textBytes = text.utf8Bytes();
        for (i in 0...textBytes.length) {
          if (textBytes.get(i) == 0) fail("has an invalid mission identity");
        }
      }
      if (machining.loop == true) fail("mission must finish rather than loop automatically");
    }
    SceneArtifactValidator.validatePowerUpOffsets(machining.powerUpOffsets, definition);
    SceneArtifactValidator.validatePowerUpSideOffsets(machining.powerUpSideOffsets, definition);
    SceneArtifactProgram.validate(machining);
    if (machining.channelScope == null) fail("has no process-channel scope");
    if (machining.channelScope != "") {
      for (part in machining.channelScope.split("/")) {
        if (part.trim()
          != part || part == "" || part == "." || part == "..") {
          fail("has an invalid process-channel scope");
        }
      }
    }
    if (definition == null) throw "Scene artifact machining job needs the machine's assembly definition";
    final occurrences = Map<String, Bool>();
    final joints = Map<String, Bool>();
    for (occurrence in definition.occurrences) occurrences.set(occurrence.id, true);
    for (joint in definition.joints) joints.set(joint.id, true);
    final setupIds = Map<String, Bool>();
    if (machining.setupJoints != null) {
      for (condition in machining.setupJoints) {
        if (!joints.exists(condition.joint) || setupIds.exists(condition.joint)
          || !Math.isFinite(condition.position)
          || !Math.isFinite(condition.tolerance)
          || condition.tolerance <= 0) {
          fail("has an invalid setup joint condition");
        }
        setupIds.set(condition.joint, true);
        if (machining.axes != null
          && machining.axes.contains(condition.joint)) {
          fail("setup condition cannot constrain a machining axis");
        }
      }
    }
    if (machining.axes == null || machining.axes.length != 3) fail("needs three axes");
    for (index in 0...3) {
      final axis = machining.axes[index];
      if (!joints.exists(axis) || machining.axes.indexOf(axis) != index) fail('axis "$axis" is not a distinct joint');
    }
    if (machining.rotaryAxis != null
      && (!joints.exists(machining.rotaryAxis) || machining.axes.contains(machining.rotaryAxis))) {
      fail('rotary axis "${machining.rotaryAxis}" is not a joint apart from the linear axes');
    }
    if (machining.kinematicPreview == true) {
      for (axis in machining.axes) {
        final limit:materia.assembly.AssemblyDefinition.AssemblyJointLimits = [for (j in definition.joints) if (j.id
          == axis) j.limits][0];
        final velocity = limit.velocity;
        final acceleration = limit.acceleration;
        if (velocity == null || acceleration == null
          || !Math.isFinite(velocity) || !Math.isFinite(acceleration) || velocity <= 0
          || acceleration
          <= 0) {
          fail("kinematic preview requires explicit positive velocity and acceleration bounds");
        }
      }
    }
    if (!occurrences.exists(machining.spindle)) fail('spindle "${machining.spindle}" is not an occurrence');
    if (machining.stocks == null) fail("needs a stock occurrence list");
    final stockIds = Map<String, Bool>();
    for (stock in machining.stocks) {
      if (!occurrences.exists(stock)) fail('stock "$stock" is not an occurrence');
      if (stockIds.exists(stock)) fail('stock "$stock" is listed more than once');
      stockIds.set(stock, true);
    }
    if (machining.sacrificial != null) {
      for (id in machining.sacrificial) {
        if (!occurrences.exists(id))
          fail('sacrificial part "$id" is not an occurrence');
      }
    }
    if (machining.toolPart != null
      && !occurrences.exists(machining.toolPart)) {
      fail('tool part "${machining.toolPart}" is not an occurrence');
    }
    if (machining.workOffset == null || machining.workOffset.length != 3
      || !Math.isFinite(machining.workOffset[0])
      || !Math.isFinite(machining.workOffset[1])
      || !Math.isFinite(machining.workOffset[2])) {
      fail("needs a finite work offset");
    }
    final load = machining.loadPosition;
    if (load != null
      && (load.length != 3 || !Math.isFinite(load[0]) || !Math.isFinite(load[1])
      || !Math.isFinite(load[2]))) {
      fail("needs a finite three-axis load position");
    }
    final offsets = Map<Int, Bool>();
    offsets.set(54, true);
    if (machining.workOffsets != null) {
      for (entry in machining.workOffsets) {
        if (entry.number < 55 || entry.number > 59 || offsets.exists(entry.number)
          || entry.offset == null || entry.offset.length != 3) {
          fail("has an invalid or duplicate additional work offset");
        }
        for (value in entry.offset) {
          if (!Math.isFinite(value)) fail("has a non-finite work offset");
        }
        offsets.set(entry.number, true);
      }
    }
    final stockSpacing = machining.stockSpacing;
    if (stockSpacing != null
      && (!Math.isFinite(stockSpacing) || stockSpacing <= 0)) {
      fail("needs positive finite stock spacing");
    }
    final targetIds = Map<String, Bool>();
    final targets = machining.targets;
    if (targets != null) {
      if (machining.target != null) fail("cannot combine legacy target and per-part targets");
      for (entry in targets) {
        if (entry.id == null || entry.id.trim() == "" || targetIds.exists(entry.id)
          || !parts.exists(entry.part) || !stockIds.exists(entry.stock) || entry.position == null
          || entry.position.length != 3
          || !Math.isFinite(entry.angle)) {
          fail("has an invalid per-part target");
        }
        for (value in entry.position) {
          if (!Math.isFinite(value))
            fail("has a non-finite target position");
        }
        targetIds.set(entry.id, true);
      }
    }
    if (machining.tools == null || machining.tools.length == 0) fail("needs a tool table");
    final numbers = Map<Int, Bool>();
    for (tool in machining.tools) {
      if (tool.number <= 0
        || numbers.exists(tool.number)) {
        fail('has a duplicate or invalid tool number ${tool.number}');
      }
      numbers.set(tool.number, true);
      if (!Math.isFinite(tool.length)
        || tool.length <= 0) {
        fail('tool ${tool.number} needs a positive length');
      }
      if (tool.profile == null || tool.profile.length == 0) fail('tool ${tool.number} has no profile');
      for (row in tool.profile) {
        if (row == null) throw 'Scene artifact machining job tool ${tool.number} has an empty profile row';
        for (value in row) {
          if (!Math.isFinite(value)) fail('tool ${tool.number} profile is not finite');
        }
      }
    }
    if (machining.loadedTool != null && !numbers.exists(machining.loadedTool))
      fail('starts with tool ${machining.loadedTool}, which is not in its tool table');
    if (machining.target != null
      && !parts.exists(machining.target)) {
      fail('target "${machining.target}" is not one of its parts');
    }
    final controller = machining.controller;
    if (controller != null && controller.stepTickHz < 1) fail("has a controller with no step rate");
  }
}
