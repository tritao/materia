package app.project;

import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectDeltas.ProjectSaveData;
import app.headless.ProjectManifestSnapshot;
import app.headless.ProjectMaterializer;
import app.headless.ProjectSceneRecord;
import app.headless.RecipeDocuments;
import app.headless.SceneCodec;
import app.ui.EditorScene;
import cadkit.modeling.AssemblyState;
import machinekit.ui.ProcessJobCapabilities.CncJobCapability;
import machinekit.ui.ProcessJobCapabilities.PrintJobCapability;
import machinekit.ui.ProcessJobCapabilities.WireCutJobCapability;
import materia.project.FileAccess;
import materialkit.MaterialDef;
import processkit.foam.WireCutJob;
import projectkit.scene.SceneObjectData;
import simkit.ui.SensorConfiguration;
import std.json.JsonObject;
import toolpathkit.motion.CncJob;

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
    session.setPresentation(ProjectMaterializer.mergedPresentation(generated, session.authoredPresentation));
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
    final nextRecipe = RecipeDocuments.decode(recipeText);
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
    final opened = ProjectMaterializer.open(absolute, root, project, materials, snapshot);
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
      next = EditorScene(opened.content.objects, nextDocument, null, generated.geometryBySnapshot,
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
    final nextRecipe = RecipeDocuments.decode(generated.recipeDocument);
    session.replace(next, nextSensors, absolute, null, nextDocument);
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
      sheetStocks: generated.sheets
    });
    attachProcessCapabilities(session, generated.cncJob, generated.printJob, generated.wireJob);
  }

  public static function refreshRecipeScene(session:ProjectDocumentSession,
      reference:String,
      encodedRecipe:Null<String>,
      saved:ProjectSaveData):Void {
    final next = ProjectMaterializer.regenerate(reference, encodedRecipe, saved, session.authoredPresentation,
      session.customMaterials);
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
}
