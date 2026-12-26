package app;

import app.GeneratedAssemblyScene;
import app.PrintedPatternTextures;
import app.ProjectSceneRecord.ProjectFieldOverride;
import app.ProjectSceneRecord.ProjectSceneInstance;
import bimkit.BimDocument;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.DocumentCodec;
import machinekit.document.MachineKitRecipes;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.presentation.PresentationEdits;
import materia.project.Appearance.Appearances;
import materia.project.AtomicWrite;
import materia.project.FileAccess;
import materia.project.JsonText;
import materia.project.MaterialDef;
import materia.project.MaterialLibrary;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import nativekit.scene.GeometryData;
import processkit.session.RobotMotionTrack;
import projectkit.authoring.DocumentVariant;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import toolpathkit.motion.CncJob;

/** Generated project loading, delta materialization, saving, and live-reload state for `ProjectDocumentSession`. */
@:access(app.ProjectDocumentSession) class ProjectPersistence {
  static final EDITABLE_FIELDS:ReadonlyArray<String> = [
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

  /** Transfer an unsaved document across a development module reload. */
  public static function liveState(session:ProjectDocumentSession):String {
    final editing = session.architecture;
    final part = session.scene.part;
    final assembly = session.mechanical;
    final blueprint = session.blueprintAssembly;
    final source = editing != null ? editing.accepted : part != null ? part.current.source
      : assembly != null ? assembly.current.source.document.source : blueprint != null ? blueprint.source : null;
    if (source != null) return Json.print(JsonValue.Object(JsonObject.of([
      new JsonField("path", session.path == null ? JsonValue.Null : JsonValue.Text(session.path)),
      new JsonField("design", JsonValue.Text(part == null ? "design" : "part")),
      new JsonField("manifest",
        session.designProject == null ? JsonValue.Null : JsonValue.Text(session.designProject.path)),
      new JsonField("content", JsonValue.Text(source)),
      new JsonField("draft", editing == null ? JsonValue.Null : JsonValue.Text(editing.draft)),
      new JsonField("layers", JsonValue.List([for (layer in session.variant?.layers ?? [])
        JsonValue.List([JsonValue.Text(layer.path), JsonValue.Text(layer.document.source)])])),
      new JsonField("saved", session.savedSource == null ? JsonValue.Null : JsonValue.Text(session.savedSource)),
      new JsonField("dirty", JsonValue.Bool(session.isDirty()))
    ])));
    var destination = session.path
      != null ? session.path : session.projectReference != null
      ? session.projectReference + ".materia" : std.fs.Files.workingDirectory().toString() + "/untitled.materia";
    var project = session.projectReference == null ? null : projectSaveData(session, destination);
    return Json.print(JsonValue.Object(JsonObject.of([
      new JsonField("path", session.path == null ? JsonValue.Null : JsonValue.Text(session.path)),
      new JsonField("destination", JsonValue.Text(destination)),
      new JsonField("content", JsonValue.Text(SceneCodec.encode(session.scene,
        session.sensors,
        session.scriptOwnership == null ? null : session.scriptOwnership.record(),
        session.bim,
        project == null ? null : project.record,
        project == null ? null : project.authored,
        session.customMaterials,
        session.recipeDocument == null ? null : DocumentCodec.encode(session.recipeDocument),
        session.robotMotions))),
      new JsonField("dirty", JsonValue.Bool(session.isDirty()))
    ])));
  }

  public static function restoreLiveState(session:ProjectDocumentSession, value:String,
      ?projects:Map<String, DesignProject>):Void {
    var state = JsonText.parse(value, "the live document state").asObject();
    if (state == null) throw "Live document state must be a JSON object";
    var destination = state.string("destination");
    var content = state.string("content");
    if (content == null) throw "Live document state is incomplete";
    final oldPath = state.string("path");
    final manifest = state.string("manifest");
    final design = state.string("design");
    var project:Null<DesignProject> = null;
    if (design != null && manifest != null) {
      project = projects?.get(manifest);
      if (project == null) {
        final selection = DesignProject.inspect(manifest) ?? throw new Exception("Expected a design project");
        project = selection.project;
        if (projects != null) projects.set(manifest, project);
      }
    }
    switch design {
      case "part": session.openPart(oldPath, content);
      case "design":
        final owner = project;
        final link = owner == null ? null : owner.links.find(item -> owner.location(item) == oldPath);
        if (owner != null && link != null && link.kind == Assembly) {
          // Resolve the links required by the unsaved revision, even if the file on disk differs.
          final revision = switch std.document.Document.parse(content) {
            case Ok(document): document;
            case Err(problem): throw new Exception('Could not parse unsaved assembly revision: ${problem.describe(content)}');
          };
          if (BlueprintAssemblySession.isBlueprintAssemblyDocument(revision)) {
            session.openBlueprintAssembly(oldPath, content, owner);
          } else {
            final item = owner.read(link.id, revision).item;
            session.openMechanical(oldPath, revision, item.parts, owner:);
            if (session.mechanical != null) session.mechanical.variantFiles = DesignProject.variantFiles(item);
          }
        } else session.openDesign(oldPath, content);
        final draft = state.string("draft");
        if (draft != null && draft != content) session.architecture?.input(draft);
      case null:
        if (destination == null) throw "Live document state has no destination";
        session.openContent(destination, content);
        session.path = oldPath;
      default: throw "Unknown live document type";
    }
    if (project != null) session.attachProject(project);
    session.variant = liveLayers(state);
    session.savedSource = state.string("saved");
    if (state.bool("dirty") == true) session.document.markExternallyDirty();
  }

  /** The variant files as they were when the document was last opened or saved, not as they are on disk now. */
  static function liveLayers(state:JsonObject):Null<DocumentVariant> {
    final texts:Map<String, String> = [];
    var active:Null<String> = null;
    for (entry in state.field("layers")?.asList() ?? []) {
      final path = entry.at(0)?.asText(), text = entry.at(1)?.asText();
      if (path == null || text == null) throw "Live document layers are incomplete";
      texts.set(path, text);
      active = path;
    }
    if (active == null) return null;
    return switch DocumentVariant.load(active, path -> {
      final text = texts.get(path);
      return text == null ? Err('Missing live document layer $path') : Ok(text);
    }) {
      case Ok(found): found;
      case Err(reason): throw new Exception(reason);
    };
  }

  /** Open everything a project's generator made, retaining its source manifest. */
  public static function openGeneratedProject(session:ProjectDocumentSession,
      generated:GeneratedAssemblyScene, manifestPath:Null<String>):Void {
    openGeneratedScene(session,
      generated.objects,
      manifestPath,
      generated.geometryBySnapshot,
      generated.assemblyDefinition,
      generated.assemblyState,
      generated.localCentersByDefinition,
      generated.metresPerUnit,
      generated.physical,
      generated.recipeDocument,
      generated.robotMotions,
      generated.faceDescriptorsByDefinition,
      generated.cncJob,
      generated.mobileBase,
      generated.missions,
      generated.robotTools,
      generated.robotSensors,
      generated.machineMotion,
      generated.assemblyModel,
      generated.controllers,
      generated.signals,
      generated.sheets,
      generated.printJob,
      generated.wireJob,
      generated.patternTexturesBySnapshot);
    session.projectVariant = generated.projectVariant;
    session.presentationGeometryFingerprint = generated.presentationGeometryFingerprint
      == null ? "" : generated.presentationGeometryFingerprint;
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.navigation = generated.navigation;
    session.generatedPresentation = generated.presentation;
    var presentationDefinition = generated.assemblyDefinition;
    session.presentation = presentationDefinition == null ? null : PresentationEdits.merge(presentationDefinition,
      session.generatedPresentation,
      session.authoredPresentation);
  }

  /** Remember each part's recorded steps with the frame of its static geometry, so it can be rolled back later. */
  static function registerGeneratedMetadata(session:ProjectDocumentSession,
      generated:GeneratedAssemblyScene):Void {
    session.scene.partNumbers = generated.partNumbers == null ? new Map() : generated.partNumbers;
    session.scene.histories.clear();
    var histories = generated.histories, definition = generated.assemblyDefinition;
    if (histories == null || definition == null) return;
    var flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    // A history is recorded once per part definition (on its first occurrence); every occurrence of that definition shows it.
    var byDefinition = new Map<String, String>();
    for (history in histories) for (occurrence in flat.occurrences) if (occurrence.id == history.occurrence)
      byDefinition.set(occurrence.definition, history.document);
    for (occurrence in flat.occurrences) {
      var document = byDefinition.get(occurrence.definition);
      if (document == null) continue;
      var centre = generated.localCentersByDefinition.get(occurrence.definition);
      if (centre != null) session.scene.histories.register("project:" + occurrence.id, document, centre,
        generated.metresPerUnit);
    }
  }

  /** Open generated geometry while retaining its source manifest. */
  public static function openGeneratedScene(session:ProjectDocumentSession,
      data:Array<SceneObjectData>,
      ?manifestPath:String,
      ?geometryBySnapshot:Map<String, GeometryData>,
      ?assemblyDefinition:AssemblyDefinition,
      ?assemblyState:AssemblyStateRecord,
      ?localCentersByDefinition:Map<String, Array<Float>>,
      metresPerUnit:Float = 1.0,
      ?physical:AssemblyPhysicalData,
      ?recipeText:String,
      ?motions:Array<RobotMotionTrack>,
      ?faceDescriptors:Map<String, String>,
      ?cnc:CncJob,
      ?mobile:SceneArtifactMobileBase,
      ?work:Array<SceneArtifactMission>,
      ?tools:Array<SceneArtifactRobotTool>,
      ?sensors:Array<SceneArtifactRobotSensor>,
      ?machine:materia.project.SceneArtifact.SceneArtifactMachineMotion,
      ?model:cadkit.modeling.CompiledAssembly,
      ?cellControllers:Array<materia.project.SceneArtifact.SceneArtifactCellController>,
      ?cellSignals:Array<materia.project.SceneArtifact.SceneArtifactCellSignal>,
      ?sheetStocks:Array<materia.project.SceneArtifactSheet>,
      ?print:materia.project.SceneArtifact.SceneArtifactPrinting,
      ?wire:WireCutJob,
      ?patternTexturesBySnapshot:Map<String, PrintedPatternTextures.PatternTexture>):Void {
    if (data == null || data.length == 0) throw "Generated project preview contains no scene objects";
    // A generated project with no manifest on disk (a preview, a test's artifact) has no reference to save or reload.
    var reference = manifestPath == null
      || !std.fs.Files.metadata(manifestPath).isOk() ? null : FileAccess.canonical(manifestPath).toString();
    var nextDocument = ProjectDocumentSession.createDocument();
    var next = new EditorScene(data, nextDocument, null, geometryBySnapshot, patternTexturesBySnapshot);
    if (reference != null) next.configureComponentFinishes(data);
    var nextSensors:SensorConfiguration;
    var nextBim:BimDocument;
    var createdSensors:Null<SensorConfiguration> = null;
    var createdBim:Null<BimDocument> = null;
    try {
      nextSensors = new SensorConfiguration(null, nextDocument, assemblyDefinition != null);
      createdSensors = nextSensors;
      nextBim = new BimDocument();
      createdBim = nextBim;
    } catch (error:Exception) {
      next.dispose();
      if (createdSensors != null) createdSensors.dispose();
      if (createdBim != null) createdBim.close();
      throw error;
    }
    var runtime:Null<AssemblyState> = null;
    try {
      runtime = assemblyDefinition == null ? null : model != null
        && model.definition == assemblyDefinition ? AssemblyState.fromModel(model,
        assemblyState) : new AssemblyState(assemblyDefinition,
        assemblyState);
      ProjectAssemblyController.configureAssembly(session, next, assemblyDefinition);
    } catch (error:Exception) {
      next.dispose();
      if (nextSensors != null) nextSensors.dispose();
      if (nextBim != null) nextBim.close();
      throw error;
    }
    var nextRecipe = ProjectDocumentSession.decodeRecipe(recipeText);
    session.replace(next, nextSensors, null, null, nextBim, nextDocument);
    session.recipeDocument = nextRecipe;
    ProjectAssemblyController.installAssemblyRuntime(session,
      assemblyDefinition,
      runtime,
      localCentersByDefinition,
      metresPerUnit,
      null,
      faceDescriptors);
    session.projectPhysical = physical;
    session.robotMotions = motions == null ? [] : motions.copy();
    session.cncJob = cnc;
    session.mobileBase = mobile;
    session.missions = work == null ? null : work.copy();
    session.robotTools = tools == null ? [] : tools.copy();
    session.robotSensors = sensors == null ? [] : sensors.copy();
    session.machineMotion = machine;
    session.hobbingScenario = machine == null || machine.hobbing == null ? null : machine.hobbing.scenario;
    session.controllers = cellControllers == null ? [] : cellControllers.copy();
    session.signals = cellSignals == null ? [] : cellSignals.copy();
    session.sheets = sheetStocks == null ? [] : sheetStocks.copy();
    session.printJob = print;
    session.wireJob = wire;
    if (reference != null) {
      session.projectReference = reference;
      session.projectBaseline = data;
    }
  }

  public static function openProjectDocument(session:ProjectDocumentSession,
      absolute:String,
      root:std.json.JsonObject, project:ProjectSceneRecord, materials:Array<MaterialDef>,
      ?snapshot:ProjectManifestSnapshot):Void {
    final reference = FileAccess.canonical(ProjectDocumentSession.projectFile(absolute, project.reference)).toString();
    if (ProjectSourceLoader.isPrebuilt(project.reference) != ProjectSourceLoader.isPrebuilt(reference))
      throw new Exception("Resolved project type differs from the scene reference");
    if (snapshot != null) snapshot.verify(reference);
    var savedRecipe = root.string("recipeDocument");
    var diagnostics:Array<String> = [];
    var projectRequirement = ProjectSourceLoader.executionRequirement(reference, project.variantId, snapshot);
    var generated = ProjectSourceLoader.load(reference,
      projectRequirement.reconcilesSavedRecipe ? savedRecipe : null,
      null,
      project.variantId, snapshot);
    if (savedRecipe != null && generated.assemblyDefinition != null
      && generated.assemblyDefinition.id == "rectangular-extrusion-frame") {
      var frameRecipe = ProjectDocumentSession.decodeRecipe(savedRecipe);
      if (frameRecipe != null) {
        try {
          var settings = machinekit.extrusion.ExtrusionFrameSettings.read(frameRecipe);
          if (settings != null)
            generated = new ProjectArtifactLoader().load(materia.project.SceneArtifact.encode(settings.artifact()));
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
        != null) for (diagnostic in generated.recipeDiagnostics) diagnostics.push(diagnostic);
    } else if (!ProjectSourceLoader.isPrebuilt(reference) && savedRecipe != null && generated.recipeDocument != null) {
      var reconciled = ProjectDocumentSession.reconcileRecipe(generated.recipeDocument, savedRecipe, diagnostics);
      if (reconciled.changed) generated = ProjectSourceLoader.load(reference,
        reconciled.text,
        null,
        project.variantId, snapshot);
      else generated.recipeDocument = reconciled.text;
    }
    // The saved state belongs to the definition with the mates overlay laid over it (a mate may have become a joint).
    var generatedDefinition = generated.assemblyDefinition;
    final original = ProjectAssemblyMates.decode(project.assemblyMates);
    var overlaid = ProjectAssemblyController.overlayDefinition(generatedDefinition,
      original,
      generated.faceDescriptorsByDefinition);
    // A converted joint removes the child's root pose and adds a coordinate. Neither can be
    // interpreted against the bare generator. Keep the saved configuration intact until repair.
    final suspended = overlaid.problem != null && original.joints.length > 0 && generatedDefinition != null;
    if (suspended && generatedDefinition != null)
      ProjectAssemblyController.validateSuspended(generatedDefinition, original, project);
    generated.assemblyDefinition = suspended ? generatedDefinition : overlaid.definition;
    // Null means no saved choice (derive from the definition); an empty list is an explicit choice of none.
    var dependentJoints = suspended
      || project.assemblyDependentJoints == null ? null : project.assemblyDependentJoints.copy();
    if (dependentJoints != null)
      ProjectAssemblyController.validateAssemblyDependentJoints(generated.assemblyDefinition, dependentJoints);
    var savedPresentation = project.presentation == null ? null : PresentationEdits.decode(project.presentation);
    if (savedPresentation != null
      && generated.assemblyDefinition == null) throw "Authored presentation has no assembly";
    if (generated.assemblyDefinition != null) PresentationEdits.merge(generated.assemblyDefinition,
      generated.presentation,
      savedPresentation);
    var stateRecord = generated.assemblyState;
    if (!suspended && project.assemblyState != null) {
      if (generated.assemblyDefinition == null) throw "Generated project state has no kinematic assembly definition";
      stateRecord = AssemblyDefinitionCodec.decodeState(generated.assemblyDefinition, project.assemblyState);
    }
    if (stateRecord != null
      && generated.assemblyDefinition != null) generated = MateriaProjectRunner.evaluateAssemblyState(generated,
      stateRecord);
    var baseline = generated.objects;
    var data = materializeProject(baseline, project, SceneCodec.decodeRoot(root), diagnostics, materials);
    var nextDocument = ProjectDocumentSession.createDocument();
    var next:EditorScene, nextSensors:SensorConfiguration, nextBim:BimDocument;
    var createdScene:Null<EditorScene> = null;
    var createdSensors:Null<SensorConfiguration> = null;
    var createdBim:Null<BimDocument> = null;
    try {
      next = new EditorScene(data, nextDocument, null, generated.geometryBySnapshot,
        generated.patternTexturesBySnapshot);
      createdScene = next;
      next.configureComponentFinishes(baseline);
      nextSensors = new SensorConfiguration(SceneCodec.decodeSensorsRoot(root),
        nextDocument,
        generated.assemblyDefinition != null);
      createdSensors = nextSensors;
      nextBim = SceneCodec.decodeBimRoot(root);
      createdBim = nextBim;
    } catch (error:Exception) {
      if (createdScene != null) createdScene.dispose();
      if (createdSensors != null) createdSensors.dispose();
      if (createdBim != null) createdBim.close();
      throw error;
    }
    var runtime:Null<AssemblyState> = null;
    try {
      runtime = generated.assemblyDefinition == null ? null : new AssemblyState(generated.assemblyDefinition,
        stateRecord);
      ProjectAssemblyController.configureAssembly(session, next, generated.assemblyDefinition);
    } catch (error:Exception) {
      if (next != null) next.dispose();
      if (nextSensors != null) nextSensors.dispose();
      if (nextBim != null) nextBim.close();
      throw error;
    }
    var nextRecipe = ProjectDocumentSession.decodeRecipe(generated.recipeDocument);
    session.replace(next, nextSensors, absolute, null, nextBim, nextDocument);
    session.recipeDocument = nextRecipe;
    session.projectReference = reference;
    session.projectBaseline = baseline;
    session.projectVariant = generated.projectVariant;
    session.authoredPresentation = savedPresentation;
    session.presentationGeometryFingerprint = generated.presentationGeometryFingerprint
      == null ? "" : generated.presentationGeometryFingerprint;
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.navigation = generated.navigation;
    session.generatedPresentation = generated.presentation;
    var presentationDefinition = generated.assemblyDefinition;
    session.presentation = presentationDefinition == null ? null : PresentationEdits.merge(presentationDefinition,
      session.generatedPresentation,
      session.authoredPresentation);
    session.suspendedAssembly = suspended ? project : null;
    session.staleProjectEdits = diagnostics;
    session.staleProjectRecord = diagnostics.length == 0 ? null : project;
    ProjectAssemblyController.installAssemblyRuntime(session,
      generated.assemblyDefinition,
      runtime,
      generated.localCentersByDefinition,
      generated.metresPerUnit,
      dependentJoints,
      generated.faceDescriptorsByDefinition,
      suspended ? original : overlaid.overlay,
      generatedDefinition,
      suspended ? "Joint editing paused until the generator is repaired. " + overlaid.problem : overlaid.problem);
    session.projectPhysical = generated.physical;
    session.robotMotions = generated.robotMotions == null ? [] : generated.robotMotions.copy();
    session.cncJob = generated.cncJob;
    session.mobileBase = generated.mobileBase;
    session.missions = generated.missions;
    session.robotTools = generated.robotTools == null ? [] : generated.robotTools.copy();
    session.robotSensors = generated.robotSensors == null ? [] : generated.robotSensors.copy();
    session.machineMotion = generated.machineMotion;
    session.hobbingScenario = session.machineMotion == null || session.machineMotion.hobbing == null ? null
      : session.machineMotion.hobbing.scenario;
    session.controllers = generated.controllers == null ? [] : generated.controllers.copy();
    session.signals = generated.signals == null ? [] : generated.signals.copy();
    session.sheets = generated.sheets == null ? [] : generated.sheets.copy();
    session.printJob = generated.printJob;
    session.wireJob = generated.wireJob;
  }

  public static function save(session:ProjectDocumentSession, ?file:String):Void {
    var destination = file == null ? session.path : file;
    if (destination == null) throw "Choose a filename for this scene";
    var absolute = ProjectDocumentSession.checkedPath(destination);
    final part = session.scene.part;
    if (part != null) {
      if (!absolute.endsWith(".part.hxon")) throw "Save a part with the .part.hxon extension";
      if (part.recovering)
        throw new Exception("Repair the unresolved references and apply the rebuilt part before saving");
      if (part.hasDraftChanges) throw new Exception("Apply or cancel feature edits before saving");
      // A draft that changed nothing has nothing to lose.
      if (part.editingFeature) part.cancelFeature();
      writeDesign(session, absolute, part.current.source);
      session.path = absolute;
      session.document.markSaved();
      session.scene.markSaved();
      final notify = session.onPartSaved;
      if (notify != null) notify(absolute);
      return;
    }
    final blueprint = session.blueprintAssembly;
    if (blueprint != null) {
      if (!absolute.endsWith(".assembly.hxon") && !absolute.endsWith(".hxon"))
        throw "Save a blueprint assembly with the .assembly.hxon extension";
      writeDesign(session, absolute, blueprint.source);
      blueprint.markSaved(absolute);
      session.path = absolute;
      session.document.markSaved();
      session.scene.markSaved();
      final notify = session.onPartSaved;
      if (notify != null) notify(absolute);
      return;
    }
    final assembly = session.mechanical;
    if (assembly != null) {
      final project = session.designProject;
      if (!session.canSaveRecipeAssembly() || absolute != session.path || project == null)
        throw new Exception("Only linked assemblies can be saved to their original project path");
      final link = project.links.find(candidate -> project.location(candidate) == absolute);
      // Check the links being saved, so that a repointed link can replace a broken one.
      final revision = assembly.current.source.document;
      if (link == null) throw new Exception("Assembly is no longer linked to the project");
      final item = project.read(link.id, revision).item;
      writeDesign(session, absolute, revision.source);
      assembly.variantFiles = DesignProject.variantFiles(item);
      session.document.markSaved();
      session.scene.markSaved();
      // Assemblies that link this one rebuild from the saved file.
      final notify = session.onPartSaved;
      if (notify != null) notify(absolute);
      _ = session.retryRefresh();
      return;
    }
    final editing = session.architecture;
    if (editing != null) {
      if (!absolute.endsWith(".hxon") || absolute.endsWith(".part.hxon")
        || absolute.endsWith(".project.hxon")) throw "Choose a building .hxon file";
      editing.submit();
      if (editing.draft != editing.accepted) throw editing.message;
      writeDesign(session, absolute, editing.accepted);
      session.path = absolute;
      session.document.markSaved();
      session.scene.markSaved();
      return;
    }
    if (absolute.endsWith(".hxon")) throw "A scene cannot overwrite an HXON document";
    var project = session.projectReference == null ? null : projectSaveData(session, absolute);
    AtomicWrite.text(absolute,
      SceneCodec.encode(session.scene,
      session.sensors,
      session.scriptOwnership == null ? null : session.scriptOwnership.record(),
      session.bim,
      project == null ? null : project.record,
      project == null ? null : project.authored,
      session.customMaterials,
      session.recipeDocument == null ? null : DocumentCodec.encode(session.recipeDocument),
      session.robotMotions));
    // Do not move the savepoint or change the document path until publication succeeds.
    session.path = absolute;
    session.document.markSaved();
    session.scene.markSaved();
    if (session.scriptOwnership != null) session.scriptOwnership.markSaved();
  }

  /**
   * A file behind the design that no longer holds the text last read or written here, or null. Compares whole files,
   * since composing a variant can hide edits such as comments. The paths in `skipped` may differ.
   */
  public static function changedOnDisk(session:ProjectDocumentSession, skipped:Array<String>):Null<String> {
    final layers = session.variant, file = session.path;
    final files:Array<{path:String, text:Null<String>}> = layers != null
      ? [for (layer in layers.layers) {path: layer.path, text: layer.document.source}]
      : file == null ? [] : [{path: file, text: session.savedSource}];
    return files.find(saved -> !skipped.contains(saved.path) && switch std.fs.Files.readText(saved.path) {
      case Ok(text): text != saved.text;
      case Err(_): true;
    })?.path;
  }

  /** Resolve existing aliases and, for a deleted file, aliases of its parent directory. */
  static function designLocation(file:String):String {
    final target = std.fs.Path.of(file);
    return switch std.fs.Files.canonical(target) {
      case Ok(resolved): resolved.toString();
      case Err(_):
        final folder = target.parent();
        if (folder == null) return target.toString();
        switch std.fs.Files.canonical(folder) {
          case Ok(parent): parent.join(target.name()).toString();
          case Err(_): target.toString();
        }
    };
  }

  /** Refuses a save that would replace, or build on, text this document has not read. */
  static function checkSavedFiles(session:ProjectDocumentSession, absolute:String):Void {
    final current = session.path;
    // Save As leaves the current file alone, but a variant still depends on the files below it.
    final skipped:Array<String> = [];
    if (current != null && current != absolute) {
      final destination = designLocation(absolute);
      if (destination != designLocation(current)) skipped.push(current);
      final layers = session.variant;
      if (layers != null) for (layer in layers.layers)
        if (layer.path != current && designLocation(layer.path) == destination)
        throw new Exception("Choose a different file. This variant depends on " + layer.path);
    }
    final changed = changedOnDisk(session, skipped);
    if (changed == null) return;
    throw new Exception('${std.fs.Path.of(changed).name()} was changed or deleted on disk. '
      + (changed != current ? "This variant builds on it. Reopen the variant before saving."
      : session.mechanical != null ? "Reopen the project before saving."
      : "Use Save As to keep this version, or reopen the file to load the changes."));
  }

  /** Whether an existing file on disk is a `DocumentVariant` overlay (`variant "..." { base = ... }`). */
  static function isVariantFileOnDisk(file:String):Bool {
    return switch std.fs.Files.readText(file) {
      case Ok(content):
        switch DocumentVariant.sourcesOf(content) {
          case Ok(found): found != null;
          case Err(_): false;
        }
      case Err(_): false;
    };
  }

  /**
   * Explicitly writes the flattened resolved HXON document to `file` while refusing to overwrite
   * the active variant overlay, any layer beneath it, or any other variant overlay file on disk.
   */
  public static function saveAsResolved(session:ProjectDocumentSession, file:String):Void {
    final absolute = ProjectDocumentSession.checkedPath(file);
    final destination = designLocation(absolute);
    final layers = session.variant;
    if (layers != null) {
      for (layer in layers.layers) {
        if (designLocation(layer.path) == destination) {
          throw new Exception('Refusing to overwrite variant layer "${layer.fileName()}" with a flattened resolved '
            + "document. Choose a different filename.");
        }
      }
    }
    if (isVariantFileOnDisk(absolute)) {
      throw new Exception('Refusing to overwrite variant overlay "${std.fs.Path.of(absolute).name()}" with a '
        + "flattened resolved document. Choose a different filename.");
    }
    final part = session.scene.part;
    if (part != null) {
      if (!absolute.endsWith(".part.hxon")) throw "Save a part with the .part.hxon extension";
      if (part.recovering)
        throw new Exception("Repair the unresolved references and apply the rebuilt part before saving");
      if (part.hasDraftChanges) throw new Exception("Apply or cancel feature edits before saving");
      AtomicWrite.text(absolute, part.current.source);
      return;
    }
    final blueprint = session.blueprintAssembly;
    if (blueprint != null) {
      if (!absolute.endsWith(".assembly.hxon") && !absolute.endsWith(".hxon"))
        throw "Save a blueprint assembly with the .assembly.hxon extension";
      AtomicWrite.text(absolute, blueprint.source);
      return;
    }
    final editing = session.architecture;
    if (editing != null) {
      if (!absolute.endsWith(".hxon") || absolute.endsWith(".part.hxon")
        || absolute.endsWith(".project.hxon")) throw "Choose a building .hxon file";
      editing.submit();
      if (editing.draft != editing.accepted) throw editing.message;
      AtomicWrite.text(absolute, editing.accepted);
      return;
    }
    throw new Exception("Save As Resolved applies only to HXON design documents");
  }

  /** Writes a design. An edited variant goes back into its own file, and the files it builds on stay as they are. */
  static function writeDesign(session:ProjectDocumentSession, absolute:String, source:String):Void {
    final layers = session.variant;
    if (layers == null) {
      if (isVariantFileOnDisk(absolute)) {
        throw new Exception('Refusing to overwrite variant overlay "${std.fs.Path.of(absolute).name()}" with a '
          + "flattened document. Open the variant directly to edit it, or use Save As Resolved with a different filename.");
      }
      checkSavedFiles(session, absolute);
      AtomicWrite.text(absolute, source);
      session.savedSource = source;
      return;
    }
    final next = switch layers.at(absolute).andThen(copy -> copy.revise(source)) {
      case Ok(revised): revised;
      case Err(reason): throw new Exception(reason);
    };
    final overlayText = next.active.document.source;
    switch DocumentVariant.sourcesOf(overlayText) {
      case Ok(found) if (found != null):
      default:
        throw new Exception('Refusing to flatten variant overlay "${std.fs.Path.of(absolute).name()}". '
          + "Use Save As Resolved with a different filename to export a resolved copy.");
    }
    checkSavedFiles(session, absolute);
    AtomicWrite.text(absolute, overlayText);
    session.variant = next;
  }

  public static function refreshRecipeScene(session:ProjectDocumentSession):Void {
    var recipe = session.recipeDocument, reference = session.projectReference;
    if (recipe == null || reference == null) throw "This project has no editable recipe document";
    var saved = projectSaveData(session, session.path == null ? reference + ".materia" : session.path);
    var generated = MateriaProjectRunner.loadProject(reference, DocumentCodec.encode(recipe));
    var generatedDefinition = generated.assemblyDefinition;
    var overlaid = ProjectAssemblyController.overlayDefinition(generatedDefinition,
      session.assemblyMates,
      generated.faceDescriptorsByDefinition);
    if (session.assemblyMates.joints.length > 0 && (generatedDefinition == null || overlaid.problem != null))
      throw new Exception("Cannot refresh saved joints. " + (overlaid.problem ?? "Missing assembly definition"));
    generated.assemblyDefinition = overlaid.definition;
    var stateRecord = generated.assemblyState;
    if (saved.record.assemblyState != null
      && generated.assemblyDefinition != null) stateRecord =
      AssemblyDefinitionCodec.decodeState(generated.assemblyDefinition,
      saved.record.assemblyState);
    if (stateRecord != null
      && generated.assemblyDefinition != null) generated = MateriaProjectRunner.evaluateAssemblyState(generated,
      stateRecord);
    var nextPresentation = generated.assemblyDefinition == null
      ? null : PresentationEdits.merge(generated.assemblyDefinition,
      generated.presentation,
      session.authoredPresentation);
    var diagnostics:Array<String> = [];
    var data = materializeProject(generated.objects,
      saved.record,
      saved.authored,
      diagnostics,
      session.customMaterials);
    // Refuse a rebuild that does not fit before the scene changes.
    var nextState = generated.assemblyDefinition == null
      ? null : new AssemblyState(generated.assemblyDefinition, stateRecord);
    var dependentJoints = saved.record.assemblyDependentJoints;
    if (nextState != null && dependentJoints != null)
      ProjectAssemblyController.validateAssemblyDependentJoints(generated.assemblyDefinition, dependentJoints);
    session.scene.refreshGenerated(data, generated.geometryBySnapshot, generated.patternTexturesBySnapshot);
    // The next refresh compares the scene with this baseline, so the two change together.
    session.projectBaseline = generated.objects;
    session.presentationGeometryFingerprint = generated.presentationGeometryFingerprint
      == null ? "" : generated.presentationGeometryFingerprint;
    session.scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(session, generated);
    session.navigation = generated.navigation;
    session.generatedPresentation = generated.presentation;
    session.presentation = nextPresentation;
    session.suspendedAssembly = null;
    ProjectAssemblyController.installAssemblyRuntime(session,
      generated.assemblyDefinition,
      nextState,
      generated.localCentersByDefinition,
      generated.metresPerUnit,
      dependentJoints,
      generated.faceDescriptorsByDefinition,
      overlaid.overlay,
      generatedDefinition,
      overlaid.problem);
  }

  public static function projectSaveData(session:ProjectDocumentSession,
      destination:String):{
        record:ProjectSceneRecord,
        authored:Array<SceneObjectData>
      } {
    var baseline = session.projectBaseline, reference = session.projectReference;
    if (baseline == null || reference == null) throw "Generated project has no source baseline";
    var sources = new Map<String, SceneObjectData>();
    for (item in baseline) sources.set(item.id, item);
    var present = new Map<String, Bool>();
    var overrides:Array<ProjectFieldOverride> = [], instances:Array<ProjectSceneInstance> = [];
    var authored:Array<SceneObjectData> = [];
    for (item in session.scene.recordsForSave()) {
      var source = sources.get(item.id);
      if (source != null) {
        if (item.type != source.type || item.meshSnapshot
          != source.meshSnapshot) throw 'Generated geometry for "${item.id}" must come from its project source';
        present.set(item.id, true);
        addDeltas(overrides, item.id, item, source, !session.assemblyOccurrenceIds.exists(item.id));
      } else if (item.type == "cad-preview") {
        var origin:Null<SceneObjectData> = null;
        for (candidate in baseline) if (candidate.meshSnapshot == item.meshSnapshot) {
          origin = candidate;
          break;
        }
        if (origin == null) throw 'CAD preview "${item.id}" has no project source';
        var deltas:Array<ProjectFieldOverride> = [];
        addDeltas(deltas, item.id, item, origin, true);
        instances.push({sourceId: origin.id, id: item.id, overrides: deltas});
      } else authored.push(item);
    }
    var removed:Array<String> = [];
    for (item in baseline) if (!present.exists(item.id)) removed.push(item.id);
    var stale = session.staleProjectRecord;
    if (stale != null) {
      for (id in stale.removed) if (!sources.exists(id)) removed.push(id);
      for (edit in stale.overrides) if (!sources.exists(edit.targetId)) overrides.push(edit);
      for (instance in stale.instances) if (!sources.exists(instance.sourceId)) instances.push(instance);
    }
    var savedAssemblyState = session.projectAssemblyDefinition == null
      || session.assemblyRuntime == null ? null : AssemblyDefinitionCodec.encodeState(session.projectAssemblyDefinition,
      session.initialAssemblyState == null ? session.assemblyRuntime.record() : session.initialAssemblyState);
    final suspended = session.suspendedAssembly;
    var record:ProjectSceneRecord = {
      version: 2,
      reference: relativeReference(destination, reference),
      variantId: session.projectVariant,
      overrides: overrides,
      removed: removed,
      instances: instances,
      assemblyState: suspended == null ? savedAssemblyState : suspended.assemblyState,
      presentation: session.authoredPresentation == null
        ? null : PresentationEdits.encode(session.authoredPresentation),
      assemblyDependentJoints: suspended == null
        ? ProjectAssemblyController.savedDependentJoints(session) : suspended.assemblyDependentJoints,
      assemblyMates: suspended != null ? suspended.assemblyMates : session.assemblyMates.isEmpty()
        ? null : session.assemblyMates.encode()
    };
    return {record: record, authored: authored};
  }

  static function sameEditableField(property:String, item:SceneObjectData, source:SceneObjectData):Bool {
    if (property == "rotation") return sameRotation(item.rotation, source.rotation);
    if (property == "hiddenBy") return app.editor.SceneVisibility.same(item.hiddenBy, source.hiddenBy);
    final a = readEditableField(item, property), b = readEditableField(source, property);
    if (a is Float && b is Float) return Math.abs(a - b) < 1e-6;
    return a == b;
  }

  static function readEditableField(item:SceneObjectData, property:String):Null<Any> return switch property {
    case "label": item.label;
    case "x": item.x;
    case "y": item.y;
    case "z": item.z;
    case "rotation": item.rotation;
    case "collisionEnabled": item.collisionEnabled;
    case "dynamicBody": item.dynamicBody;
    case "mass": item.mass;
    case "materialId": item.materialId;
    case "visible": item.visible;
    case "hiddenBy": item.hiddenBy;
    default: null;
  };

  public static function addDeltas(result:Array<ProjectFieldOverride>,
      id:String,
      item:SceneObjectData,
      source:SceneObjectData,
      includePose:Bool):Void {
    for (property in EDITABLE_FIELDS) {
      if (!includePose && ["x", "y", "z", "rotation"].indexOf(property) >= 0) continue;
      var value = readEditableField(item, property);
      if (property == "materialId" && value == null) continue;
      if (sameEditableField(property, item, source)) continue;
      result.push({
        targetId: id,
        property: property,
        kind: property == "hiddenBy" ? "text-list" : property == "rotation" ? "vector" : (value is Bool)
          ? "boolean" : (value is String) ? "text" : "number",
        value: value
      });
    }
    if (Math.abs(item.red - source.red) >= 1e-6
      || Math.abs(item.green - source.green) >= 1e-6 || Math.abs(item.blue - source.blue) >= 1e-6) result.push({
        targetId: id,
        property: "visual.baseColor",
        kind: "vector",
        value: [item.red, item.green, item.blue]
      });
    var appearance = item.appearance == null ? Appearances.neutral() : item.appearance;
    var baselineAppearance = source.appearance == null ? Appearances.neutral() : source.appearance;
    if (appearance.finish != baselineAppearance.finish) result.push({
      targetId: id,
      property: "visual.finish",
      kind: "text",
      value: appearance.finish
    });
    if (Math.abs(appearance.metallic - baselineAppearance.metallic) >= 1e-6) result.push({
      targetId: id,
      property: "visual.metallic",
      kind: "number",
      value: appearance.metallic
    });
    if (Math.abs(appearance.roughness - baselineAppearance.roughness) >= 1e-6) result.push({
      targetId: id,
      property: "visual.roughness",
      kind: "number",
      value: appearance.roughness
    });
  }

  public static function materializeProject(baseline:Array<SceneObjectData>,
      project:ProjectSceneRecord,
      authored:Array<SceneObjectData>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>):Array<SceneObjectData> {
    var sources = new Map<String, SceneObjectData>();
    for (item in baseline) sources.set(item.id, item);
    var removed = new Map<String, Bool>();
    for (id in project.removed) {
      if (!sources.exists(id)) diagnostics.push("removed:" + id);
      else removed.set(id, true);
    }
    var overrides = new Map<String, Array<ProjectFieldOverride>>();
    for (edit in project.overrides) {
      var id = edit.targetId;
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
    var data:Array<SceneObjectData> = [];
    var ids = new Map<String, Bool>();
    for (item in baseline) if (!removed.exists(item.id)) {
      if (ids.exists(item.id)) throw 'Duplicate project part ID: ${item.id}';
      ids.set(item.id, true);
      data.push(applyDeltas(item, item.id, overrides.get(item.id), diagnostics, materials));
    }
    for (instance in project.instances) {
      var source = sources.get(instance.sourceId);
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
    var appearance = candidate.appearance == null ? Appearances.neutral() : candidate.appearance;
    candidate.appearance = appearance;
    switch (property) {
      case "visual.baseColor":
        var color = raw as? Array;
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
        if (raw == null) candidate.rotation = null;
        else {
          var components = raw as? Array;
          if (components == null) throw "Expected quaternion array";
          candidate.rotation = [for (component in components) expectFloat(component)];
        }
      case "hiddenBy":
        if (raw == null) candidate.hiddenBy = null;
        else {
          var masks = raw as? Array;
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
    if (edits != null) for (edit in edits) {
      if ((EDITABLE_FIELDS.indexOf(edit.property) < 0
        && VISUAL_FIELDS.indexOf(edit.property) < 0) || edit.targetId != id) {
        diagnostics.push("override:" + id + ":" + edit.property);
        continue;
      }
      var previous = withoutMesh(value);
      try {
        applyEditableOverride(value, edit.property, edit.value);
        decodeProjectObject(value, materials);
      } catch (_:Exception) {
        value = previous;
        diagnostics.push("override:" + id + ":" + edit.property);
      }
    }
    return decodeProjectObject(value, materials, source.meshSnapshot);
  }

  static function decodeProjectObject(value:SceneObjectData, materials:Array<MaterialDef>,
      ?snapshot:String):SceneObjectData {
    var candidate = withoutMesh(value);
    candidate.meshSnapshot = "_";
    var result = SceneCodec.decode(Json.print(DocumentCodec.toJsonValue({
      format: SceneCodec.FORMAT,
      version: SceneCodec.VERSION,
      materials: JsonText.parse(JsonWire.encode(MaterialLibrary.all().concat(materials)), "the material library"),
      objects: [SceneCodec.encodeObject(candidate, materials)]
    })))[0];
    result.meshSnapshot = snapshot;
    return result;
  }

  static function withoutMesh(item:SceneObjectData):SceneObjectData return new SceneObjectData {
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
    hiddenBy = app.editor.SceneVisibility.masks(item.hiddenBy),
    rotation = item.rotation == null ? null : item.rotation.copy(),
    cadGraph = null,
    meshSnapshot = null,
    sketchDraft = null
  };

  static function sameRotation(left:Null<Array<Float>>, right:Null<Array<Float>>):Bool {
    if (left == null || right == null) return left == right;
    if (left.length != 4 || right.length != 4) return false;
    for (index in 0...4) if (Math.abs(left[index] - right[index]) >= 1e-6) return false;
    return true;
  }

  static function relativeReference(destination:String, target:String):String {
    var folder = std.fs.Path.of(destination).parent()?.toString() ?? "";
    var from = materia.project.LaunchPaths.normalize(FileAccess.canonical(folder).toString()).split("/");
    var to = materia.project.LaunchPaths.normalize(target).split("/");
    if (from.length == 0 || to.length == 0 || from[0] != to[0]) return target;
    var index = 0;
    while (index < from.length && index < to.length && from[index] == to[index]) index++;
    var result:Array<String> = [];
    for (_ in index...from.length) result.push("..");
    for (part in to.slice(index)) result.push(part);
    return result.length == 0 ? "." : result.join("/");
  }
}
