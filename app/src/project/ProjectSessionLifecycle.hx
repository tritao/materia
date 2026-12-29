package app.project;

import materia.sim.blueprint.ui.FamilyDraft.FamilyDraftSlot;
import materia.sim.blueprint.ui.BlueprintScene;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.project.scene.ProjectSceneId;
import materia.bim.ui.ArchitectureSession;
import app.core.workbench.WorkbenchRegistry;
import app.core.project.SceneFileDialogs;
import app.core.workbench.Workbench.WorkbenchContext;
import app.persistence.DesignProject;
import app.persistence.ProjectFamilies;
import app.project.ScriptOwnership.ScriptMaterialization;
import app.scene.EditorScene;
import materia.bim.ui.BimDocumentOpeners;
import materia.cad.ui.HxonPartProject;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import materia.project.authoring.ProjectReader;
import materia.project.authoring.PurePartComponent;
import materia.sim.blueprint.ui.FamilyDraft;
import materia.sim.blueprint.ui.FamilyDraft.FamilyPublishHost;
import materia.sim.blueprint.ui.FamilyDraft.PublishedFamilyInfo;
import materia.sim.ui.SensorConfiguration;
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
  ?artifactExtensions:Array<SceneArtifactExtension>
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
    final part = session.scene.cad.part?.current?.partDocument;
    if (project == null || part == null) return null;
    final link = project.links.find(item -> item.kind == Part && project.location(item) == session.path);
    if (link == null) return null;
    final slot = session.extensions.getOrCreate(FamilyDraft.DOC_KEY, () -> FamilyDraftSlot());
    var draft = slot.draft;
    if (draft == null || !draft.matches(project.path, link.id, part.source)) {
      draft = FamilyDraft(ProjectFamilyPublishHost(session, project, link.id, link.family), link.id, part);
      slot.draft = draft;
    }
    return draft;
  }

  @:borrowed public static function documentOwner(session:ProjectDocumentSession):Null<ArchitectureSession>
    return session.extensions.get(ArchitectureSession.DOC_KEY);

  public static function workbenches(session:ProjectDocumentSession,
      standard:WorkbenchRegistry):WorkbenchRegistry
    return session.extensions.get(ArchitectureSession.DOC_KEY)?.workbenches ?? standard;

  public static function assemblySceneId(session:ProjectDocumentSession, occurrenceId:String):String
    return session.extensions.has(BlueprintAssemblySession.DOC_KEY) ? BlueprintScene.objectId(occurrenceId)
      : ProjectSceneId.of(occurrenceId);

  public static function assemblyOccurrenceId(session:ProjectDocumentSession, sceneId:String):Null<String> {
    if (session.extensions.has(BlueprintAssemblySession.DOC_KEY)) {
      return sceneId.startsWith(BlueprintScene.OBJECT_PREFIX)
        ? sceneId.removePrefix(BlueprintScene.OBJECT_PREFIX) : null;
    }
    return ProjectSceneId.occurrence(sceneId);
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
    replace(session, {
      scene: EditorScene(session.demoContent ? null : [], nextDocument, plugins: session.plugins,
        objectKinds: session.objectKinds),
      sensors: SensorConfiguration(null, nextDocument),
      file: null,
      ownership: null,
      document: nextDocument,
      preserveRuntime: false
    });
  }

  public static function newPart(session:ProjectDocumentSession):Void {
    session.openPart(null, HxonPartProject.EMPTY_SOURCE);
    session.scene.cad.part?.beginProfile("XY");
  }

  public static function newBuilding(session:ProjectDocumentSession, name:String):Void {
    BimDocumentOpeners.openBuilding(session.surfaces.bim, null, BimDocumentOpeners.buildingTemplate(name));
    // A new building starts with the basic tools; the ribbon's All tools button shows the rest.
    final created = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (created != null) created.simpleMode = true;
  }

  public static function workbenchContext(session:ProjectDocumentSession,
      ?files:SceneFileDialogs):WorkbenchContext {
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing != null) return editing.workbenchContext(files);
    return WorkbenchContext(if (session.extensions.has(BlueprintAssemblySession.DOC_KEY)) Assembly
      else if (session.scene.cad.hasActiveSketchEdit()) Sketch else Cad, session.scene, null, files);
  }

  public static function reloadScript(session:ProjectDocumentSession):ScriptMaterialization {
    final ownership = session.scriptOwnership;
    if (ownership == null) throw "This document is not script-owned";
    final materialized = ownership.reload();
    replace(session, {
      scene: materialized.scene,
      sensors: materialized.sensors,
      file: session.path,
      ownership: ownership,
      document: session.document,
      preserveRuntime: true
    });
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
    // Replacing the slot disposes the previous sensors.
    session.extensions.set(SensorConfiguration.DOC_KEY, materialized.sensors);
    return {
      scene: session.scene,
      sensors: materialized.sensors,
      backend: materialized.backend,
      timestep: materialized.timestep
    };
  }

  public static function label(session:ProjectDocumentSession):String {
    final name = session.path == null ? "Untitled" : Path.of(session.path).name();
    return name + (isDirty(session) ? " *" : "");
  }

  public static function isDirty(session:ProjectDocumentSession):Bool {
    final arch = session.extensions.get(ArchitectureSession.DOC_KEY);
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    return session.document.isDirty || session.scene.cad.hasUnsavedSketchDraftChanges()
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
    final previous = session.scene;
    final previousOwnership = session.scriptOwnership;
    final previousRecipe = session.recipeDocument;
    // Before the fields reset: disposing the retained frame recipes spares the one still open.
    session.extensions.clear();
    session.resetDocumentFields(replacement);
    session.surfaces.register(nextSensors);
    previous.cad.part?.close();
    previous.dispose();
    if (previousOwnership != null && previousOwnership != nextOwnership) previousOwnership.dispose();
    session.surfaces.closeRecipe(previousRecipe);
  }
}

private class ProjectFamilyPublishHost implements FamilyPublishHost {
  public function new(final owner:ProjectDocumentSession, final project:DesignProject, final linkId:String,
      final legacy:Null<materia.project.authoring.ProjectModel.ProjectFamily>) {}

  public function matches(projectKey:String, otherLinkId:String, _source:String):Bool
    return project.path == projectKey && linkId == otherLinkId
      && owner.scene.cad.part?.current?.partDocument?.source == _source;

  public function isCurrent(draft:FamilyDraft):Bool return ProjectSessionLifecycle.familyDraft(owner) == draft;
  public function isDirty():Bool return owner.isDirty();
  public function diskSource():String return project.read(linkId).item.document.source;

  public function resolveFamily(source:String, ?useLegacy:Bool):Result<Null<PublishedFamilyInfo>, String> {
    final resolved = try ProjectFamilies.resolveFamily(source, useLegacy == true ? legacy : null);
    if (resolved == null) return Ok(null);
    return Ok({base: resolved.base, inputs: resolved.inputs});
  }

  public function bindFamily(nextSource:String, info:PublishedFamilyInfo):Result<String, String> {
    _ = info;
    final published = try ProjectFamilies.resolveFamily(nextSource);
    if (published == null) return Err("No published family interface found in part");
    return PurePartComponent.describe(ProjectReader.PROJECT_PART + linkId, nextSource).map(part -> part.id);
  }

  public function applyAndSave(nextSource:String):Void {
    final part = owner.scene.cad.part ?? throw Exception("No open part");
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
