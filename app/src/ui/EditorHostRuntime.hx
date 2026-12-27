package app.ui;

import app.Main.ReferenceEditorApp;
import app.core.project.SceneFileDialogs;
import app.core.ui.EditorToolbarLayout;
import app.project.ExampleLoadController;
import app.simulation.SimulationSessionController;
import cadkit.CadKitError;
import cadkit.parametric.ParametricError;
import cadkit.parametric.RecomputeError;
import haxeon.platform.app.PlatformClock;
import haxeon.ui.LayoutFrame;
import haxeon.ui.Rect;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import machinekit.component.ComponentRegistry;
import robotkit.world.RobotWorld;

/** Optional startup parameters for `ReferenceEditorApp`. */
typedef EditorAppOptions = {
  ?world:RobotWorld,
  ?hostContext:UiHostContext,
  ?setupScript:String,
  ?projectPath:String,
  ?recordPath:String,
  ?demo:Bool,
  ?files:SceneFileDialogs,
  ?projectVariant:String,
  ?recipeRegistry:ComponentRegistry
}

/** Frame submit/tick loop, viewport/edit helpers, script reload, and disposal for `ReferenceEditorApp`. */
internal class EditorHostRuntime {
  public static function submit(app:ReferenceEditorApp, frame:LayoutFrame):RenderNode {
    EditorSessionManager.syncScopes(app);
    app.perspectiveViewport?.advanceCamera();
    app.updatePresentation(frame.deltaSeconds);
    final selectionKey = app.scene.treeSelectionKey();
    app.activeDomain()?.onSelectionChanged(app.session, selectionKey);
    if (selectionKey != app.lastRecordedSelection) {
      app.lastRecordedSelection = selectionKey;
      EditorSessionManager.recordSemantic(app, "selection", {id: selectionKey});
    }
    app.console.clearFailureIfSelectionChanged(selectionKey);
    final saveError = app.workspaceSaves.takeError();
    if (saveError != null) app.log("Workspace save failed: " + saveError);
    app.viewportWidth = frame.width;
    app.viewportHeight = frame.height;
    app.toolbarDensity = EditorToolbarLayout.forWidth(app.toolbarDensity, frame.width);
    updateReadOnlyRobots(app);
    app.refinementFrameSubmitted = true;
    return app.ui.submit(app.root, frame);
  }

  public static function tick(app:ReferenceEditorApp):Void {
    EditorSessionManager.pollExternalHxonChanges(app);
    app.activeDomain()?.tick(app.session, app.perspectiveViewport, app.invalidateView);
    SimulationSessionController.pollStop(app);
    SimulationSessionController.pollBuild(app);
    app.projectVariants.tick();
    final part = app.scene.part;
    final draft = part?.featureDraft;
    if (part != null && draft != null && draft.pending) {
      if (draft.ready(PlatformClock.now())) {
        part.previewFeature();
        app.invalidateView();
      } else {
        app.hostContext?.requestFrame();
      }
    }
    ExampleLoadController.poll(app);
    SimulationSessionController.pollRuntime(app);
    if (!app.refinementFrameSubmitted) return;
    app.refinementFrameSubmitted = false;
    final before = app.scene.visualRevision;
    final needsFrame = app.scene.advanceCadMeshRefinement();
    if ((needsFrame || app.scene.visualRevision != before) && app.hostContext != null) app.hostContext.requestFrame();
  }

  public static function dispose(app:ReferenceEditorApp):Void {
    app.hxonWatcher.dispose();
    app.settingsPanel?.dispose();
    ExampleLoadController.abandonStartJob(app);
    app.simState.dispose(app.log);
    app.tabs.cancelAllVariants();
    app.projectUiExtension?.dispose();
    final saveError = app.workspaceSaves.close();
    if (saveError != null) app.log("Workspace save failed: " + saveError);
    app.simulation.dispose();
    app.world.close();
    app.files?.dispose();
    app.perspectiveViewport?.dispose();
    app.session.workbenches().disposeWorkbenches(app);
    app.extensions.dispose();
    app.characterPreview?.dispose();
    app.tabs.disposeAllSessions();
    app.ui.dispose();
  }

  public static function runSceneEdit(app:ReferenceEditorApp, label:String, action:() -> Bool):Void {
    // Cleared first, so that a refusal reported during the action stays in the status bar.
    app.console.clearFailure();
    try {
      action();
    } catch (error:ParametricError) {
      app.reportFailure(label + ": " + error.message);
    } catch (error:RecomputeError) {
      app.reportFailure(label + ": " + error.toString());
    } catch (error:CadKitError) {
      app.reportFailure(label + ": " + error.toString());
    } catch (error:Exception) {
      app.reportFailure(label + ": " + '$error');
    }
  }

  public static function reloadScript(app:ReferenceEditorApp):Void {
    try {
      final result = app.session.reloadScript();
      app.simulation.setBackend(result.backend);
      app.simulation.setTimestep(result.timestep);
      app.documentChanged();
      app.log("Script reloaded; Apply/Rebuild restarts simulation");
    } catch (error:Exception) app.log("Script reload rejected; active simulation unchanged: " + '$error');
  }

  public static function refreshScriptMaterialization(app:ReferenceEditorApp, message:String):Void {
    try {
      final result = app.session.refreshScriptOverrides();
      app.simulation.setBackend(result.backend);
      app.simulation.setTimestep(result.timestep);
      app.documentChanged();
      app.log(message + "; Apply/Rebuild restarts simulation");
    } catch (error:Exception) app.reportFailure("Script override rejected: " + '$error');
  }

  public static function extrusionDocumentLock(app:ReferenceEditorApp):Null<String> {
    if (app.scene.part != null) return "This document is a single part. Extrusions can be added to scene documents.";
    if (app.session.scriptOwnership != null) {
      return "A script generates this scene, so parts cannot be added by hand. Extrusions can be added to scene documents.";
    }
    return app.activeDomain()?.genericObjectEditLockReason(app.session);
  }

  public static function extrusionPendingReason(app:ReferenceEditorApp):Null<String> {
    if (!app.documents.blocked()) return null;
    final busy = app.documents.busy;
    return busy != null && busy() ? "Wait for the project to finish loading." : "Answer the open dialog first.";
  }

  public static function canLeavePlanTool(app:ReferenceEditorApp):Bool {
    if (app.overlayOpen() || app.perspectiveViewport?.dragging() == true) return false;
    if (app.ui.focus.focusedNode()?.semantics?.role == AccessibilityRole.TextField) return false;
    return app.activeDomain()?.canHandleEscape(app.session) == true;
  }

  public static function menuTriggerBounds(app:ReferenceEditorApp, event:UiEvent):Rect {
    final root = app.ui.root;
    final node = root == null || event.currentTarget == null ? null : root.find(event.currentTarget);
    final resolved = node?.resolved;
    return resolved == null ? Rect(event.x, event.y, 0.0, 0.0) : resolved.clippedViewportBounds();
  }

  public static function gridSpacingLabel(app:ReferenceEditorApp):String {
    final tenths = Math.round(app.gridSpacing * 10.0);
    return '${(tenths / 10).toInt()}' + "." + '${tenths % 10}';
  }

  public static function setAntialiasing(app:ReferenceEditorApp, samples:Int, remember:Bool):Void {
    if (samples < 1) throw "Anti-aliasing needs at least one sample per pixel";
    app.setAntialiasingValue(samples);
    if (remember) app.preferences.setAntialiasing(samples);
    app.perspectiveViewport?.setSampleCount(samples);
    app.invalidateView();
  }

  public static function updateReadOnlyRobots(app:ReferenceEditorApp):Void {
    final simulatedIds = app.simulation.simulatedRobotIds();
    app.sensors.setReadOnlyRobots([for (id in app.world.robotIds()) if (!simulatedIds.contains(id)) id]);
  }
}
