package app.commands;

import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import app.EditorApp;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import materia.sim.ui.SimulationWorkbench;

/** Shared document history and file commands. */
class EditorDocumentCommands {
  /** While a sketch is open, undo and redo step through its own history; the document's would drop the draft. */
  static function sketching(app:EditorApp):Bool {
    final cad = SceneModelingSurfaces.existing(app.scene);
    final part = cad?.partDocument();
    return part?.editingSketch ?? (cad?.hasActiveSketchEdit() == true);
  }

  /** Why the document's undo and redo are off although it may have history: a feature draft is open. */
  public static function historyBlock(app:EditorApp):Null<String> {
    final part = SceneModelingSurfaces.existing(app.scene)?.partDocument();
    return part == null || !part.hasFeatureDraft() ? null
      : "Apply or Cancel " + (part.draftLabel() ?? "the open feature") + " first";
  }

  public static function install(app:EditorApp):Void {
    app.commands.register(Command("editor.undo", "Undo", () -> {
      if (sketching(app)) {
        _ = SceneModelingSurfaces.of(app.scene).sketchUndo();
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
      if (app.session.hasScriptOwnership()) app.refreshScriptMaterialization("Override undone");
    }, Shortcut(UiKey.Z, UiModifier.Control), () -> !app.documents.blocked() && historyBlock(app) == null
      && (sketching(app) ? SceneModelingSurfaces.existing(app.scene)?.canSketchUndo() == true
      : app.session.canUndo() || SimulationWorkbench.existingMachineControlPanel(app)?.dragging() == true)));
    app.commands.register(Command("editor.redo", "Redo", () -> {
      if (sketching(app)) {
        _ = SceneModelingSurfaces.of(app.scene).sketchRedo();
        app.invalidateView();
        return;
      }
      SimulationWorkbench.existingMachineControlPanel(app)?.cancelGesture();
      app.runSceneEdit("Could not redo", () -> app.session.redo());
      if (app.session.hasScriptOwnership()) app.refreshScriptMaterialization("Override redone");
    }, Shortcut(UiKey.Z, UiModifier.Control | UiModifier.Shift),
      () -> !app.documents.blocked() && historyBlock(app) == null && (sketching(app)
      ? SceneModelingSurfaces.existing(app.scene)?.canSketchRedo() == true : app.session.canRedo())));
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
