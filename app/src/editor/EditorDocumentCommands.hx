package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** Shared document history and file commands. */
@:access(app.Main.ReferenceEditorApp) class EditorDocumentCommands {
  /** While a sketch is open, undo and redo step through its own history; the document's would drop the draft. */
  static function sketching(app:ReferenceEditorApp):Bool {
    final part = app.scene.part;
    return part == null ? app.scene.hasActiveSketchEdit() : part.editingSketch;
  }

  /** Why the document's undo and redo are off although it may have history: a feature draft is open. */
  public static function historyBlock(app:ReferenceEditorApp):Null<String> {
    final part = app.scene.part;
    return part == null || part.featureDraft == null ? null
      : "Apply or Cancel " + (part.draftLabel() ?? "the open feature") + " first";
  }

  public static function install(app:ReferenceEditorApp):Void {
    app.commands.register(new Command("editor.undo", "Undo", () -> {
      if (sketching(app)) {
        app.scene.sketchUndo();
        app.invalidateView();
        return;
      }
      if (app.machineControlPanel.dragging()) {
        app.machineControlPanel.cancelGesture();
        app.invalidateView();
        return;
      }
      app.runSceneEdit("Could not undo", () -> app.session.document.undo());
      app.retryPendingRefresh();
      if (app.session.scriptOwnership != null) app.refreshScriptMaterialization("Override undone");
    }, new Shortcut(UiKey.Z, UiModifier.Control), () -> !app.documents.blocked() && historyBlock(app) == null
      && (sketching(app) ? app.scene.sketchEditor()?.canUndo() == true
      : app.session.document.canUndo || app.machineControlPanel.dragging())));
    app.commands.register(new Command("editor.redo", "Redo", () -> {
      if (sketching(app)) {
        app.scene.sketchRedo();
        app.invalidateView();
        return;
      }
      app.machineControlPanel.cancelGesture();
      app.runSceneEdit("Could not redo", () -> app.session.document.redo());
      app.retryPendingRefresh();
      if (app.session.scriptOwnership != null) app.refreshScriptMaterialization("Override redone");
    }, new Shortcut(UiKey.Z, UiModifier.Control | UiModifier.Shift),
      () -> !app.documents.blocked() && historyBlock(app) == null && (sketching(app)
      ? app.scene.sketchEditor()?.canRedo() == true : app.session.document.canRedo)));
    app.commands.register(new Command("editor.new",
      "New",
      () -> app.requestNewInTab(),
      new Shortcut(UiKey.N, UiModifier.Control),
      () -> !app.documents.blocked()));
    app.commands.register(new Command("editor.new-part", "New part", () -> app.requestNewPartInTab(), null,
      () -> !app.documents.blocked()));
    app.commands.register(new Command("editor.open",
      "Open",
      () -> app.requestOpenInTab(),
      new Shortcut(UiKey.O, UiModifier.Control),
      () -> !app.documents.blocked()));
    #if wasm
    app.commands.register(new Command("editor.open-folder", "Open folder", () -> MateriaWebFiles.materia_pick_folder(),
      null,
      () -> !app.documents.blocked()));
    #end
    app.commands.register(new Command("editor.save",
      "Save",
      () -> app.documents.save(),
      new Shortcut(UiKey.S, UiModifier.Control),
      () -> (app.session.mechanical == null || app.session.canSaveRecipeAssembly()) && !app.documents.blocked()));
    app.commands.register(new Command("editor.save-as",
      "Save As",
      () -> app.documents.save(true),
      new Shortcut(UiKey.S, UiModifier.Control | UiModifier.Shift),
      () -> app.session.mechanical == null && !app.documents.blocked()));
    app.commands.register(new Command("editor.discard-stale-edits", "Discard stale edits", () -> {
      if (app.session.discardStaleEdits()) {
        app.log("Discarded stale project edits");

      }
    }, null, () -> !app.documents.blocked() && app.session.staleEdits().length > 0));
  }
}
