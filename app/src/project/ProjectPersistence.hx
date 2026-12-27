package app.project;

import app.project.ProjectSceneRecord.ProjectFieldOverride;
import app.project.ProjectSceneRecord.ProjectSceneInstance;
import app.recipe.GeneratedAssemblyScene;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.project.Appearance.Appearances;
import materia.project.AtomicWrite;
import materia.project.FileAccess;
import materia.project.JsonText;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materialkit.MaterialDef;
import nativekit.scene.GeometryData;
import processkit.session.PrintedPatternTextures.PatternTexture;
import processkit.session.RobotMotionTrack;
import projectkit.presentation.PresentationEdits;
import projectkit.scene.SceneObjectData;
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
 * `ProjectDocumentSession`. Delegates generated project loading and delta materialization to
 * `ProjectMaterializer`.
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
          recipeDocument: ProjectDocumentSession.encodeRecipe(session.recipeDocument),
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
          final revision = switch std.document.Document.parse(content) {
            case Ok(document): document;
            case Err(problem): throw Exception('Could not parse unsaved assembly revision: ${problem.describe(content)}');
          };
          if (BlueprintAssemblySession.isBlueprintAssemblyDocument(revision)) {
            session.openBlueprintAssembly(oldPath, content, owner);
          } else {
            final item = owner.read(link.id, revision).item;
            session.openMechanical(oldPath, revision, item.parts, owner:);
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
    ProjectMaterializer.openGeneratedProject(session, generated, manifestPath);

  /** Open generated geometry while retaining its source manifest. */
  public static function openGeneratedScene(session:ProjectDocumentSession,
      data:Array<SceneObjectData>,
      ?options:GeneratedSceneOptions):Void
    ProjectMaterializer.openGeneratedScene(session, data, options);

  public static function openProjectDocument(session:ProjectDocumentSession,
      absolute:String,
      root:JsonObject, project:ProjectSceneRecord, materials:Array<MaterialDef>,
      ?snapshot:ProjectManifestSnapshot):Void
    ProjectMaterializer.openProjectDocument(session, absolute, root, project, materials, snapshot);

  public static function save(session:ProjectDocumentSession, ?file:String):Void {
    final destination = file ?? session.path;
    if (destination == null) throw "Choose a filename for this scene";
    final absolute = ProjectDocumentSession.checkedPath(destination);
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
        recipeDocument: ProjectDocumentSession.encodeRecipe(session.recipeDocument),
        robotMotions: session.robotMotions
      }));
    // Do not move the savepoint or change the document path until publication succeeds.
    session.setPath(absolute);
    session.document.markSaved();
    session.scene.markSaved();
    session.scriptOwnership?.markSaved();
  }

  /**
   * A file behind the design that no longer holds the text last read or written here, or null. Compares whole files,
   * since composing a variant can hide edits such as comments. The paths in `skipped` may differ.
   */
  public static function changedOnDisk(session:ProjectDocumentSession, skipped:Array<String>):Null<String> {
    final layers = session.variant;
    final file = session.path;
    final files:Array<{path:String, text:Null<String>}> = if (layers != null) [for (layer in layers.layers) {
      path: layer.path,
      text: layer.document.source
    }] else if (file == null) [] else [{
      path: file,
      text: session.savedSource
    }];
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
      if (layers != null) {
        for (layer in layers.layers) {
          if (layer.path != current && designLocation(layer.path) == destination)
            throw Exception("Choose a different file. This variant depends on " + layer.path);
        }
      }
    }
    final changed = changedOnDisk(session, skipped);
    if (changed == null) return;
    throw Exception('${std.fs.Path.of(changed).name()} was changed or deleted on disk. '
      + (if (changed != current) "This variant builds on it. Reopen the variant before saving."
      else if (session.mechanical != null) "Reopen the project before saving."
      else "Use Save As to keep this version, or reopen the file to load the changes."));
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
          throw Exception('Refusing to overwrite variant layer "${layer.fileName()}" with a flattened resolved '
            + "document. Choose a different filename.");
        }
      }
    }
    if (isVariantFileOnDisk(absolute)) {
      throw Exception('Refusing to overwrite variant overlay "${std.fs.Path.of(absolute).name()}" with a '
        + "flattened resolved document. Choose a different filename.");
    }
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

  /** Writes a design. An edited variant goes back into its own file, and the files it builds on stay as they are. */
  static function writeDesign(session:ProjectDocumentSession, absolute:String, source:String):Void {
    final layers = session.variant;
    if (layers == null) {
      if (isVariantFileOnDisk(absolute)) {
        throw Exception('Refusing to overwrite variant overlay "${std.fs.Path.of(absolute).name()}" with a '
          + "flattened document. Open the variant directly to edit it, or use Save As Resolved with a different filename.");
      }
      checkSavedFiles(session, absolute);
      AtomicWrite.text(absolute, source);
      session.savedSource = source;
      return;
    }
    final next = switch layers.at(absolute).andThen(copy -> copy.revise(source)) {
      case Ok(revised): revised;
      case Err(reason): throw Exception(reason);
    };
    final overlayText = next.active.document.source;
    switch DocumentVariant.sourcesOf(overlayText) {
      case Ok(found) if (found != null):
      default:
        throw Exception('Refusing to flatten variant overlay "${std.fs.Path.of(absolute).name()}". '
          + "Use Save As Resolved with a different filename to export a resolved copy.");
    }
    checkSavedFiles(session, absolute);
    AtomicWrite.text(absolute, overlayText);
    session.setVariant(next);
  }

  public static function refreshRecipeScene(session:ProjectDocumentSession):Void {
    final recipe = session.recipeDocument;
    final reference = session.projectReference;
    if (recipe == null || reference == null) throw "This project has no editable recipe document";
    final saved = projectSaveData(session, session.path ?? reference + ".materia");
    ProjectMaterializer.refreshRecipeScene(session, reference, ProjectDocumentSession.encodeRecipe(recipe), saved);
  }

  public static function projectSaveData(session:ProjectDocumentSession,
      destination:String):{
        record:ProjectSceneRecord,
        authored:Array<SceneObjectData>
      } {
    final baseline = session.projectBaseline, reference = session.projectReference;
    if (baseline == null || reference == null) throw "Generated project has no source baseline";
    final sources = Map<String, SceneObjectData>();
    for (item in baseline) sources.set(item.id, item);
    final present = Map<String, Bool>();
    final overrides:Array<ProjectFieldOverride> = [], instances:Array<ProjectSceneInstance> = [];
    final authored:Array<SceneObjectData> = [];
    for (item in session.scene.recordsForSave()) {
      final source = sources.get(item.id);
      if (source != null) {
        if (item.type != source.type || item.meshSnapshot
          != source.meshSnapshot) {
          throw 'Generated geometry for "${item.id}" must come from its project source';
        }
        present.set(item.id, true);
        addDeltas(overrides, item.id, item, source, !session.assemblyOccurrenceIds.exists(item.id));
      } else if (item.type == "cad-preview") {
        var origin:Null<SceneObjectData> = null;
        for (candidate in baseline) {
          if (candidate.meshSnapshot == item.meshSnapshot) {
            origin = candidate;
            break;
          }
        }
        if (origin == null) throw 'CAD preview "${item.id}" has no project source';
        final deltas:Array<ProjectFieldOverride> = [];
        addDeltas(deltas, item.id, item, origin, true);
        instances.push({sourceId: origin.id, id: item.id, overrides: deltas});
      } else {
        authored.push(item);
      }
    }
    final removed:Array<String> = [];
    for (item in baseline) {
      if (!present.exists(item.id)) removed.push(item.id);
    }
    final stale = session.staleProjectRecord;
    if (stale != null) {
      for (id in stale.removed) {
        if (!sources.exists(id)) removed.push(id);
      }
      for (edit in stale.overrides) {
        if (!sources.exists(edit.targetId)) overrides.push(edit);
      }
      for (instance in stale.instances) {
        if (!sources.exists(instance.sourceId)) instances.push(instance);
      }
    }
    final savedAssemblyState = (session.projectAssemblyDefinition == null
      || session.assemblyRuntime == null)
      ? null : AssemblyDefinitionCodec.encodeState(session.projectAssemblyDefinition,
      session.initialAssemblyState ?? session.assemblyRuntime.record());
    final suspended = session.suspendedAssembly;
    final record:ProjectSceneRecord = {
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
      assemblyMates: if (suspended != null) suspended.assemblyMates else if (session.assemblyMates.isEmpty()) null
        else session.assemblyMates.encode()
    };
    return {record: record, authored: authored};
  }

  static function sameEditableField(property:String, item:SceneObjectData, source:SceneObjectData):Bool {
    if (property == "rotation") return sameRotation(item.rotation, source.rotation);
    if (property == "hiddenBy") return app.editor.viewport.SceneVisibility.same(item.hiddenBy, source.hiddenBy);
    final a = readEditableField(item, property);
    final b = readEditableField(source, property);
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
    for (property in ProjectMaterializer.EDITABLE_FIELDS) {
      if (!includePose && (switch property {
        case "x" | "y" | "z" | "rotation": true;
        default: false;
      })) {
        continue;
      }
      final value = readEditableField(item, property);
      if (property == "materialId" && value == null) continue;
      if (sameEditableField(property, item, source)) continue;
      result.push({
        targetId: id,
        property: property,
        kind: if (property == "hiddenBy") "text-list" else if (property == "rotation") "vector" else if (value is Bool)
          "boolean" else if (value is String) "text" else "number",
        value: value
      });
    }
    if (Math.abs(item.red - source.red) >= 1e-6
      || Math.abs(item.green - source.green) >= 1e-6 || Math.abs(item.blue - source.blue) >= 1e-6) {
      result.push({
        targetId: id,
        property: "visual.baseColor",
        kind: "vector",
        value: [item.red, item.green, item.blue]
      });
    }
    final appearance = item.appearance ?? Appearances.neutral();
    final baselineAppearance = source.appearance ?? Appearances.neutral();
    if (appearance.finish != baselineAppearance.finish) {
      result.push({
        targetId: id,
        property: "visual.finish",
        kind: "text",
        value: appearance.finish
      });
    }
    if (Math.abs(appearance.metallic - baselineAppearance.metallic) >= 1e-6) {
      result.push({
        targetId: id,
        property: "visual.metallic",
        kind: "number",
        value: appearance.metallic
      });
    }
    if (Math.abs(appearance.roughness - baselineAppearance.roughness) >= 1e-6) {
      result.push({
        targetId: id,
        property: "visual.roughness",
        kind: "number",
        value: appearance.roughness
      });
    }
  }

  public static function materializeProject(baseline:Array<SceneObjectData>,
      project:ProjectSceneRecord,
      authored:Array<SceneObjectData>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>):Array<SceneObjectData>
    return ProjectMaterializer.materializeProject(baseline, project, authored, diagnostics, materials);

  public static function applyDeltas(source:SceneObjectData,
      id:String,
      edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>):SceneObjectData
    return ProjectMaterializer.applyDeltas(source, id, edits, diagnostics, materials);

  static function sameRotation(left:Null<Array<Float>>, right:Null<Array<Float>>):Bool {
    if (left == null || right == null) return left == right;
    if (left.length != 4 || right.length != 4) return false;
    for (index in 0...4) {
      if (Math.abs(left[index] - right[index]) >= 1e-6) return false;
    }
    return true;
  }

  static function relativeReference(destination:String, target:String):String {
    final folder = std.fs.Path.of(destination).parent()?.toString() ?? "";
    final from = materia.project.LaunchPaths.normalize(FileAccess.canonical(folder).toString()).split("/");
    final to = materia.project.LaunchPaths.normalize(target).split("/");
    if (from.length == 0 || to.length == 0 || from[0] != to[0]) return target;
    var index = 0;
    while (index < from.length && index < to.length && from[index] == to[index]) index++;
    final result:Array<String> = [];
    for (_ in index...from.length) result.push("..");
    for (part in to.slice(index)) result.push(part);
    return result.length == 0 ? "." : result.join("/");
  }
}
