package app.headless;

import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.material.MaterialLibrary;
import materia.project.MeshMassProperties;
import materia.project.PatternTexture;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedProjectCache;
import materia.project.scene.PreparedSceneCaches;
import materia.project.scene.PreparedSceneCodec;
import materia.project.scene.ProjectLoadControl;
import materia.project.scene.ProjectScenePreparation;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import std.bytes.Bytes;
import std.crypto.Sha256;

/** Materializes immutable artifact bytes without knowing how they were produced or stored. */
class ProjectArtifactLoader<Model> {
  final cache:Null<PreparedSceneCaches.PreparedSceneCacheContext>;
  final programReader:Null<(String) -> Bytes>;
  /** `validation` says how the extension records of the artifacts loaded are checked. */
  public function new(final contributors:ProjectContributors<Model>, final validation:SceneArtifactValidation,
      ?cache:PreparedSceneCaches.PreparedSceneCacheContext,
      ?programReader:(String) -> Bytes) {
    this.cache = cache;
    this.programReader = programReader;
  }

  public function load(snapshot:Bytes,
      ?control:ProjectLoadControl, ?preparedBytes:Bytes, persistPrepared:Bool = false):GeneratedAssemblyScene<Model> {
    final loaded = loadInternal(snapshot, control, preparedBytes, persistPrepared, true);
    if (loaded == null) throw "Project preparation produced no scene";
    return loaded;
  }

  /** Fast cache path: never computes missing preparation on the caller's thread. */
  public function tryLoadCached(snapshot:Bytes, ?control:ProjectLoadControl):Null<GeneratedAssemblyScene<Model>> {
    return loadInternal(snapshot, control, null, false, false);
  }

  function loadInternal(snapshot:Bytes,
      control:Null<ProjectLoadControl>,
      preparedBytes:Null<Bytes>,
      persistPrepared:Bool,
      allowPreparation:Bool):Null<GeneratedAssemblyScene<Model>> {
    control?.throwIfCancelled();
    control?.phase("Decoding the artifact");
    final artifact = SceneArtifact.decodeView(snapshot);
    SceneArtifactExtensions.validateWith(artifact, validation);
    control?.phase("Hashing the artifact");
    final artifactHash = PreparedProjectCache.hex(Sha256.digest(snapshot));
    control?.phase("Setting up the assembly");
    final records:Array<SceneObjectData> = [];
    final geometryBySnapshot:Map<String, GeometryData> = Map();
    final patternTexturesBySnapshot:Map<String, PatternTexture> = Map();
    final scale = artifact.metresPerUnit;
    final poses:Map<String, AssemblyFrame> = Map();
    final partNumbers = Map<String, String>();
    var labels = Map<String, String>();
    var runtimeState:Null<ProjectContributors.AssemblyEvaluation<Model>> = null;
    var assemblyDefinition = artifact.assemblyDefinition;
    if (assemblyDefinition != null) {
      runtimeState = contributors.evaluate(assemblyDefinition, artifact.assemblyState, null, true);
      assemblyDefinition = runtimeState.definition;
      for (occurrence in assemblyDefinition.occurrences) {
        poses.set(occurrence.id, runtimeState.worldPose(occurrence.id));
      }
      final siblings = Map<String, Array<String>>();
      for (occurrence in assemblyDefinition.occurrences) {
        final parent = occurrence.groupPath ?? (if (occurrence.includePath == null) "" else occurrence.includePath);
        var ids = siblings.get(parent);
        if (ids == null) {
          ids = [];
          siblings.set(parent, ids);
        }
        ids.push(occurrence.id);
      }
      for (ids in siblings) {
        for (id => label in AssemblyBodies.occurrenceLabels(ids)) labels.set(id, label);
      }
    } else {
      labels = AssemblyBodies.occurrenceLabels([for (part in artifact.parts) part.id]);
    }

    final texture = contributors.textures(artifact, assemblyDefinition);
    final boundsByDefinition:Map<String, {minimum:Array<Float>, maximum:Array<Float>}> = Map();
    final geometryKeyByDefinition:Map<String, String> = Map();
    final localCentersByDefinition:Map<String, Array<Float>> = Map();
    final faceDescriptorsByDefinition:Map<String, String> = Map();
    final physicalParts:Array<AssemblyPhysicalPart> = [];
    final components = ProjectScenePreparation.components(artifact);
    control?.phase("Identifying prepared data");
    final preparedCache = PreparedProjectCache(artifactHash, cache);
    control?.phase("Reading prepared geometry and physics");
    var prepared = preparedBytes == null ? preparedCache.read(components) : PreparedSceneCodec.decode(preparedBytes,
      components);
    final cacheHit = prepared != null;
    if (cacheHit && preparedBytes == null) println("Materia project: reused prepared geometry and physics");
    control?.throwIfCancelled();
    if (prepared == null && !allowPreparation) return null;
    if (prepared == null) {
      control?.phase("Preparing geometry and physics");
      prepared = ProjectScenePreparation.prepare(components, scale, control);
    }
    if (control != null) {
      control.phase("Restoring prepared geometry");
    }
    for (index in 0...components.length) {
      control?.throwIfCancelled();
      final component = components[index];
      final part = prepared[index];
      final minimum = part.geometry.minimum;
      final maximum = part.geometry.maximum;
      final geometry = contributors.geometry(component, part.geometry, scale);
      final geometryKey = "materia.artifact-part/1:" + artifactHash + ":" + component.id;
      final printed = texture(component, geometry);
      if (printed != null) patternTexturesBySnapshot.set(geometryKey, printed);
      geometryBySnapshot.set(geometryKey, geometry);
      boundsByDefinition.set(component.id, {minimum: minimum, maximum: maximum});
      final faces = component.faceDescriptors;
      if (faces != null) faceDescriptorsByDefinition.set(component.id, faces);
      geometryKeyByDefinition.set(component.id, geometryKey);
      localCentersByDefinition.set(component.id,
        [(minimum[0] + maximum[0]) * 0.5, (minimum[1] + maximum[1]) * 0.5, (minimum[2] + maximum[2]) * 0.5]);
      physicalParts.push(part.physical);
    }
    if (!cacheHit || persistPrepared) {
      if (control != null) {
        control.throwIfCancelled();
        control.phase("Saving prepared geometry and physics");
      }
      preparedCache.write(prepared);
    }

    if (assemblyDefinition != null) {
      final assembly:materia.assembly.AssemblyDefinition = assemblyDefinition;
      final visualOnly = Map<String, Bool>();
      for (componentDefinition in assembly.definitions) {
        if (componentDefinition.collisionHulls != null
          && componentDefinition.collisionHulls.length == 0) {
          visualOnly.set(componentDefinition.id,
            true);
        }
      }
      final parts = Map<String, SceneArtifactPart>();
      for (part in artifact.parts) parts.set(part.id, part);
      for (occurrence in assembly.occurrences) {
        final component = parts.get(occurrence.definition);
        if (component == null) throw 'Missing geometry definition "${occurrence.definition}"';
        addOccurrenceRecord(records, {
          component: component,
          occurrenceId: occurrence.id,
          definitionId: occurrence.definition,
          pose: poses.get(occurrence.id),
          label: labels.get(occurrence.id),
          boundsByDefinition: boundsByDefinition,
          geometryKeyByDefinition: geometryKeyByDefinition,
          scale: scale
        });
        partNumbers.set("project:" + occurrence.id, component.name);
        if (occurrence.visible == false) records[records.length - 1].visible = false;
        // Empty authored hulls explicitly mark a visual-only assembly component.
        if (visualOnly.exists(occurrence.definition)) records[records.length - 1].collisionEnabled = false;
      }
    } else {
      for (component in artifact.parts) {
        partNumbers.set("project:" + component.id, component.name);
        addOccurrenceRecord(records, {
          component: component,
          occurrenceId: component.id,
          definitionId: component.id,
          pose: null,
          label: labels.get(component.id),
          boundsByDefinition: boundsByDefinition,
          geometryKeyByDefinition: geometryKeyByDefinition,
          scale: scale
        });
      }
    }

    final project = artifact.project;
    var motions:Array<RobotMotionTrack> = [];
    if (project != null) {
      for (record in records) {
        if (project.dynamicParts.contains(record.id.removePrefix("project:")))
          record.dynamicBody = true;
      }
      final definition = assemblyDefinition;
      if (definition != null) {
        motions =
          [for (motion in project.motions) RobotMotionTrack("assembly:" + definition.id,
          0,
          motion.loop,
          motion.keys,
          motion.joint)];
      }
    }

    final generated = GeneratedAssemblyScene<Model> {
      objects = records,
      partNumbers,
      sourceMap = project?.sources,
      navigation = project?.navigation,
      histories = project?.histories,
      presentation = artifact.presentation,
      presentationGeometryFingerprint = materia.project.presentation.PresentationGeometry.fingerprint(artifact),
      projectVariant = project?.variant,
      robotMotions = motions,
      geometryBySnapshot,
      patternTexturesBySnapshot,
      assemblyDefinition,
      assemblyState = runtimeState?.record(),
      assemblyModel = runtimeState?.model,
      localCentersByDefinition,
      faceDescriptorsByDefinition,
      metresPerUnit = scale,
      physical = {metresPerUnit: scale, parts: physicalParts},
      recipeDocument = artifact.recipeDocument,
      recipeDiagnostics = artifact.recipeDiagnostics,
      mobileBase = artifact.mobileBase,
      missions = artifact.missions,
      robotTools = artifact.robotTools,
      robotSensors = artifact.robotSensors,
      machineMotion = artifact.machineMotion,
      controllers = artifact.controllers,
      signals = artifact.signals,
      extensions = artifact.extensions
    };
    for (decoder in contributors.decoders()) decoder.decode(artifact, generated, programReader);
    return generated;
  }

  function addOccurrenceRecord(records:Array<SceneObjectData>, spec:{final component:SceneArtifactPart;
  final occurrenceId:String;
  final definitionId:String;
  final pose:Null<AssemblyFrame>;
  final label:Null<String>;
  final boundsByDefinition:Map<String, {minimum:Array<Float>, maximum:Array<Float>}>;
  final geometryKeyByDefinition:Map<String, String>;
  final scale:Float;
  }):Void {
    final component = spec.component;
    final occurrenceId = spec.occurrenceId;
    final definitionId = spec.definitionId;
    final pose = spec.pose;
    final label = spec.label;
    final boundsByDefinition = spec.boundsByDefinition;
    final geometryKeyByDefinition = spec.geometryKeyByDefinition;
    final scale = spec.scale;
    final bounds = boundsByDefinition.get(definitionId);
    if (bounds == null) throw 'Missing bounds for geometry definition "$definitionId"';
    final minimum = bounds.minimum, maximum = bounds.maximum;
    final centerX = (minimum[0] + maximum[0]) * 0.5;
    final centerY = (minimum[1] + maximum[1]) * 0.5;
    final centerZ = (minimum[2] + maximum[2]) * 0.5;
    final center = pose == null ? {
      x: centerX, y: centerY, z: centerZ
    }
      : AssemblyFrames.transformPoint(pose, centerX, centerY, centerZ);
    if (label == null) throw 'Missing role label for occurrence "$occurrenceId"';
    final volume = component.volume ?? MeshMassProperties.compute(component.vertices,
      component.indices).volume;
    final materialId = component.materialId ?? "neutral";
    final density = component.materialDensity ?? MaterialLibrary.require(materialId).physical.density;
    final mass = component.physicalMassKg ?? volume * scale * scale * scale * density;
    if (!Math.isFinite(mass) || mass < 0) throw 'Invalid mass for generated part "$occurrenceId"';
    records.push(SceneObjectData {
      id = "project:" + occurrenceId,
      label,
      type = contributors.previewKind(),
      x = center.x * scale,
      y = center.y * scale,
      z = center.z * scale,
      width = Math.max(0.000001, (maximum[0] - minimum[0]) * scale),
      height = Math.max(0.000001, (maximum[1] - minimum[1]) * scale),
      depth = Math.max(0.000001, (maximum[2] - minimum[2]) * scale),
      collisionEnabled = true,
      dynamicBody = false,
      mass,
      red = component.red,
      green = component.green,
      blue = component.blue,
      appearance = component.appearance,
      materialId = component.materialId,
      visible = true,
      meshSnapshot = geometryKeyByDefinition.get(definitionId),
      rotation = pose == null ? null : [pose.qx, pose.qy, pose.qz, pose.qw]
    });
  }

}
