package app.editor.commands;

import app.Main.ReferenceEditorApp;
import app.workbench.SimulationWorkbench;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** Shared document history and file commands. */
class EditorDocumentCommands {
  /** While a sketch is open, undo and redo step through its own history; the document's would drop the draft. */
  static function sketching(app:ReferenceEditorApp):Bool {
    final part = app.scene.part;
    return part?.editingSketch ?? app.scene.hasActiveSketchEdit();
  }

  /** Why the document's undo and redo are off although it may have history: a feature draft is open. */
  public static function historyBlock(app:ReferenceEditorApp):Null<String> {
    final part = app.scene.part;
    return part == null || part.featureDraft == null ? null
      : "Apply or Cancel " + (part.draftLabel() ?? "the open feature") + " first";
  }

  public static function install(app:ReferenceEditorApp):Void {
    app.commands.register(Command("editor.undo", "Undo", () -> {
      if (sketching(app)) {
        app.scene.sketchUndo();
        app.invalidateView();
        return;
      }
      final machinePanel = SimulationWorkbench.existingMachineControlPanel(app);
      if (machinePanel != null && machinePanel.dragging()) {
        machinePanel.cancelGesture();
        app.invalidateView();
        return;
      }
      app.runSceneEdit("Could not undo", () -> app.session.undo());
      app.project.TabSessionController.retryPendingRefresh(app);
      if (app.session.scriptOwnership != null) app.refreshScriptMaterialization("Override undone");
    }, Shortcut(UiKey.Z, UiModifier.Control), () -> !app.documents.blocked() && historyBlock(app) == null
      && (sketching(app) ? app.scene.sketchEditor()?.canUndo() == true
      : app.session.canUndo() || SimulationWorkbench.existingMachineControlPanel(app)?.dragging() == true)));
    app.commands.register(Command("editor.redo", "Redo", () -> {
      if (sketching(app)) {
        app.scene.sketchRedo();
        app.invalidateView();
        return;
      }
      SimulationWorkbench.existingMachineControlPanel(app)?.cancelGesture();
      app.runSceneEdit("Could not redo", () -> app.session.redo());
      app.project.TabSessionController.retryPendingRefresh(app);
      if (app.session.scriptOwnership != null) app.refreshScriptMaterialization("Override redone");
    }, Shortcut(UiKey.Z, UiModifier.Control | UiModifier.Shift),
      () -> !app.documents.blocked() && historyBlock(app) == null && (sketching(app)
      ? app.scene.sketchEditor()?.canRedo() == true : app.session.canRedo())));
    app.commands.register(Command("editor.new",
      "New",
      () -> app.project.TabSessionController.requestNewInTab(app),
      Shortcut(UiKey.N, UiModifier.Control),
      () -> !app.documents.blocked()));
    app.commands.register(Command("editor.new-part", "New part",
      () -> app.project.TabSessionController.requestNewPartInTab(app), null,
      () -> !app.documents.blocked()));
    app.commands.register(Command("editor.open",
      "Open",
      () -> app.project.TabSessionController.requestOpenInTab(app),
      Shortcut(UiKey.O, UiModifier.Control),
      () -> !app.documents.blocked()));
    #if wasm
    app.commands.register(Command("editor.open-folder", "Open folder", () -> MateriaWebFiles.materia_pick_folder(),
      null,
      () -> !app.documents.blocked()));
    #end
    app.commands.register(Command("editor.save",
      "Save",
      () -> app.documents.save(),
      Shortcut(UiKey.S, UiModifier.Control),
      () -> app.activeDomain()?.canSave(app.session) != false && !app.documents.blocked()));
    app.commands.register(Command("editor.save-as",
      "Save As",
      () -> app.documents.save(true),
      Shortcut(UiKey.S, UiModifier.Control | UiModifier.Shift),
      () -> app.activeDomain()?.canSaveAs(app.session) != false && !app.documents.blocked()));
    app.commands.register(Command("editor.discard-stale-edits", "Discard stale edits", () -> {
      if (app.session.discardStaleEdits()) {
        app.log("Discarded stale project edits");

      }
    }, null, () -> !app.documents.blocked() && app.session.staleEdits().length > 0));
  }
}
