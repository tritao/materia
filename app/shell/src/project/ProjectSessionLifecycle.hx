package app.project;

import app.core.project.SceneFileDialogs;
import app.core.project.ScriptedDocument;
import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchRegistry;
import app.project.ScriptedScenes.ScriptMaterialization;
import app.scene.EditorScene;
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
import materia.project.scene.ProjectSceneId;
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
  final sensors:DocumentBoundState;
  final file:Null<String>;
  final ownership:Null<ScriptedDocument>;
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

  @:borrowed public static function documentOwner(session:ProjectDocumentSession):Null<WorkbenchDocumentOwner>
    return session.openDocument()?.owner();

  public static function workbenches(session:ProjectDocumentSession,
      standard:WorkbenchRegistry):WorkbenchRegistry return session.openDocument()?.workbenches() ?? standard;

  public static function assemblySceneId(session:ProjectDocumentSession, occurrenceId:String):String
    return session.openDocument()?.assemblySceneId(occurrenceId) ?? ProjectSceneId.of(occurrenceId);

  public static function assemblyOccurrenceId(session:ProjectDocumentSession, sceneId:String):Null<String> {
    final open = session.openDocument();
    // A null answer means the ID is outside the document's assembly, so it has no fallback.
    return open == null ? ProjectSceneId.occurrence(sceneId) : open.assemblyOccurrenceId(sceneId);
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
      sensors: session.surfaces.createDocumentState(nextDocument),
      file: null,
      ownership: null,
      document: nextDocument,
      preserveRuntime: false
    });
  }

  public static function newPart(session:ProjectDocumentSession):Void {
    session.openPart(null, session.lifecycle.documentTemplate("part"));
    session.lifecycle.documentCreated(session, "part");
  }

  public static function newBuilding(session:ProjectDocumentSession, name:String):Void {
    session.openDesign(null, session.lifecycle.documentTemplate("building", name));
    session.lifecycle.documentCreated(session, "building");
  }

  public static function workbenchContext(session:ProjectDocumentSession,
      ?files:SceneFileDialogs):WorkbenchContext {
    return session.openDocument()?.workbenchContext(files)
      ?? WorkbenchContext(if (SceneModelingSurfaces.existing(session.scene)?.hasActiveSketchEdit() == true) Sketch
      else Cad,
      session.scene, null, files);
  }

  public static function reloadScript(session:ProjectDocumentSession):ScriptMaterialization {
    final ownership = session.scriptOwnership;
    if (ownership == null) throw "This document is not script-owned";
    final materialized = ScriptedScenes.reload(ownership, session.plugins, session.objectKinds);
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
    final materialized = ScriptedScenes.materialize(ownership, session.plugins, session.objectKinds);
    try session.scene.reconcileRecords(materialized.scene.records()) catch (error:Exception) {
      materialized.scene.dispose();
      materialized.sensors.dispose();
      throw error;
    }
    materialized.scene.dispose();
    // Replacing the slot disposes the previous sensors.
    materialized.sensors.bind(session);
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

  public static function isDirty(session:ProjectDocumentSession):Bool
    return session.document.isDirty
      || SceneModelingSurfaces.existing(session.scene)?.hasUnsavedSketchDraftChanges() == true
      || session.openDocument()?.hasUnsavedChanges() == true;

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
    final previousRecipe = session.recipe;
    // Before the fields reset: disposing the retained frame recipes spares the one still open.
    session.extensions.clear();
    session.resetDocumentFields(replacement);
    nextSensors.bind(session);
    session.plugins.notifySessionInit(session);
    SceneModelingSurfaces.existing(previous)?.partDocument()?.close();
    previous.dispose();
    if (previousOwnership != null && previousOwnership != nextOwnership) previousOwnership.dispose();
    previousRecipe?.close();
  }
}
