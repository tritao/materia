package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** Shared document history and file commands. */
@:access(app.Main.ReferenceEditorApp) class EditorDocumentCommands {
  public static function install(app:ReferenceEditorApp):Void {
    app.commands.register(new Command("editor.undo", "Undo", () -> {
      if (app.scene.part?.editingSketch == true) {
        app.scene.sketchUndo();
        app.invalidateView();
        return;
      }
      if (app.machineControlPanel.dragging()) {
        app.machineControlPanel.cancelGesture();
        app.invalidateView();
        return;
      }
      if (app.scene.hasActiveSketchEdit()) app.scene.cancelSelectedSketchEdit();
      app.runSceneEdit("Could not undo", () -> app.session.document.undo());
      if (app.session.scriptOwnership != null) app.refreshScriptMaterialization("Override undone");
    }, new Shortcut(UiKey.Z, UiModifier.Control), () -> !app.documents.blocked() && app.scene.part?.featureDraft == null
      && (app.scene.part?.editingSketch == true ? app.scene.sketchEditor()?.canUndo() == true
      : app.session.document.canUndo || app.machineControlPanel.dragging())));
    app.commands.register(new Command("editor.redo", "Redo", () -> {
      if (app.scene.part?.editingSketch == true) {
        app.scene.sketchRedo();
        app.invalidateView();
        return;
      }
      app.machineControlPanel.cancelGesture();
      app.runSceneEdit("Could not redo", () -> app.session.document.redo());
      if (app.session.scriptOwnership != null) app.refreshScriptMaterialization("Override redone");
    }, new Shortcut(UiKey.Z, UiModifier.Control | UiModifier.Shift),
      () -> !app.documents.blocked() && app.scene.part?.featureDraft == null && (app.scene.part?.editingSketch == true
      ? app.scene.sketchEditor()?.canRedo() == true : app.session.document.canRedo)));
    app.commands.register(new Command("editor.new",
      "New",
      () -> app.documents.requestNew(),
      new Shortcut(UiKey.N, UiModifier.Control),
      () -> !app.documents.blocked()));
    app.commands.register(new Command("editor.open",
      "Open",
      () -> app.requestOpenInTab(),
      new Shortcut(UiKey.O, UiModifier.Control),
      () -> !app.documents.blocked()));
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
