package app.headless;

import materia.cad.modeling.AssemblyState;
import materia.cad.scene.CadPreviewGeometry;
import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.MeshMassProperties;
import materia.project.PatternTexture;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.machining.SceneArtifactProgram;
import materia.toolpath.printing.PrintingArtifact;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.material.MaterialLibrary;
import materia.scene.GeometryData;
import materia.process.foam.StockSource;
import materia.process.foam.WireCutJob;
import materia.process.session.PrintedPatternTextures;
import materia.project.scene.PreparedProjectCache;
import materia.project.scene.PreparedSceneCaches;
import materia.project.scene.PreparedSceneCodec;
import materia.project.scene.ProjectLoadControl;
import materia.project.scene.ProjectScenePreparation;
import materia.project.scene.SceneObjectData;
import std.bytes.Bytes;
import std.crypto.Sha256;
import materia.toolpath.motion.CncJob;
import materia.toolpath.motion.CncJob.CncJobStock;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;

private typedef ArtifactIndexedMesh = {positions:Array<Float>, indices:Array<Int>};

/** Materializes immutable artifact bytes without knowing how they were produced or stored. */
class ProjectArtifactLoader {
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

    return GeneratedAssemblyScene {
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
      cncJob = machiningJob(artifact, records, scale, programReader, assemblyDefinition),
      mobileBase = artifact.mobileBase,
      missions = artifact.missions,
      robotTools = artifact.robotTools,
      robotSensors = artifact.robotSensors,
      machineMotion = artifact.machineMotion,
      controllers = artifact.controllers,
      signals = artifact.signals,
      extensions = artifact.extensions,
      printJob = PrintingArtifact.printing(artifact.extensions),
      wireJob = wireCutJob(artifact, assemblyDefinition, scale)
    };
  }

  /**
   * The machining job the generator made with its machine, ready to run: meshes in metres in the
   * stock part's frame and the tool table as tools. Parts the tool may enter (the stock, and those
   * the job sacrifices) do not collide: the stock simulation cuts and reports what touches them,
   * where physical contact would only stop the tool going in.
   */
  static function machiningJob(artifact:SceneArtifactData,
      records:Array<SceneObjectData>,
      scale:Float,
      programReader:Null<(String) -> Bytes>,
      ?definition:materia.assembly.AssemblyDefinition):Null<CncJob> {
    final machining = MachiningArtifact.machining(artifact.extensions);
    if (machining == null) return null;
    final stockSources:Array<CncJobStock> = [
      for (source in resolveStocks(artifact, definition ?? artifact.assemblyDefinition,
        machining.stocks, scale)) {
          occurrence: source.occurrence,
          minimum: source.minimum,
          maximum: source.maximum,
          center: source.center,
          density: source.density,
          mesh: source.mesh
        }
    ];
    final entered = machining.sacrificial == null ? [] : machining.sacrificial.copy();
    for (stock in machining.stocks) entered.push(stock);
    for (id in entered) {
      for (record in records) {
        if (record.id == "project:" + id) record.collisionEnabled = false;
      }
    }
    final target = machining.target;
    return {setupJoints: machining.setupJoints, kinematicPreview: machining.kinematicPreview,
      mission: machining.mission, source: SceneArtifactProgram.resolve(machining,
      programReader), axes: machining.axes, rotaryAxis: machining.rotaryAxis, spindle: machining.spindle,
      channelScope: machining.channelScope,
      workOffset: machining.workOffset, workOffsets: machining.workOffsets, stockSpacing: machining.stockSpacing,
      targets: machining.targets == null ? null : [for (entry in machining.targets) {
        final mesh = partMesh(artifact, entry.part, scale);
        final c = Math.cos(entry.angle);
        var s = Math.sin(entry.angle);
        final positions:Array<Float> = [];
        for (i in 0...(mesh.positions.length / 3).toInt()) {
          final x = mesh.positions[i * 3];
          final y = mesh.positions[i * 3 + 1];
          positions.push(c * x - s * y + entry.position[0]);
          positions.push(s * x + c * y + entry.position[1]);
          positions.push(mesh.positions[i * 3 + 2] + entry.position[2]);
        }
        {
          id: entry.id, stock: entry.stock, positions: positions, indices: mesh.indices
        };
      }], loop: machining.loop == true, tools: [for (tool in machining.tools) Tool.shaped(tool.number,
        tool.length,
        CutterProfile.decode(tool.profile))], stocks: machining.stocks.copy(),
        stockSources: stockSources, target: target == null ? null : partMesh(artifact, target, scale),
        toolPart: machining.toolPart, loadedTool: machining.loadedTool, controller: machining.controller,
        controllerId: machining.controllerId, powerUpOffsets: machining.powerUpOffsets,
        powerUpSideOffsets: machining.powerUpSideOffsets,
        loadPosition: machining.loadPosition?.copy()};
  }

  static function partMesh(artifact:SceneArtifactData, id:String, scale:Float):ArtifactIndexedMesh {
    final mesh = artifactMesh([for (part in artifact.parts) if (part.id == id) part][0]);
    return {positions: [for (value in mesh.positions) value * scale], indices: mesh.indices};
  }

  static function wireCutJob(artifact:SceneArtifactData,
      definition:Null<materia.assembly.AssemblyDefinition>, scale:Float):Null<WireCutJob> {
    final job = WireCuttingArtifact.wireCutting(artifact.extensions);
    if (job == null) return null;
    final target = job.program.target;
    return {
      specification: job,
      stockSources: resolveStocks(artifact, definition, job.program.stocks, scale),
      target: target == null ? null : partMesh(artifact, target, scale)
    };
  }

  static function resolveStocks(artifact:SceneArtifactData, definition:Null<materia.assembly.AssemblyDefinition>,
      ids:Array<String>, scale:Float):Array<StockSource> {
    final stockSources:Array<StockSource> = [];
    for (stock in ids) {
      final occurrences = definition == null ? [] : [for (item in definition.occurrences) if (item.id == stock) item];
      if (occurrences.length != 1) throw 'Process stock "$stock" must be one assembly occurrence';
      var component = [for (part in artifact.parts) if (part.id == occurrences[0].definition) part];
      if (component.length != 1) throw 'Process stock "$stock" has no unique geometry definition';
      final stockPart = component[0];
      final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
      final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
      for (vertex in 0...stockPart.vertexCount) {
        for (axis in 0...3) {
          final coordinate = stockPart.vertices.getDouble(vertex * 24 + axis * 8);
          low[axis] = Math.min(low[axis], coordinate);
          high[axis] = Math.max(high[axis], coordinate);
        }
      }
      final materialId = stockPart.materialId;
      final density = stockPart.materialDensity;
      final material = materialId ?? "neutral";
      stockSources.push({
        occurrence: stock,
        minimum: [for (value in low) value * scale],
        maximum: [for (value in high) value * scale],
        center: [for (axis in 0...3)(low[axis] + high[axis]) * 0.5 * scale],
        density: density ?? MaterialLibrary.require(material).physical.density,
        mesh: partMesh(artifact, stockPart.id, scale)
      });
    }
    return stockSources;
  }

  /** An artifact part's triangles, with vertices at the same place welded into one. */
  static function artifactMesh(part:SceneArtifactPart):ArtifactIndexedMesh {
    final corners:Array<Float> = [];
    for (index in 0...part.indexCount) {
      final vertex = part.indices.getInt32(index * 4);
      for (axis in 0...3) corners.push(part.vertices.getDouble(vertex * 24 + axis * 8));
    }
    return welded(corners, part.id);
  }

  /** Triangle corners (xyz each) as an indexed mesh: corners at the same place become one vertex. */
  static function welded(corners:Array<Float>, source:String):ArtifactIndexedMesh {
    final positions:Array<Float> = [];
    final indices:Array<Int> = [];
    final byCorner = Map<String, Int>();
    for (corner in 0...(corners.length / 3).toInt()) {
      final x = corners[corner * 3];
      final y = corners[corner * 3 + 1];
      final z = corners[corner * 3 + 2];
      if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) throw 'Mesh $source has a non-finite vertex';
      final key = '$x,$y,$z';
      var index = byCorner.get(key);
      if (index == null) {
        index = (positions.length / 3).toInt();
        byCorner.set(key, index);
        positions.push(x);
        positions.push(y);
        positions.push(z);
      }
      indices.push(index);
    }
    return {positions: positions, indices: indices};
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
