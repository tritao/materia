package app.project;

import app.core.project.AssemblySessionHost.AssemblySessionHosts;
import app.core.project.AssemblySessionHost.PreparedAssembly;
import app.core.project.PresentationSessionHost.PresentationSessionHosts;
import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.headless.ProjectMaterializer;
import app.persistence.ProjectDeltas.ProjectSaveData;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.ProjectSceneRecord;
import app.persistence.SceneCodec;
import app.scene.EditorScene;
import app.scene.GeneratedMeshes;
import haxeon.ui.editing.EditorDocument;
import materia.cad.ui.SceneCadAdapter;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.material.MaterialDef;
import materia.project.FileAccess;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import std.json.JsonObject;

/** Installs generated and materialized projects as the live scene, sensors and assembly of a `ProjectDocumentSession`. */
class ProjectSceneInstaller {
  /** Open everything a project's generator made, retaining its source manifest. */
  public static function openGeneratedProject(session:ProjectDocumentSession,
      generated:MachineScene, manifestPath:Null<String>):Void {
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
    session.surfaces.attachGeneratedJobs(generated);
    session.setProjectVariant(generated.projectVariant);
    session.setPresentationGeometryFingerprint(generated.presentationGeometryFingerprint ?? "");
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.setNavigation(generated.navigation);
    final presentation = PresentationSessionHosts.of(session);
    presentation.adoptGenerated(generated.presentation);
    presentation.setCurrent(ProjectMaterializer(MachineArtifacts()).mergedPresentation(generated,
      presentation.authored));
  }

  /** Remember each part's recorded steps with the frame of its static geometry, so it can be rolled back later. */
  static function registerGeneratedMetadata(session:ProjectDocumentSession,
      generated:MachineScene):Void {
    session.scene.partNumbers = generated.partNumbers ?? Map();
    final cad = SceneCadAdapter.existing(session.scene);
    cad?.histories?.clear();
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
        SceneCadAdapter.of(session.scene).histories.register("project:" + occurrence.id, document, centre,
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
    var nextSensors:DocumentBoundState;
    var createdSensors:Null<DocumentBoundState> = null;
    try {
      nextSensors = session.surfaces.createDocumentState(nextDocument, empty: assemblyDefinition != null);
      createdSensors = nextSensors;
    } catch (error:Exception) {
      next.dispose();
      createdSensors?.dispose();
      throw error;
    }
    var prepared:Null<PreparedAssembly> = null;
    try {
      final assembly = AssemblySessionHosts.of(session);
      prepared = assemblyDefinition == null ? null : assembly.prepare(assemblyDefinition, assemblyState, model);
      assembly.configureScene(next, assemblyDefinition);
    } catch (error:Exception) {
      next.dispose();
      nextSensors?.dispose();
      throw error;
    }
    final nextRecipe = session.surfaces.decodeRecipe(recipeText);
    ProjectSessionLifecycle.replace(session, {
      scene: next,
      sensors: nextSensors,
      file: null,
      ownership: null,
      document: nextDocument,
      preserveRuntime: false
    });
    session.setRecipeDocument(nextRecipe);
    final faceDescriptors = options?.faceDescriptors ?? Map<String, String>();
    AssemblySessionHosts.of(session).install({
      definition: assemblyDefinition,
      prepared: prepared,
      centers: localCentersByDefinition,
      metresPerUnit: metresPerUnit,
      faceDescriptors: faceDescriptors
    });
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
    final opened = ProjectMaterializer(MachineArtifacts()).open(absolute, root, project, materials, {
      snapshot: snapshot,
      recipes: session.surfaces.recipeReconciler(),
      validation: session.artifactValidation(),
      objectValidators: session.sceneObjectValidators()
    });
    final generated = opened.content.generated;
    final stateRecord = opened.content.assemblyState;
    final diagnostics = opened.content.diagnostics;
    final baseline = generated.objects;
    final nextDocument = ProjectDocumentSession.createDocument();
    var next:EditorScene;
    var nextSensors:DocumentBoundState;
    var createdScene:Null<EditorScene> = null;
    var createdSensors:Null<DocumentBoundState> = null;
    try {
      next = EditorScene(opened.content.objects, nextDocument, null,
        GeneratedMeshes(generated.geometryBySnapshot, generated.patternTexturesBySnapshot), plugins: session.plugins,
        objectKinds: session.objectKinds);
      createdScene = next;
      next.configureComponentFinishes(baseline);
      nextSensors = session.surfaces.createDocumentState(nextDocument, SceneCodec.decodeSensorsRoot(root),
        generated.assemblyDefinition != null);
      createdSensors = nextSensors;
    } catch (error:Exception) {
      createdScene?.dispose();
      createdSensors?.dispose();
      throw error;
    }
    var prepared:Null<PreparedAssembly> = null;
    try {
      final assembly = AssemblySessionHosts.of(session);
      final definition = generated.assemblyDefinition;
      prepared = definition == null ? null : assembly.prepare(definition, stateRecord);
      assembly.configureScene(next, definition);
    } catch (error:Exception) {
      next?.dispose();
      nextSensors?.dispose();
      throw error;
    }
    final nextRecipe = session.surfaces.decodeRecipe(generated.recipeDocument);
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
    PresentationSessionHosts.of(session).adoptAuthored(opened.authoredPresentation);
    session.setPresentationGeometryFingerprint(generated.presentationGeometryFingerprint ?? "");
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.setNavigation(generated.navigation);
    final presentation = PresentationSessionHosts.of(session);
    presentation.adoptGenerated(generated.presentation);
    presentation.setCurrent(opened.content.presentation);
    session.staleProjectEdits = diagnostics;
    session.staleProjectRecord = diagnostics.length == 0 ? null : project;
    AssemblySessionHosts.of(session).install({
      definition: generated.assemblyDefinition,
      prepared: prepared,
      centers: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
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
    session.surfaces.attachGeneratedJobs(generated);
  }

  public static function refreshRecipeScene(session:ProjectDocumentSession,
      reference:String,
      encodedRecipe:Null<String>,
      saved:ProjectSaveData):Void {
    final next = ProjectMaterializer(MachineArtifacts()).regenerate(reference, encodedRecipe, saved,
      PresentationSessionHosts.of(session).authored,
      session.customMaterials, session.artifactValidation(), session.sceneObjectValidators());
    final generated = next.generated;
    // Refuse a rebuild that does not fit before the scene changes.
    final definition = generated.assemblyDefinition;
    final prepared = definition == null ? null
      : AssemblySessionHosts.of(session).prepare(definition, next.assemblyState);
    session.scene.refreshGenerated(next.objects, generated.geometryBySnapshot, generated.patternTexturesBySnapshot);
    // The next refresh compares the scene with this baseline, so the two change together.
    session.projectBaseline = generated.objects;
    session.setPresentationGeometryFingerprint(generated.presentationGeometryFingerprint ?? "");
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.setNavigation(generated.navigation);
    final presentation = PresentationSessionHosts.of(session);
    presentation.adoptGenerated(generated.presentation);
    presentation.setCurrent(next.presentation);
    AssemblySessionHosts.of(session).install({
      definition: definition,
      prepared: prepared,
      centers: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      dependentJointIds: saved.record.assemblyDependentJoints,
      faceDescriptors: generated.faceDescriptorsByDefinition
    });
  }

  public static function installSceneRecords(session:ProjectDocumentSession, records:Array<SceneObjectData>,
      meshes:Map<String, GeometryData>, absolute:Null<String>, viewOnly:Bool = false):Void {
    final owner = ProjectDocumentSession.createDocument();
    var next:Null<EditorScene> = null;
    var nextSensors:Null<DocumentBoundState> = null;
    var handedOff = false;
    try {
      next = EditorScene(records, owner, null, GeneratedMeshes(meshes), viewOnly:, plugins: session.plugins,
        objectKinds: session.objectKinds);
      nextSensors = session.surfaces.createDocumentState(owner);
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

  /** Opens a view-only scene of `records` as `document`, releasing them when it cannot. */
  public static function installViewScene(session:ProjectDocumentSession, records:Array<SceneObjectData>,
      meshes:Map<String, GeometryData>, absolute:Null<String>, document:EditorDocument):EditorScene {
    var next:Null<EditorScene> = null;
    var nextSensors:Null<DocumentBoundState> = null;
    var handedOff = false;
    try {
      next = EditorScene(records, document, null, GeneratedMeshes(meshes), viewOnly: true,
        plugins: session.plugins,
        objectKinds: session.objectKinds);
      next.prepareCadDetails();
      nextSensors = session.surfaces.createDocumentState(document);
      handedOff = true;
      session.replaceDocument({
        scene: next,
        sensors: nextSensors,
        file: absolute,
        ownership: null,
        document: document,
        preserveRuntime: false
      });
    } catch (error:Exception) {
      if (!handedOff) {
        next?.dispose();
        nextSensors?.dispose();
      }
      throw error;
    }
    return next;
  }

  public static function installEmptyOverlay(session:ProjectDocumentSession, absolute:Null<String>):Void {
    final doc = ProjectDocumentSession.createDocument();
    ProjectSessionLifecycle.replace(session, {
      scene: EditorScene([], doc, plugins: session.plugins, objectKinds: session.objectKinds),
      sensors: session.surfaces.createDocumentState(doc),
      file: absolute,
      ownership: null,
      document: doc,
      preserveRuntime: false
    });
  }
}
