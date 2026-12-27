package app.project;

import app.project.ProjectSceneRecord.ProjectFieldOverride;
import app.recipe.GeneratedAssemblyScene;
import app.ui.EditorScene;
import cadkit.modeling.AssemblyState;
import machinekit.document.MachineKitRecipes;
import machinekit.ui.ProcessJobCapabilities.CncJobCapability;
import machinekit.ui.ProcessJobCapabilities.PrintJobCapability;
import machinekit.ui.ProcessJobCapabilities.WireCutJobCapability;
import machinekit.ui.SensorConfiguration;
import materia.assembly.AssemblyDefinitionCodec;
import materia.project.Appearance.Appearances;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.JsonText;
import materialkit.MaterialDef;
import materialkit.MaterialLibrary;
import processkit.foam.WireCutJob;
import projectkit.presentation.PresentationEdits;
import projectkit.scene.SceneObjectData;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonObject;
import std.wire.JsonWire;
import toolpathkit.motion.CncJob;

/**
 * Generated project loading, recipe refresh materialization, override validation, and delta application
 * for `ProjectDocumentSession`.
 */
class ProjectMaterializer {
  internal static final EDITABLE_FIELDS:ReadonlyArray<String> = [
    "label",
    "x",
    "y",
    "z",
    "rotation",
    "collisionEnabled",
    "dynamicBody",
    "mass",
    "materialId",
    "visible",
    "hiddenBy"
  ];
  static final VISUAL_FIELDS:ReadonlyArray<String> = [
    "visual.baseColor",
    "visual.finish",
    "visual.metallic",
    "visual.roughness"
  ];

  /** Open everything a project's generator made, retaining its source manifest. */
  public static function openGeneratedProject(session:ProjectDocumentSession,
      generated:GeneratedAssemblyScene, manifestPath:Null<String>):Void {
    openGeneratedScene(session, generated.objects, {
      manifestPath: manifestPath,
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions,
      faceDescriptors: generated.faceDescriptorsByDefinition,
      mobile: generated.mobileBase,
      work: generated.missions,
      tools: generated.robotTools,
      sensors: generated.robotSensors,
      machine: generated.machineMotion,
      model: generated.assemblyModel,
      cellControllers: generated.controllers,
      cellSignals: generated.signals,
      sheetStocks: generated.sheets,
      patternTexturesBySnapshot: generated.patternTexturesBySnapshot
    });
    attachProcessCapabilities(session, generated.cncJob, generated.printJob, generated.wireJob);
    session.setProjectVariant(generated.projectVariant);
    session.setPresentationGeometryFingerprint(generated.presentationGeometryFingerprint ?? "");
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.setNavigation(generated.navigation);
    session.generatedPresentation = generated.presentation;
    final presentationDefinition = generated.assemblyDefinition;
    session.setPresentation(presentationDefinition == null ? null : PresentationEdits.merge(presentationDefinition,
      session.generatedPresentation,
      session.authoredPresentation));
  }

  /** Remember each part's recorded steps with the frame of its static geometry, so it can be rolled back later. */
  static function registerGeneratedMetadata(session:ProjectDocumentSession,
      generated:GeneratedAssemblyScene):Void {
    session.scene.partNumbers = generated.partNumbers ?? Map();
    session.scene.histories.clear();
    final histories = generated.histories;
    final definition = generated.assemblyDefinition;
    if (histories == null || definition == null) return;
    final flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    // A history is recorded once per part definition (on its first occurrence); every occurrence of that definition shows it.
    final byDefinition = Map<String, String>();
    for (history in histories) {
      for (occurrence in flat.occurrences) {
        if (occurrence.id == history.occurrence)
          byDefinition.set(occurrence.definition, history.document);
      }
    }
    for (occurrence in flat.occurrences) {
      final document = byDefinition.get(occurrence.definition);
      if (document == null) continue;
      final centre = generated.localCentersByDefinition.get(occurrence.definition);
      if (centre != null) {
        session.scene.histories.register("project:" + occurrence.id, document, centre,
          generated.metresPerUnit);
      }
    }
  }

  static function attachProcessCapabilities(session:ProjectDocumentSession,
      cnc:Null<CncJob>,
      print:Null<materia.project.SceneArtifact.SceneArtifactPrinting>,
      wire:Null<WireCutJob>):Void {
    if (cnc != null) _ = session.attachCapability(CncJobCapability.KIND, CncJobCapability(cnc));
    if (print != null) _ = session.attachCapability(PrintJobCapability.KIND, PrintJobCapability(print));
    if (wire != null) _ = session.attachCapability(WireCutJobCapability.KIND, WireCutJobCapability(wire));
  }

  /** Open generated geometry while retaining its source manifest. */
  public static function openGeneratedScene(session:ProjectDocumentSession,
      data:Array<SceneObjectData>,
      ?options:ProjectPersistence.GeneratedSceneOptions):Void {
    final manifestPath = options?.manifestPath;
    final geometryBySnapshot = options?.geometryBySnapshot;
    final assemblyDefinition = options?.assemblyDefinition;
    final assemblyState = options?.assemblyState;
    final localCentersByDefinition = options?.localCentersByDefinition;
    final metresPerUnit = options?.metresPerUnit ?? 1.0;
    final recipeText = options?.recipeText;
    final model = options?.model;
    final patternTexturesBySnapshot = options?.patternTexturesBySnapshot;
    if (data == null || data.length == 0) throw "Generated project preview contains no scene objects";
    // A generated project with no manifest on disk (a preview, a test's artifact) has no reference to save or reload.
    final reference = (manifestPath == null
      || !std.fs.Files.metadata(manifestPath).isOk()) ? null : FileAccess.canonical(manifestPath).toString();
    final nextDocument = ProjectDocumentSession.createDocument();
    final next = EditorScene(data, nextDocument, null, geometryBySnapshot, patternTexturesBySnapshot);
    if (reference != null) next.configureComponentFinishes(data);
    var nextSensors:SensorConfiguration;
    var createdSensors:Null<SensorConfiguration> = null;
    try {
      nextSensors = SensorConfiguration(null, nextDocument, assemblyDefinition != null);
      createdSensors = nextSensors;
    } catch (error:Exception) {
      next.dispose();
      createdSensors?.dispose();
      throw error;
    }
    var runtime:Null<AssemblyState> = null;
    try {
      runtime = if (assemblyDefinition == null) null else if (model != null
        && model.definition == assemblyDefinition) AssemblyState.fromModel(model,
        assemblyState) else AssemblyState(assemblyDefinition,
        assemblyState);
      ProjectAssemblyController.configureAssembly(session, next, assemblyDefinition);
    } catch (error:Exception) {
      next.dispose();
      nextSensors?.dispose();
      throw error;
    }
    final nextRecipe = ProjectDocumentSession.decodeRecipe(recipeText);
    session.replace(next, nextSensors, null, null, nextDocument);
    session.setRecipeDocument(nextRecipe);
    ProjectAssemblyController.installAssemblyRuntime(session,
      assemblyDefinition,
      runtime,
      localCentersByDefinition,
      metresPerUnit,
      {faceDescriptors: options?.faceDescriptors});
    session.setGeneratedSimulationData({
      physical: options?.physical,
      motions: options?.motions,
      mobile: options?.mobile,
      work: options?.work,
      tools: options?.tools,
      sensors: options?.sensors,
      machine: options?.machine,
      cellControllers: options?.cellControllers,
      cellSignals: options?.cellSignals,
      sheetStocks: options?.sheetStocks
    });
    if (reference != null) {
      session.setProjectReference(reference);
      session.projectBaseline = data;
    }
  }

  public static function openProjectDocument(session:ProjectDocumentSession,
      absolute:String,
      root:JsonObject, project:ProjectSceneRecord, materials:Array<MaterialDef>,
      ?snapshot:ProjectManifestSnapshot):Void {
    final reference = FileAccess.canonical(ProjectDocumentSession.projectFile(absolute, project.reference)).toString();
    if (ProjectSourceLoader.isPrebuilt(project.reference) != ProjectSourceLoader.isPrebuilt(reference))
      throw Exception("Resolved project type differs from the scene reference");
    snapshot?.verify(reference);
    final savedRecipe = root.string("recipeDocument");
    final diagnostics:Array<String> = [];
    final projectRequirement = ProjectSourceLoader.executionRequirement(reference, project.variantId, snapshot);
    var generated = ProjectSourceLoader.load(reference,
      projectRequirement.reconcilesSavedRecipe ? savedRecipe : null,
      null,
      project.variantId, snapshot);
    if (savedRecipe != null && generated.assemblyDefinition != null
      && generated.assemblyDefinition.id == "rectangular-extrusion-frame") {
      final frameRecipe = ProjectDocumentSession.decodeRecipe(savedRecipe);
      if (frameRecipe != null) {
        try {
          final settings = machinekit.extrusion.ExtrusionFrameSettings.read(frameRecipe);
          if (settings != null)
            generated = ProjectArtifactLoader().load(materia.project.SceneArtifact.encode(settings.artifact()));
          MachineKitRecipes.forget(frameRecipe);
          frameRecipe.close();
        } catch (failure:Exception) {
          MachineKitRecipes.forget(frameRecipe);
          frameRecipe.close();
          throw failure;
        }
      }
    }
    if (projectRequirement.reconcilesSavedRecipe) {
      if (generated.recipeDiagnostics
        != null) {
        for (diagnostic in generated.recipeDiagnostics) diagnostics.push(diagnostic);
      }
    } else if (!ProjectSourceLoader.isPrebuilt(reference) && savedRecipe != null && generated.recipeDocument != null) {
      final reconciled = ProjectDocumentSession.reconcileRecipe(generated.recipeDocument, savedRecipe, diagnostics);
      if (reconciled.changed) {
        generated = ProjectSourceLoader.load(reference,
          reconciled.text,
          null,
          project.variantId, snapshot);
      } else {
        generated.recipeDocument = reconciled.text;
      }
    }
    // The saved state belongs to the definition with the mates overlay laid over it (a mate may have become a joint).
    final generatedDefinition = generated.assemblyDefinition;
    final original = ProjectAssemblyMates.decode(project.assemblyMates);
    final overlaid = ProjectAssemblyController.overlayDefinition(generatedDefinition,
      original,
      generated.faceDescriptorsByDefinition);
    // A converted joint removes the child's root pose and adds a coordinate. Neither can be
    // interpreted against the bare generator. Keep the saved configuration intact until repair.
    final suspended = overlaid.problem != null && original.joints.length > 0 && generatedDefinition != null;
    if (suspended && generatedDefinition != null)
      ProjectAssemblyController.validateSuspended(generatedDefinition, original, project);
    generated.assemblyDefinition = suspended ? generatedDefinition : overlaid.definition;
    // Null means no saved choice (derive from the definition); an empty list is an explicit choice of none.
    final dependentJoints = (suspended
      || project.assemblyDependentJoints == null) ? null : project.assemblyDependentJoints.copy();
    if (dependentJoints != null)
      ProjectAssemblyController.validateAssemblyDependentJoints(generated.assemblyDefinition, dependentJoints);
    final savedPresentation = project.presentation == null ? null : PresentationEdits.decode(project.presentation);
    if (savedPresentation != null
      && generated.assemblyDefinition == null) {
      throw "Authored presentation has no assembly";
    }
    if (generated.assemblyDefinition != null) {
      PresentationEdits.merge(generated.assemblyDefinition,
        generated.presentation,
        savedPresentation);
    }
    var stateRecord = generated.assemblyState;
    if (!suspended && project.assemblyState != null) {
      if (generated.assemblyDefinition == null) throw "Generated project state has no kinematic assembly definition";
      stateRecord = AssemblyDefinitionCodec.decodeState(generated.assemblyDefinition, project.assemblyState);
    }
    if (stateRecord != null
      && generated.assemblyDefinition != null) {
      generated = MateriaProjectRunner.evaluateAssemblyState(generated,
        stateRecord);
    }
    final baseline = generated.objects;
    final data = materializeProject(baseline, project, SceneCodec.decodeRoot(root), diagnostics, materials);
    final nextDocument = ProjectDocumentSession.createDocument();
    var next:EditorScene;
    var nextSensors:SensorConfiguration;
    var createdScene:Null<EditorScene> = null;
    var createdSensors:Null<SensorConfiguration> = null;
    try {
      next = EditorScene(data, nextDocument, null, generated.geometryBySnapshot,
        generated.patternTexturesBySnapshot);
      createdScene = next;
      next.configureComponentFinishes(baseline);
      nextSensors = SensorConfiguration(SceneCodec.decodeSensorsRoot(root),
        nextDocument,
        generated.assemblyDefinition != null);
      createdSensors = nextSensors;
    } catch (error:Exception) {
      createdScene?.dispose();
      createdSensors?.dispose();
      throw error;
    }
    var runtime:Null<AssemblyState> = null;
    try {
      runtime = generated.assemblyDefinition == null ? null : AssemblyState(generated.assemblyDefinition,
        stateRecord);
      ProjectAssemblyController.configureAssembly(session, next, generated.assemblyDefinition);
    } catch (error:Exception) {
      next?.dispose();
      nextSensors?.dispose();
      throw error;
    }
    final nextRecipe = ProjectDocumentSession.decodeRecipe(generated.recipeDocument);
    session.replace(next, nextSensors, absolute, null, nextDocument);
    session.setRecipeDocument(nextRecipe);
    session.setProjectReference(reference);
    session.projectBaseline = baseline;
    session.setProjectVariant(generated.projectVariant);
    session.authoredPresentation = savedPresentation;
    session.setPresentationGeometryFingerprint(generated.presentationGeometryFingerprint ?? "");
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.setNavigation(generated.navigation);
    session.generatedPresentation = generated.presentation;
    final presentationDefinition = generated.assemblyDefinition;
    session.setPresentation(presentationDefinition == null ? null : PresentationEdits.merge(presentationDefinition,
      session.generatedPresentation,
      session.authoredPresentation));
    session.suspendedAssembly = suspended ? project : null;
    session.staleProjectEdits = diagnostics;
    session.staleProjectRecord = diagnostics.length == 0 ? null : project;
    ProjectAssemblyController.installAssemblyRuntime(session,
      generated.assemblyDefinition,
      runtime,
      generated.localCentersByDefinition,
      generated.metresPerUnit, {
        dependentJointIds: dependentJoints,
        faceDescriptors: generated.faceDescriptorsByDefinition,
        mates: suspended ? original : overlaid.overlay,
        generated: generatedDefinition,
        mateProblem: suspended
          ? "Joint editing paused until the generator is repaired. " + overlaid.problem : overlaid.problem
      });
    session.setGeneratedSimulationData({
      physical: generated.physical,
      motions: generated.robotMotions,
      mobile: generated.mobileBase,
      work: generated.missions,
      tools: generated.robotTools,
      sensors: generated.robotSensors,
      machine: generated.machineMotion,
      cellControllers: generated.controllers,
      cellSignals: generated.signals,
      sheetStocks: generated.sheets
    });
    attachProcessCapabilities(session, generated.cncJob, generated.printJob, generated.wireJob);
  }

  public static function refreshRecipeScene(session:ProjectDocumentSession,
      reference:String,
      encodedRecipe:Null<String>,
      saved:{record:ProjectSceneRecord, authored:Array<SceneObjectData>}):Void {
    var generated = MateriaProjectRunner.loadProject(reference, encodedRecipe);
    final generatedDefinition = generated.assemblyDefinition;
    final overlaid = ProjectAssemblyController.overlayDefinition(generatedDefinition,
      session.assemblyMates,
      generated.faceDescriptorsByDefinition);
    if (session.assemblyMates.joints.length > 0 && (generatedDefinition == null || overlaid.problem != null))
      throw Exception("Cannot refresh saved joints. " + (overlaid.problem ?? "Missing assembly definition"));
    generated.assemblyDefinition = overlaid.definition;
    var stateRecord = generated.assemblyState;
    if (saved.record.assemblyState != null
      && generated.assemblyDefinition != null) {
      stateRecord =
        AssemblyDefinitionCodec.decodeState(generated.assemblyDefinition,
        saved.record.assemblyState);
    }
    if (stateRecord != null
      && generated.assemblyDefinition != null) {
      generated = MateriaProjectRunner.evaluateAssemblyState(generated,
        stateRecord);
    }
    final nextPresentation = generated.assemblyDefinition == null
      ? null : PresentationEdits.merge(generated.assemblyDefinition,
      generated.presentation,
      session.authoredPresentation);
    final diagnostics:Array<String> = [];
    final data = materializeProject(generated.objects,
      saved.record,
      saved.authored,
      diagnostics,
      session.customMaterials);
    // Refuse a rebuild that does not fit before the scene changes.
    final nextState = generated.assemblyDefinition == null
      ? null : AssemblyState(generated.assemblyDefinition, stateRecord);
    final dependentJoints = saved.record.assemblyDependentJoints;
    if (nextState != null && dependentJoints != null)
      ProjectAssemblyController.validateAssemblyDependentJoints(generated.assemblyDefinition, dependentJoints);
    session.scene.refreshGenerated(data, generated.geometryBySnapshot, generated.patternTexturesBySnapshot);
    // The next refresh compares the scene with this baseline, so the two change together.
    session.projectBaseline = generated.objects;
    session.setPresentationGeometryFingerprint(generated.presentationGeometryFingerprint ?? "");
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.setNavigation(generated.navigation);
    session.generatedPresentation = generated.presentation;
    session.setPresentation(nextPresentation);
    session.suspendedAssembly = null;
    ProjectAssemblyController.installAssemblyRuntime(session,
      generated.assemblyDefinition,
      nextState,
      generated.localCentersByDefinition,
      generated.metresPerUnit, {
        dependentJointIds: dependentJoints,
        faceDescriptors: generated.faceDescriptorsByDefinition,
        mates: overlaid.overlay,
        generated: generatedDefinition,
        mateProblem: overlaid.problem
      });
  }

  public static function materializeProject(baseline:Array<SceneObjectData>,
      project:ProjectSceneRecord,
      authored:Array<SceneObjectData>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>):Array<SceneObjectData> {
    final sources = Map<String, SceneObjectData>();
    for (item in baseline) sources.set(item.id, item);
    final removed = Map<String, Bool>();
    for (id in project.removed) {
      if (!sources.exists(id)) diagnostics.push("removed:" + id);
      else removed.set(id, true);
    }
    final overrides = Map<String, Array<ProjectFieldOverride>>();
    for (edit in project.overrides) {
      final id = edit.targetId;
      if (!sources.exists(id)) {
        diagnostics.push("override:" + id);
        continue;
      }
      var list = overrides.get(id);
      if (list == null) {
        list = [];
        overrides.set(id, list);
      }
      list.push(edit);
    }
    final data:Array<SceneObjectData> = [];
    final ids = Map<String, Bool>();
    for (item in baseline) {
      if (!removed.exists(item.id)) {
        if (ids.exists(item.id)) throw 'Duplicate project part ID: ${item.id}';
        ids.set(item.id, true);
        data.push(applyDeltas(item, item.id, overrides.get(item.id), diagnostics, materials));
      }
    }
    for (instance in project.instances) {
      final source = sources.get(instance.sourceId);
      if (source == null) {
        diagnostics.push("instance:" + instance.id);
        continue;
      }
      if (ids.exists(instance.id)) throw 'Duplicate project object ID: ${instance.id}';
      ids.set(instance.id, true);
      data.push(applyDeltas(source, instance.id, instance.overrides, diagnostics, materials));
    }
    for (item in authored) {
      if (item.type == "cad-preview") throw "Project-owned previews must reference a generated part";
      if (ids.exists(item.id)) throw 'Duplicate project object ID: ${item.id}';
      ids.set(item.id, true);
      data.push(item);
    }
    if (data.length > 10000) throw "Scene documents support at most 10000 objects";
    return data;
  }

  static function expectFloat(value:Null<Any>):Float {
    if (value == null || !(value is Float) || !Math.isFinite(value)) throw "Expected finite number";
    return value;
  }

  static function expectBool(value:Null<Any>):Bool {
    if (!(value is Bool)) throw "Expected boolean";
    return value;
  }

  static function expectString(value:Null<Any>):String {
    if (!(value is String)) throw "Expected text";
    return value;
  }

  static function applyEditableOverride(candidate:SceneObjectData, property:String, raw:Null<Any>):Void {
    final appearance = candidate.appearance ?? Appearances.neutral();
    candidate.appearance = appearance;
    switch (property) {
      case "visual.baseColor":
        final color = raw as? Array;
        if (color == null || color.length != 3) throw "Expected RGB array";
        candidate.red = expectFloat(color[0]);
        candidate.green = expectFloat(color[1]);
        candidate.blue = expectFloat(color[2]);
      case "visual.finish":
        candidate.appearance = {
          finish: expectString(raw),
          metallic: appearance.metallic,
          roughness: appearance.roughness
        };
      case "visual.metallic":
        candidate.appearance = {
          finish: appearance.finish,
          metallic: expectFloat(raw),
          roughness: appearance.roughness
        };
      case "visual.roughness":
        candidate.appearance = {
          finish: appearance.finish,
          metallic: appearance.metallic,
          roughness: expectFloat(raw)
        };
      case "label":
        candidate.label = expectString(raw);
      case "x":
        candidate.x = expectFloat(raw);
      case "y":
        candidate.y = expectFloat(raw);
      case "z":
        candidate.z = expectFloat(raw);
      case "mass":
        candidate.mass = expectFloat(raw);
      case "collisionEnabled":
        candidate.collisionEnabled = expectBool(raw);
      case "dynamicBody":
        candidate.dynamicBody = expectBool(raw);
      case "visible":
        candidate.visible = expectBool(raw);
      case "materialId":
        candidate.materialId = raw == null ? null : expectString(raw);
      case "rotation":
        if (raw == null) {
          candidate.rotation = null;
        } else {
          final components = raw as? Array;
          if (components == null) throw "Expected quaternion array";
          candidate.rotation = [for (component in components) expectFloat(component)];
        }
      case "hiddenBy":
        if (raw == null) {
          candidate.hiddenBy = null;
        } else {
          final masks = raw as? Array;
          if (masks == null) throw "Expected string array";
          candidate.hiddenBy = [for (mask in masks) expectString(mask)];
        }
      default:
        throw 'Unsupported override property: $property';
    }
  }

  public static function applyDeltas(source:SceneObjectData,
      id:String,
      edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>):SceneObjectData {
    var value = withoutMesh(source);
    value.id = id;
    if (edits != null) {
      for (edit in edits) {
        if ((!EDITABLE_FIELDS.contains(edit.property)
          && !VISUAL_FIELDS.contains(edit.property)) || edit.targetId != id) {
          diagnostics.push("override:" + id + ":" + edit.property);
          continue;
        }
        final previous = withoutMesh(value);
        try {
          applyEditableOverride(value, edit.property, edit.value);
          decodeProjectObject(value, materials);
        } catch (_:Exception) {
          value = previous;
          diagnostics.push("override:" + id + ":" + edit.property);
        }
      }
    }
    return decodeProjectObject(value, materials, source.meshSnapshot);
  }

  static function decodeProjectObject(value:SceneObjectData, materials:Array<MaterialDef>,
      ?snapshot:String):SceneObjectData {
    final candidate = withoutMesh(value);
    candidate.meshSnapshot = "_";
    final result = SceneCodec.decode(Json.print(CanonicalJson.toJsonValue({
      format: SceneCodec.FORMAT,
      version: SceneCodec.VERSION,
      materials: JsonText.parse(JsonWire.encode(MaterialLibrary.all().concat(materials)), "the material library"),
      objects: [SceneCodec.encodeObject(candidate, materials)]
    })))[0];
    result.meshSnapshot = snapshot;
    return result;
  }

  static function withoutMesh(item:SceneObjectData):SceneObjectData return SceneObjectData {
    id = item.id,
    type = item.type,
    label = item.label,
    x = item.x,
    y = item.y,
    z = item.z,
    width = item.width,
    height = item.height,
    depth = item.depth,
    collisionEnabled = item.collisionEnabled,
    dynamicBody = item.dynamicBody,
    mass = item.mass,
    red = item.red,
    green = item.green,
    blue = item.blue,
    appearance = item.appearance == null ? Appearances.neutral() : {
      finish: item.appearance.finish,
      metallic: item.appearance.metallic,
      roughness: item.appearance.roughness
    },
    materialId = item.materialId,
    visible = item.visible,
    hiddenBy = app.editor.viewport.SceneVisibility.masks(item.hiddenBy),
    rotation = item.rotation?.copy(),
    cadGraph = null,
    meshSnapshot = null,
    sketchDraft = null
  };
}
