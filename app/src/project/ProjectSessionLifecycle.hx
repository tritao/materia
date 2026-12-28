package app.project;

import app.core.project.SceneFileDialogs;
import app.core.workbench.Workbench.WorkbenchContext;
import app.persistence.DesignProject;
import app.persistence.ProjectFamilies;
import app.project.ScriptOwnership.ScriptMaterialization;
import app.scene.EditorScene;
import bimkit.ui.BimDocumentOpeners;
import cadkit.ui.HxonPartProject;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import machinekit.recipe.ui.RecipeHostSurface.RecipeProjectFamilies;
import machinekit.recipe.ui.RecipeProject;
import machinekit.recipe.ui.RecipeScene.RecipeSceneData;
import machinekit.ui.ExtrusionFrameEditing;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactSheet;
import projectkit.authoring.ProjectFiles.LinkedDocument;
import simkit.blueprint.ui.BlueprintAssemblyController;
import simkit.blueprint.ui.FamilyDraft;
import simkit.blueprint.ui.FamilyDraft.FamilyPublishHost;
import simkit.blueprint.ui.FamilyDraft.PublishedFamilyInfo;
import simkit.ui.SensorConfiguration;
import std.fs.Path;

/** Generated simulation payloads installed onto a `ProjectDocumentSession`. */
typedef GeneratedSimulationData = {
  ?physical:AssemblyPhysicalData,
  ?motions:Array<RobotMotionTrack>,
  ?mobile:SceneArtifactMobileBase,
  ?work:Array<SceneArtifactMission>,
  ?tools:Array<SceneArtifactRobotTool>,
  ?sensors:Array<SceneArtifactRobotSensor>,
  ?machine:SceneArtifactMachineMotion,
  ?cellControllers:Array<SceneArtifactCellController>,
  ?cellSignals:Array<SceneArtifactCellSignal>,
  ?sheetStocks:Array<SceneArtifactSheet>
}

/** Replacement payload for installing a new document, scene, sensors, and optional script ownership. */
typedef SessionReplacement = {
  final scene:EditorScene;
  final sensors:SensorConfiguration;
  final file:Null<String>;
  final ownership:Null<ScriptOwnership>;
  final document:EditorDocument;
  final preserveRuntime:Bool;
}

/** Document creation, replacement, script reload, stale-edit, and disposal lifecycle for `ProjectDocumentSession`. */
internal class ProjectSessionLifecycle {
  public static function discardStaleEdits(session:ProjectDocumentSession):Bool {
    if (session.staleProjectEdits.length == 0) return false;
    final old = session.staleProjectEdits.copy();
    final oldRecord = session.staleProjectRecord;
    return session.document.apply(EditOperation("Discard stale project edits", () -> {
      session.staleProjectEdits = [];
      session.staleProjectRecord = null;
    }, () -> {
      session.staleProjectEdits = old;
      session.staleProjectRecord = oldRecord;
    }));
  }

  public static function familyDraft(session:ProjectDocumentSession):Null<FamilyDraft> {
    final project = session.designProject;
    final part = session.scene.part?.current?.partDocument;
    if (!session.allowsProjectFamilies() || project == null || part == null) return null;
    final link = project.links.find(item -> item.kind == Part && project.location(item) == session.path);
    if (link == null) return null;
    if (session.publication == null || !session.publication.matches(project.path, link.id, part.source)) {
      session.publication = FamilyDraft(ProjectFamilyPublishHost(session, project, link.id, link.family), link.id,
        part);
    }
    return session.publication;
  }

  public static function generatedName(session:ProjectDocumentSession, id:String):Null<String> {
    final baseline = session.projectBaseline;
    if (baseline != null) {
      for (record in baseline) {
        if (record.id == id) return record.label;
      }
    }
    return null;
  }

  public static function resetName(session:ProjectDocumentSession, id:String):Bool {
    final name = generatedName(session, id);
    if (name == null || session.scene.object(id) == null) return false;
    // Saving omits this override; rebuilding can then supply a new source name.
    session.scene.setName(id, name);
    return true;
  }

  public static function newDocument(session:ProjectDocumentSession):Void {
    final nextDocument = ProjectDocumentSession.createDocument();
    session.replace(EditorScene(session.demoContent ? null : [], nextDocument, plugins: session.plugins,
      objectKinds: session.objectKinds),
      SensorConfiguration(null, nextDocument),
      null,
      null,
      nextDocument);
  }

  public static function newPart(session:ProjectDocumentSession):Void {
    session.openPart(null, HxonPartProject.EMPTY_SOURCE);
    session.scene.part?.beginProfile("XY");
  }

  public static function newBuilding(session:ProjectDocumentSession, name:String):Void {
    BimDocumentOpeners.openBuilding(session, null, BimDocumentOpeners.buildingTemplate(name));
    // A new building starts with the basic tools; the ribbon's All tools button shows the rest.
    final created = session.architecture;
    if (created != null) created.simpleMode = true;
  }

  public static function workbenchContext(session:ProjectDocumentSession,
      ?files:SceneFileDialogs):WorkbenchContext {
    final editing = session.architecture;
    if (editing != null) return editing.workbenchContext(files);
    return WorkbenchContext(if (session.mechanical != null || session.blueprintAssembly != null) Assembly
      else if (session.scene.hasActiveSketchEdit()) Sketch else Cad, session.scene, null, files);
  }

  public static function reloadScript(session:ProjectDocumentSession):ScriptMaterialization {
    final ownership = session.scriptOwnership;
    if (ownership == null) throw "This document is not script-owned";
    final materialized = ownership.reload();
    session.replace(materialized.scene, materialized.sensors, session.path, ownership, session.document, true);
    return materialized;
  }

  public static function refreshScriptOverrides(session:ProjectDocumentSession):ScriptMaterialization {
    final ownership = session.scriptOwnership;
    if (ownership == null) throw "This document is not script-owned";
    final materialized = ownership.materialize();
    try session.scene.reconcileRecords(materialized.scene.records()) catch (error:Exception) {
      materialized.scene.dispose();
      materialized.sensors.dispose();
      throw error;
    }
    materialized.scene.dispose();
    final previousSensors = session.sensors;
    session.setSensors(materialized.sensors);
    previousSensors.dispose();
    return {
      scene: session.scene,
      sensors: session.sensors,
      backend: materialized.backend,
      timestep: materialized.timestep
    };
  }

  public static function label(session:ProjectDocumentSession):String {
    final name = session.path == null ? "Untitled" : Path.of(session.path).name();
    return name + (isDirty(session) ? " *" : "");
  }

  public static function isDirty(session:ProjectDocumentSession):Bool {
    final arch = session.architecture;
    final bp = session.blueprintAssembly;
    return session.document.isDirty || session.scene.hasUnsavedSketchDraftChanges()
      || (arch != null && arch.draft != arch.accepted)
      || (bp != null && bp.isDirty);
  }

  public static function replace(session:ProjectDocumentSession, replacement:SessionReplacement):Void {
    final next = replacement.scene;
    final nextSensors = replacement.sensors;
    final nextOwnership = replacement.ownership;
    final nextDocument = replacement.document;
    if (next == null || nextSensors == null || nextDocument == null || next.document != nextDocument
      || nextSensors.document != nextDocument || (nextOwnership != null && nextOwnership.document != nextDocument)) {
      next?.dispose();
      nextSensors?.dispose();
      if (nextOwnership != null && nextOwnership != session.scriptOwnership) nextOwnership.dispose();
      throw "Project state must share its owning EditorDocument";
    }
    try {
      final beforeReplace = session.beforeReplace;
      if (!replacement.preserveRuntime && beforeReplace != null) beforeReplace();
    } catch (failure:Exception) {
      next.dispose();
      nextSensors.dispose();
      if (nextOwnership != null && nextOwnership != session.scriptOwnership) nextOwnership.dispose();
      throw failure;
    }
    session.fileWatcher?.stop();
    session.invalidateInterference();
    final previous = session.scene;
    final previousSensors = session.sensors;
    final previousOwnership = session.scriptOwnership;
    final previousRecipe = session.recipeDocument;
    ExtrusionFrameEditing.releaseFrameRecipes(session.retainedFrameRecipes, previousRecipe);
    session.resetDocumentFields(replacement);
    session.extensions.clear();
    resetBlueprintResources(session);
    previous.part?.close();
    previous.dispose();
    previousSensors.dispose();
    if (previousOwnership != null && previousOwnership != nextOwnership) previousOwnership.dispose();
    ExtrusionFrameEditing.forgetAndCloseRecipe(previousRecipe);
  }

  /** Shows `project` in a new scene, which replaces the open document. */
  public static function installRecipe(session:ProjectDocumentSession, project:RecipeProject, shown:RecipeSceneData,
      file:Null<String>, background:Bool):EditorScene {
    final document = project.document;
    final next = EditorScene(shown.records, document, null, shown.meshes, viewOnly: true, plugins: session.plugins,
      objectKinds: session.objectKinds);
    final sensors = try {
      next.prepareCadDetails();
      SensorConfiguration(null, document);
    } catch (error:Exception) {
      next.dispose();
      throw error;
    }
    session.replace(next, sensors, file, null, document, background);
    session.setMechanical(project);
    return next;
  }

  /** Replacing the document forgets its project and saved text, so set them again from the saved `item`. */
  public static function reopenRecipe(session:ProjectDocumentSession, item:LinkedDocument, open:() -> Void):Void {
    final project = session.designProject;
    open();
    session.setVariant(item.variant);
    session.savedSource = item.variant == null ? item.document.source : null;
    session.setDesignProject(project);
  }

  public static function dispose(session:ProjectDocumentSession):Void {
    final activeWatcher = session.fileWatcher;
    session.fileWatcher = null;
    activeWatcher?.dispose();
    session.extensions.dispose();
    session.setAttachedRecords([]);
    session.scene.part?.close();
    resetBlueprintResources(session);
    session.sharedBlueprintCache.dispose();
    ExtrusionFrameEditing.releaseFrameRecipes(session.retainedFrameRecipes, session.recipeDocument);
    session.scene.dispose();
    session.sensors.dispose();
    session.scriptOwnership?.dispose();
    ExtrusionFrameEditing.forgetAndCloseRecipe(session.recipeDocument);
  }

  public static function resetBlueprintResources(session:ProjectDocumentSession):Void {
    BlueprintAssemblyController.clearResources(session);
  }
}

private class ProjectFamilyPublishHost implements FamilyPublishHost {
  public function new(final owner:ProjectDocumentSession, final project:DesignProject, final linkId:String,
      final legacy:Null<projectkit.authoring.ProjectModel.ProjectFamily>) {}

  public function matches(projectKey:String, otherLinkId:String, _source:String):Bool
    return project.path == projectKey && linkId == otherLinkId
      && owner.scene.part?.current?.partDocument?.source == _source;

  public function isCurrent(draft:FamilyDraft):Bool return owner.familyDraft() == draft;
  public function isDirty():Bool return owner.isDirty();
  public function diskSource():String return project.read(linkId).item.document.source;

  public function resolveFamily(source:String, ?useLegacy:Bool):Result<Null<PublishedFamilyInfo>, String> {
    final resolved = try ProjectFamilies.resolveFamily(source, useLegacy == true ? legacy : null);
    if (resolved == null) return Ok(null);
    return Ok({base: resolved.base, inputs: resolved.inputs});
  }

  public function bindFamily(nextSource:String, info:PublishedFamilyInfo):Result<String, String> {
    final resolved = switch ProjectFamilies.resolveFamily(nextSource) {
      case Ok(family) if (family != null): family;
      case Ok(_): return Err("No published family interface found in part");
      case Err(reason): return Err(reason);
    };
    _ = info;
    return RecipeProjectFamilies.bind(project.path, linkId, nextSource, resolved).map(type -> type.id);
  }

  public function applyAndSave(nextSource:String):Void {
    final part = owner.scene.part ?? throw Exception("No open part");
    final changed = switch part.applySource("Update part interface", nextSource) {
      case Ok(didChange): didChange;
      case Err(reason): throw Exception(reason);
    };
    if (changed) {
      try {
        owner.save();
      } catch (saveFailure:Exception) {
        if (owner.document.canUndo) _ = owner.document.undo();
        throw saveFailure;
      }
    }
  }
}
