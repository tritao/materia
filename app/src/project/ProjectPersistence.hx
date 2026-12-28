package app.project;

import app.core.project.HxonDocumentOpener.HxonDocumentOpenerRegistry;
import app.headless.GeneratedAssemblyScene;
import app.persistence.DesignFiles;
import app.persistence.DesignFiles.DesignFileState;
import app.persistence.DesignProject;
import app.persistence.ProjectDeltas;
import app.persistence.ProjectDeltas.ProjectSaveData;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.ProjectSceneRecord;
import app.persistence.SceneCodec;
import app.persistence.ScenePaths;
import machinekit.ui.RecipeDocuments;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.project.AtomicWrite;
import materia.project.JsonText;
import materia.project.PatternTexture;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materialkit.MaterialDef;
import nativekit.scene.GeometryData;
import projectkit.presentation.PresentationEdits;
import projectkit.scene.SceneObjectData;
import simkit.blueprint.ui.BlueprintAssemblyController;
import simkit.blueprint.ui.BlueprintAssemblySession;
import std.document.DocumentVariant;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Optional manifest, geometry, assembly, and simulation payload for `openGeneratedScene`. */
typedef GeneratedSceneOptions = {
  ?manifestPath:String,
  ?geometryBySnapshot:Map<String, GeometryData>,
  ?assemblyDefinition:AssemblyDefinition,
  ?assemblyState:AssemblyStateRecord,
  ?localCentersByDefinition:Map<String, Array<Float>>,
  ?metresPerUnit:Float,
  ?physical:AssemblyPhysicalData,
  ?recipeText:String,
  ?motions:Array<RobotMotionTrack>,
  ?faceDescriptors:Map<String, String>,
  ?mobile:SceneArtifactMobileBase,
  ?work:Array<SceneArtifactMission>,
  ?tools:Array<SceneArtifactRobotTool>,
  ?sensors:Array<SceneArtifactRobotSensor>,
  ?machine:materia.project.SceneArtifact.SceneArtifactMachineMotion,
  ?model:cadkit.modeling.CompiledAssembly,
  ?cellControllers:Array<materia.project.SceneArtifact.SceneArtifactCellController>,
  ?cellSignals:Array<materia.project.SceneArtifact.SceneArtifactCellSignal>,
  ?sheetStocks:Array<materia.project.SceneArtifactSheet>,
  ?patternTexturesBySnapshot:Map<String, PatternTexture>
}

/**
 * Saving, export, delta serialization, disk conflict detection, and live-reload state for
 * `ProjectDocumentSession`. Delegates generated project installation to
 * `ProjectSceneInstaller`.
 */
class ProjectPersistence {
  /** Transfer an unsaved document across a development module reload. */
  public static function liveState(session:ProjectDocumentSession):String {
    final editing = session.architecture;
    final openSite = session.site;
    final part = session.scene.part;
    final assembly = session.mechanical;
    final blueprint = session.blueprintAssembly;
    final source = if (editing != null) editing.accepted else if (openSite != null) openSite.source
      else if (part != null) part.current.source else if (assembly != null) assembly.current.source.document.source
      else blueprint?.source;
    final designProject = session.designProject;
    if (source != null) {
      return Json.print(JsonValue.Object(JsonObject.of([
        JsonField("path", session.path == null ? JsonValue.Null : JsonValue.Text(session.path)),
        JsonField("design", JsonValue.Text(part == null ? "design" : "part")),
        JsonField("manifest",
          designProject == null ? JsonValue.Null : JsonValue.Text(designProject.path)),
        JsonField("content", JsonValue.Text(source)),
        JsonField("draft", editing == null ? JsonValue.Null : JsonValue.Text(editing.draft)),
        JsonField("layers", JsonValue.List([for (layer in session.variant?.layers ?? [])
          JsonValue.List([JsonValue.Text(layer.path), JsonValue.Text(layer.document.source)])])),
        JsonField("saved", session.savedSource == null ? JsonValue.Null : JsonValue.Text(session.savedSource)),
        JsonField("dirty", JsonValue.Bool(session.isDirty()))
      ])));
    }
    final destination = session.path ?? (if (session.projectReference != null) session.projectReference
      + ".materia" else std.fs.Files.workingDirectory().toString() + "/untitled.materia");
    final project = session.projectReference == null ? null : projectSaveData(session, destination);
    return Json.print(JsonValue.Object(JsonObject.of([
      JsonField("path", session.path == null ? JsonValue.Null : JsonValue.Text(session.path)),
      JsonField("destination", JsonValue.Text(destination)),
      JsonField("content", JsonValue.Text(SceneCodec.encode(session.scene,
        session.sensors, {
          script: session.scriptOwnership?.record(),
          project: project?.record,
          authoredObjects: project?.authored,
          customMaterials: session.customMaterials,
          recipeDocument: RecipeDocuments.encode(session.recipeDocument),
          robotMotions: session.robotMotions
        }))),
      JsonField("dirty", JsonValue.Bool(session.isDirty()))
    ])));
  }

  public static function restoreLiveState(session:ProjectDocumentSession, value:String,
      ?projects:Map<String, DesignProject>):Void {
    final state = JsonText.parse(value, "the live document state").asObject();
    if (state == null) throw "Live document state must be a JSON object";
    final destination = state.string("destination");
    final content = state.string("content");
    if (content == null) throw "Live document state is incomplete";
    final oldPath = state.string("path");
    final manifest = state.string("manifest");
    final design = state.string("design");
    var project:Null<DesignProject> = null;
    if (design != null && manifest != null) {
      project = projects?.get(manifest);
      if (project == null) {
        final selection = DesignProject.inspect(manifest) ?? throw Exception("Expected a design project");
        project = selection.project;
        projects?.set(manifest, project);
      }
    }
    switch design {
      case "part": session.openPart(oldPath, content);
      case "design":
        final owner = project;
        final link = owner == null ? null : owner.links.find(item -> owner.location(item) == oldPath);
        if (owner != null && link != null && link.kind == Assembly) {
          // Resolve the links required by the unsaved revision, even if the file on disk differs.
          final parsed = switch HxonDocumentOpenerRegistry.parseRoot(content) {
            case Ok(res): res.document;
            case Err(problem): throw Exception('Could not parse unsaved assembly revision: $problem');
          };
          if (BlueprintAssemblySession.isBlueprintAssemblyDocument(parsed)) {
            BlueprintAssemblyController.openBlueprintAssembly(session, oldPath, content, owner.path);
          } else {
            final item = owner.read(link.id, parsed).item;
            session.openMechanical(oldPath, parsed, item.parts, owner:);
            final openedMechanical = session.mechanical;
            if (openedMechanical != null) openedMechanical.variantFiles = DesignProject.variantFiles(item);
          }
        } else {
          session.openDesign(oldPath, content);
        }
        final draft = state.string("draft");
        if (draft != null && draft != content) session.architecture?.input(draft);
      case null:
        if (destination == null) throw "Live document state has no destination";
        session.openContent(destination, content);
        session.setPath(oldPath);
      default: throw "Unknown live document type";
    }
    if (project != null) session.attachProject(project);
    session.setVariant(liveLayers(state));
    session.savedSource = state.string("saved");
    if (state.bool("dirty") == true) session.document.markExternallyDirty();
  }

  /** The variant files as they were when the document was last opened or saved, not as they are on disk now. */
  static function liveLayers(state:JsonObject):Null<DocumentVariant> {
    final texts:Map<String, String> = [];
    var active:Null<String> = null;
    for (entry in state.field("layers")?.asList() ?? []) {
      final path = entry.at(0)?.asText();
      final text = entry.at(1)?.asText();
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
      case Err(reason): throw Exception(reason);
    };
  }

  /** Open everything a project's generator made, retaining its source manifest. */
  public static function openGeneratedProject(session:ProjectDocumentSession,
      generated:GeneratedAssemblyScene, manifestPath:Null<String>):Void
    ProjectSceneInstaller.openGeneratedProject(session, generated, manifestPath);

  /** Open generated geometry while retaining its source manifest. */
  public static function openGeneratedScene(session:ProjectDocumentSession,
      data:Array<SceneObjectData>,
      ?options:GeneratedSceneOptions):Void
    ProjectSceneInstaller.openGeneratedScene(session, data, options);

  public static function openProjectDocument(session:ProjectDocumentSession,
      absolute:String,
      root:JsonObject, project:ProjectSceneRecord, materials:Array<MaterialDef>,
      ?snapshot:ProjectManifestSnapshot):Void
    ProjectSceneInstaller.openProjectDocument(session, absolute, root, project, materials, snapshot);

  public static function save(session:ProjectDocumentSession, ?file:String):Void {
    final destination = file ?? session.path;
    if (destination == null) throw "Choose a filename for this scene";
    final absolute = ScenePaths.checked(destination);
    final part = session.scene.part;
    if (part != null) {
      if (!absolute.endsWith(".part.hxon")) throw "Save a part with the .part.hxon extension";
      if (part.recovering)
        throw Exception("Repair the unresolved references and apply the rebuilt part before saving");
      if (part.hasDraftChanges) throw Exception("Apply or cancel feature edits before saving");
      // A draft that changed nothing has nothing to lose.
      if (part.editingFeature) part.cancelFeature();
      writeDesign(session, absolute, part.current.source);
      session.setPath(absolute);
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
      // First, since the assembly can refer to ports that were added to its parts.
      if (blueprint.savePartEdits() is Err(reason)) throw Exception(reason);
      writeDesign(session, absolute, blueprint.source);
      blueprint.markSaved(absolute);
      session.setPath(absolute);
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
        throw Exception("Only linked assemblies can be saved to their original project path");
      final link = project.links.find(candidate -> project.location(candidate) == absolute);
      // Check the links being saved, so that a repointed link can replace a broken one.
      final revision = assembly.current.source.document;
      if (link == null) throw Exception("Assembly is no longer linked to the project");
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
        || absolute.endsWith(".project.hxon")) {
        throw "Choose a building .hxon file";
      }
      editing.submit();
      if (editing.draft != editing.accepted) throw editing.message;
      writeDesign(session, absolute, editing.accepted);
      session.setPath(absolute);
      session.document.markSaved();
      session.scene.markSaved();
      return;
    }
    final openSite = session.site;
    if (openSite != null) {
      if (!absolute.endsWith(".hxon") || absolute.endsWith(".part.hxon")
        || absolute.endsWith(".project.hxon")) {
        throw "Choose a site .hxon file";
      }
      writeDesign(session, absolute, openSite.source);
      session.setPath(absolute);
      session.document.markSaved();
      session.scene.markSaved();
      return;
    }
    if (absolute.endsWith(".hxon")) throw "A scene cannot overwrite an HXON document";
    final project = session.projectReference == null ? null : projectSaveData(session, absolute);
    AtomicWrite.text(absolute,
      SceneCodec.encode(session.scene,
      session.sensors, {
        script: session.scriptOwnership?.record(),
        project: project?.record,
        authoredObjects: project?.authored,
        customMaterials: session.customMaterials,
        recipeDocument: RecipeDocuments.encode(session.recipeDocument),
        robotMotions: session.robotMotions
      }));
    // Do not move the savepoint or change the document path until publication succeeds.
    session.setPath(absolute);
    session.document.markSaved();
    session.scene.markSaved();
    session.scriptOwnership?.markSaved();
  }

  /** A file behind the design that no longer holds the text last read or written here, or null. */
  public static function changedOnDisk(session:ProjectDocumentSession, skipped:Array<String>):Null<String>
    return DesignFiles.changedOnDisk(designFiles(session), skipped);

  /**
   * Explicitly writes the flattened resolved HXON document to `file` while refusing to overwrite
   * the active variant overlay, any layer beneath it, or any other variant overlay file on disk.
   */
  public static function saveAsResolved(session:ProjectDocumentSession, file:String):Void {
    final absolute = ScenePaths.checked(file);
    DesignFiles.checkResolvedDestination(session.variant, absolute);
    final part = session.scene.part;
    if (part != null) {
      if (!absolute.endsWith(".part.hxon")) throw "Save a part with the .part.hxon extension";
      if (part.recovering)
        throw Exception("Repair the unresolved references and apply the rebuilt part before saving");
      if (part.hasDraftChanges) throw Exception("Apply or cancel feature edits before saving");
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
        || absolute.endsWith(".project.hxon")) {
        throw "Choose a building .hxon file";
      }
      editing.submit();
      if (editing.draft != editing.accepted) throw editing.message;
      AtomicWrite.text(absolute, editing.accepted);
      return;
    }
    throw Exception("Save As Resolved applies only to HXON design documents");
  }

  /** The files behind the session's design, as `DesignFiles` checks them. */
  static function designFiles(session:ProjectDocumentSession):DesignFileState return {
    path: session.path,
    variant: session.variant,
    savedSource: session.savedSource,
    linkedAssembly: session.mechanical != null
  };

  static function writeDesign(session:ProjectDocumentSession, absolute:String, source:String):Void {
    final revised = DesignFiles.write(designFiles(session), absolute, source);
    if (revised == null) session.savedSource = source;
    else session.setVariant(revised);
  }

  public static function refreshRecipeScene(session:ProjectDocumentSession):Void {
    final recipe = session.recipeDocument;
    final reference = session.projectReference;
    if (recipe == null || reference == null) throw "This project has no editable recipe document";
    final saved = projectSaveData(session, session.path ?? reference + ".materia");
    ProjectSceneInstaller.refreshRecipeScene(session, reference, RecipeDocuments.encode(recipe), saved);
  }

  public static function projectSaveData(session:ProjectDocumentSession,
      destination:String):ProjectSaveData {
    final baseline = session.projectBaseline;
    final reference = session.projectReference;
    if (baseline == null || reference == null) throw "Generated project has no source baseline";
    final deltas = ProjectDeltas.between(baseline, session.scene.recordsForSave(), session.assemblyOccurrenceIds,
      session.staleProjectRecord);
    final savedAssemblyState = (session.projectAssemblyDefinition == null
      || session.assemblyRuntime == null)
      ? null : AssemblyDefinitionCodec.encodeState(session.projectAssemblyDefinition,
      session.initialAssemblyState ?? session.assemblyRuntime.record());
    final record:ProjectSceneRecord = {
      version: 2,
      reference: ProjectDeltas.relativeReference(destination, reference),
      variantId: session.projectVariant,
      overrides: deltas.overrides,
      removed: deltas.removed,
      instances: deltas.instances,
      assemblyState: savedAssemblyState,
      presentation: session.authoredPresentation == null
        ? null : PresentationEdits.encode(session.authoredPresentation),
      assemblyDependentJoints: ProjectAssemblyController.savedDependentJoints(session)
    };
    return {record: record, authored: deltas.authored};
  }
}
