package app.project;

import app.core.ui.SceneSurface;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectMaterializer;
import app.persistence.ProjectDeltas.ProjectSaveData;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.ProjectSceneRecord;
import app.persistence.SceneCodec;
import app.scene.EditorScene;
import app.scene.GeneratedMeshes;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.cad.modeling.AssemblyState;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameResizeContext;
import materia.machine.ui.ExtrusionFrameEditing.ResizedFramePayload;
import materia.machine.ui.ProcessJobCapabilities;
import materia.machine.ui.RecipeDocuments;
import materia.machine.ui.SceneArtifactValidators;
import materia.material.MaterialDef;
import materia.project.FileAccess;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintSceneInstall;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintSceneTarget;
import materia.sim.ui.SensorConfiguration;
import std.json.JsonObject;

/** Installs generated and materialized projects as the live scene, sensors and assembly of a `ProjectDocumentSession`. */
class ProjectSceneInstaller {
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
      artifactExtensions: generated.extensions,
      patternTexturesBySnapshot: generated.patternTexturesBySnapshot
    });
    ProcessJobCapabilities.attachGenerated((kind,
      capability) -> _ = session.surfaces.contributors.attachCapability(kind, capability),
      generated);
    session.setProjectVariant(generated.projectVariant);
    session.setPresentationGeometryFingerprint(generated.presentationGeometryFingerprint ?? "");
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.setNavigation(generated.navigation);
    session.generatedPresentation = generated.presentation;
    session.setPresentation(ProjectMaterializer.mergedPresentation(generated, session.authoredPresentation));
  }

  /** Remember each part's recorded steps with the frame of its static geometry, so it can be rolled back later. */
  static function registerGeneratedMetadata(session:ProjectDocumentSession,
      generated:GeneratedAssemblyScene):Void {
    session.scene.partNumbers = generated.partNumbers ?? Map();
    session.scene.cad.histories.clear();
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
        session.scene.cad.histories.register("project:" + occurrence.id, document, centre,
          generated.metresPerUnit);
      }
    }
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
    final next = EditorScene(data, nextDocument, null, GeneratedMeshes(geometryBySnapshot, patternTexturesBySnapshot),
      plugins: session.plugins, objectKinds: session.objectKinds);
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
    final nextRecipe = RecipeDocuments.decode(recipeText);
    ProjectSessionLifecycle.replace(session, {
      scene: next,
      sensors: nextSensors,
      file: null,
      ownership: null,
      document: nextDocument,
      preserveRuntime: false
    });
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
      artifactExtensions: options?.artifactExtensions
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
    final opened = ProjectMaterializer.open(absolute, root, project, materials, {
      snapshot: snapshot,
      recipes: RecipeDocuments.materializerReconciler(),
      validation: ValidateExtensions(SceneArtifactValidators.all())
    });
    final generated = opened.content.generated;
    final stateRecord = opened.content.assemblyState;
    final diagnostics = opened.content.diagnostics;
    final baseline = generated.objects;
    final nextDocument = ProjectDocumentSession.createDocument();
    var next:EditorScene;
    var nextSensors:SensorConfiguration;
    var createdScene:Null<EditorScene> = null;
    var createdSensors:Null<SensorConfiguration> = null;
    try {
      next = EditorScene(opened.content.objects, nextDocument, null,
        GeneratedMeshes(generated.geometryBySnapshot, generated.patternTexturesBySnapshot), plugins: session.plugins,
        objectKinds: session.objectKinds);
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
    final nextRecipe = RecipeDocuments.decode(generated.recipeDocument);
    ProjectSessionLifecycle.replace(session, {
      scene: next,
      sensors: nextSensors,
      file: absolute,
      ownership: null,
      document: nextDocument,
      preserveRuntime: false
    });
    session.setRecipeDocument(nextRecipe);
    session.setProjectReference(opened.reference);
    session.projectBaseline = baseline;
    session.setProjectVariant(generated.projectVariant);
    session.authoredPresentation = opened.authoredPresentation;
    session.setPresentationGeometryFingerprint(generated.presentationGeometryFingerprint ?? "");
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.setNavigation(generated.navigation);
    session.generatedPresentation = generated.presentation;
    session.setPresentation(opened.content.presentation);
    session.staleProjectEdits = diagnostics;
    session.staleProjectRecord = diagnostics.length == 0 ? null : project;
    ProjectAssemblyController.installAssemblyRuntime(session,
      generated.assemblyDefinition,
      runtime,
      generated.localCentersByDefinition,
      generated.metresPerUnit, {
        dependentJointIds: opened.dependentJoints,
        faceDescriptors: generated.faceDescriptorsByDefinition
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
      artifactExtensions: generated.extensions
    });
    ProcessJobCapabilities.attachGenerated((kind,
      capability) -> _ = session.surfaces.contributors.attachCapability(kind, capability),
      generated);
  }

  public static function refreshRecipeScene(session:ProjectDocumentSession,
      reference:String,
      encodedRecipe:Null<String>,
      saved:ProjectSaveData):Void {
    final next = ProjectMaterializer.regenerate(reference, encodedRecipe, saved, session.authoredPresentation,
      session.customMaterials, ValidateExtensions(SceneArtifactValidators.all()));
    final generated = next.generated;
    // Refuse a rebuild that does not fit before the scene changes.
    final nextState = generated.assemblyDefinition == null
      ? null : AssemblyState(generated.assemblyDefinition, next.assemblyState);
    session.scene.refreshGenerated(next.objects, generated.geometryBySnapshot, generated.patternTexturesBySnapshot);
    // The next refresh compares the scene with this baseline, so the two change together.
    session.projectBaseline = generated.objects;
    session.setPresentationGeometryFingerprint(generated.presentationGeometryFingerprint ?? "");
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.setNavigation(generated.navigation);
    session.generatedPresentation = generated.presentation;
    session.setPresentation(next.presentation);
    ProjectAssemblyController.installAssemblyRuntime(session,
      generated.assemblyDefinition,
      nextState,
      generated.localCentersByDefinition,
      generated.metresPerUnit, {
        dependentJointIds: saved.record.assemblyDependentJoints,
        faceDescriptors: generated.faceDescriptorsByDefinition
      });
  }

  public static function installSceneRecords(session:ProjectDocumentSession, records:Array<SceneObjectData>,
      meshes:Map<String, GeometryData>, absolute:Null<String>, viewOnly:Bool = false):Void {
    final owner = ProjectDocumentSession.createDocument();
    var next:Null<EditorScene> = null;
    var nextSensors:Null<SensorConfiguration> = null;
    var handedOff = false;
    try {
      next = EditorScene(records, owner, null, GeneratedMeshes(meshes), viewOnly:, plugins: session.plugins,
        objectKinds: session.objectKinds);
      nextSensors = SensorConfiguration(null, owner);
      handedOff = true;
      ProjectSessionLifecycle.replace(session, {
        scene: next,
        sensors: nextSensors,
        file: absolute,
        ownership: null,
        document: owner,
        preserveRuntime: false
      });
    } catch (error:Exception) {
      if (!handedOff) {
        next?.dispose();
        nextSensors?.dispose();
      }
      throw error;
    }
  }

  public static function installEmptyOverlay(session:ProjectDocumentSession, absolute:Null<String>):Void {
    final doc = ProjectDocumentSession.createDocument();
    ProjectSessionLifecycle.replace(session, {
      scene: EditorScene([], doc, plugins: session.plugins, objectKinds: session.objectKinds),
      sensors: SensorConfiguration(null, doc),
      file: absolute,
      ownership: null,
      document: doc,
      preserveRuntime: false
    });
  }

  public static function installBlueprintScene(session:ProjectDocumentSession,
      install:BlueprintSceneInstall):BlueprintSceneTarget {
    final ownerDoc = install.document;
    var next:Null<EditorScene> = null;
    var nextSensors:Null<SensorConfiguration> = null;
    var handedOff = false;
    try {
      next = EditorScene(install.records, ownerDoc, null, GeneratedMeshes(install.meshes), viewOnly: true,
        plugins: session.plugins,
        objectKinds: session.objectKinds);
      next.prepareCadDetails();
      nextSensors = SensorConfiguration(null, ownerDoc);
      handedOff = true;
      ProjectSessionLifecycle.replace(session, {
        scene: next,
        sensors: nextSensors,
        file: install.absolute,
        ownership: null,
        document: ownerDoc,
        preserveRuntime: false
      });
    } catch (error:Exception) {
      if (!handedOff) {
        next?.dispose();
        nextSensors?.dispose();
      }
      throw error;
    }
    return EditorBlueprintSceneTarget(next);
  }

  public static function applyBlueprintAssembly(session:ProjectDocumentSession,
      definition:Null<AssemblyDefinition>, state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>, metresPerUnit:Float,
      physical:Null<AssemblyPhysicalData>):Void {
    session.setProjectPhysical(physical);
    session.configureAssembly(session.scene, definition);
    session.installAssemblyRuntime(definition, state, centers, metresPerUnit);
  }

  public static function extrusionFrameResizeContext(session:ProjectDocumentSession):ExtrusionFrameResizeContext {
    final reference = session.projectReference;
    if (reference == null) throw "Frame project has no source reference";
    final saved = session.projectSaveData(session.path ?? reference + ".materia");
    final baseline = session.projectBaseline;
    final definitionBefore = session.projectAssemblyDefinition;
    final centers = session.assemblyLocalCentersByDefinition;
    final recipeBefore = session.recipeDocument;
    final runtime = session.assemblyRuntime;
    final physical = session.projectPhysical;
    if (baseline == null || definitionBefore == null || centers == null || recipeBefore == null
      || runtime == null || physical == null) {
      throw "Frame project snapshot is incomplete";
    }
    final before = GeneratedAssemblyScene {
      objects = baseline,
      geometryBySnapshot = session.scene.generatedGeometry.copy(),
      assemblyDefinition = definitionBefore,
      assemblyState = runtime.record(),
      localCentersByDefinition = centers,
      metresPerUnit = session.assemblyMetresPerUnit,
      physical,
      recipeDocument = RecipeDocuments.encode(recipeBefore),
      faceDescriptorsByDefinition = session.assemblyFaceDescriptors
    };
    return {
      saved: saved,
      before: before,
      recipeBefore: recipeBefore,
      runtime: runtime,
      materials: session.customMaterials
    };
  }

  public static function applyResizedFrame(session:ProjectDocumentSession, payload:ResizedFramePayload):Void {
    final oldRecipe = session.recipeDocument;
    try {
      session.scene.refreshGenerated(payload.data, payload.evaluated.geometryBySnapshot);
      session.setRecipeDocument(payload.recipe);
      session.projectBaseline = payload.evaluated.objects;
      session.configureAssembly(session.scene, payload.definition);
      session.installAssemblyRuntime(payload.definition, payload.state, payload.evaluated.localCentersByDefinition,
        payload.evaluated.metresPerUnit, {
          dependentJointIds: payload.dependentJointIds,
          faceDescriptors: payload.evaluated.faceDescriptorsByDefinition
        });
      session.setProjectPhysical(payload.evaluated.physical);
      session.scene.refreshAssemblyProperties();
    } catch (failure:Exception) {
      session.setRecipeDocument(oldRecipe);
      throw failure;
    }
  }
}

private class EditorBlueprintSceneTarget implements BlueprintSceneTarget {
  public var sceneSurface:SceneSurface {
    get return scene;
  }

  public function new(final scene:EditorScene) {}

  public function hasObject(id:String):Bool return scene.object(id) != null;

  public function copyVisibilityOnto(records:Array<SceneObjectData>):Void {
    for (record in records) {
      final previous = scene.object(record.id);
      if (previous != null) {
        record.visible = previous.visible;
        record.hiddenBy = previous.hiddenBy.copy();
      }
    }
  }

  public function replaceGeneratedGeometry(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>):Void
    scene.replaceGeneratedGeometry(records, meshes);

  public function setOccurrenceTransforms(transforms:Array<{
    id:String,
    x:Float,
    y:Float,
    z:Float,
    rotation:Array<Float>
  }>):Void scene.setAssemblyOccurrenceTransforms(transforms);
}
