package app.headless;

import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.scene.CadPreviewGeometry;
import materia.material.MaterialLibrary;
import materia.process.session.PrintedPatternTextures;
import materia.project.MeshMassProperties;
import materia.project.PatternTexture;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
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
import std.thread.Guarded;

/** Context supplied to registered artifact job decoders after an artifact's scene records are constructed. */
typedef ArtifactJobContext = {
  final artifact:SceneArtifactData;
  final records:Array<SceneObjectData>;
  final scale:Float;
  final programReader:Null<(String) -> Bytes>;
  final assemblyDefinition:Null<materia.assembly.AssemblyDefinition>;
  final generated:GeneratedAssemblyScene;
}

/** Decodes domain-specific process jobs from an artifact without coupling `app-headless` to vertical job packages. */
typedef ArtifactJobDecoder = (context:ArtifactJobContext) -> Void;

/** Materializes immutable artifact bytes without knowing how they were produced or stored. */
class ProjectArtifactLoader {
  @:processWide("domain artifact job decoders registered once before loading artifacts")
  static final jobDecoders:Guarded<Array<{
    id:String,
    decode:ArtifactJobDecoder
  }>> = Guarded([]);

  /** Registers or replaces a domain artifact job decoder keyed by `id`. */
  public static function registerJobDecoder(id:String, escaping decode:ArtifactJobDecoder):Void {
    jobDecoders.withVoid(entries -> {
      for (i in 0...entries.length) {
        if (entries[i].id == id) {
          entries[i] = {id: id, decode: decode};
          return;
        }
      }
      entries.push({id: id, decode: decode});
    });
  }
  final cache:Null<PreparedSceneCaches.PreparedSceneCacheContext>;
  final programReader:Null<(String) -> Bytes>;
  final validation:SceneArtifactValidation;
  /** `validation` says how the extension records of the artifacts loaded are checked. */
  public function new(validation:SceneArtifactValidation, ?cache:PreparedSceneCaches.PreparedSceneCacheContext,
      ?programReader:(String) -> Bytes) {
    this.validation = validation;
    this.cache = cache;
    this.programReader = programReader;
  }

  public function load(snapshot:Bytes,
      ?control:ProjectLoadControl, ?preparedBytes:Bytes, persistPrepared:Bool = false):GeneratedAssemblyScene {
    final loaded = loadInternal(snapshot, control, preparedBytes, persistPrepared, true);
    if (loaded == null) throw "Project preparation produced no scene";
    return loaded;
  }

  /** Fast cache path: never computes missing preparation on the caller's thread. */
  public function tryLoadCached(snapshot:Bytes, ?control:ProjectLoadControl):Null<GeneratedAssemblyScene> {
    return loadInternal(snapshot, control, null, false, false);
  }

  function loadInternal(snapshot:Bytes,
      control:Null<ProjectLoadControl>,
      preparedBytes:Null<Bytes>,
      persistPrepared:Bool,
      allowPreparation:Bool):Null<GeneratedAssemblyScene> {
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
    var runtimeState:Null<AssemblyState> = null;
    var assemblyDefinition = artifact.assemblyDefinition;
    if (assemblyDefinition != null) {
      final initialState = artifact.assemblyState
        == null ? null : materia.assembly.AssemblyDefinitionFlattener.flattenState(assemblyDefinition,
        artifact.assemblyState);
      final model = materia.cad.modeling.CompiledAssembly.takeOwnership(assemblyDefinition);
      assemblyDefinition = model.definition;
      runtimeState = AssemblyState.fromModel(model, initialState);
      for (occurrence in model.definition.occurrences) {
        poses.set(occurrence.id, runtimeState.worldPose(occurrence.id));
      }
      final siblings = Map<String, Array<String>>();
      for (occurrence in model.definition.occurrences) {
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

    final patternsByDefinition = Map<String, Array<materia.project.SceneArtifact.SceneArtifactPrintedPattern>>();
    final printedPatterns = artifact.machineMotion?.printedPatterns;
    if (printedPatterns != null && printedPatterns.length > 0 && assemblyDefinition != null) {
      final definitionOf = Map<String, String>();
      for (occurrence in assemblyDefinition.occurrences) {
        definitionOf.set(occurrence.id,
          occurrence.definition);
      }
      // Occurrences of one definition share its mesh, so the patterns of the first occurrence carrying them print it.
      final printer = Map<String, String>();
      for (pattern in printedPatterns) {
        final definition = definitionOf.get(pattern.occurrence);
        if (definition == null) throw 'Printed pattern on unknown occurrence "${pattern.occurrence}"';
        if (!printer.exists(definition)) printer.set(definition, pattern.occurrence);
        if (printer.get(definition) != pattern.occurrence) continue;
        var list = patternsByDefinition.get(definition);
        if (list == null) patternsByDefinition.set(definition, list = []);
        list.push(pattern);
      }
    }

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
      var component = components[index];
      final part = prepared[index];
      final minimum = part.geometry.minimum;
      final maximum = part.geometry.maximum;
      final geometry = CadPreviewGeometry.fromPrepared(component, part.geometry, scale);
      final geometryKey = "materia.artifact-part/1:" + artifactHash + ":" + component.id;
      final patterns = patternsByDefinition.get(component.id);
      if (patterns != null) {
        #if wasm
        // The browser's host has no VisionKit to draw a marker with (app/web/README.md).
        println('Materia project: "${component.id}" is shown without its printed pattern, which needs the desktop editor');
        #else
        var printed = PrintedPatternTextures.build(component, patterns);
        geometry.addStream(NativeKitScene.NksceneVertexSemantic.Texcoord0,
          NativeKitScene.NksceneVertexFormat.Float32x2,
          printed.texcoords,
          component.vertexCount,
          8);
        patternTexturesBySnapshot.set(geometryKey, printed.texture);
        #end
      }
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
        var component = parts.get(occurrence.definition);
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

    var project = artifact.project;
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

    final generated = GeneratedAssemblyScene {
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
    final decoders = jobDecoders.with(entries -> entries.copy());
    if (decoders.length > 0) {
      final context:ArtifactJobContext = {
        artifact: artifact,
        records: records,
        scale: scale,
        programReader: programReader,
        assemblyDefinition: assemblyDefinition,
        generated: generated
      };
      for (entry in decoders) entry.decode(context);
    }
    return generated;
  }

  static function addOccurrenceRecord(records:Array<SceneObjectData>, spec:{final component:SceneArtifactPart;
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
      type = "cad-preview",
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
