package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** Commands on any scene object, whichever workbench its kind belongs to. */
@:access(app.Main.ReferenceEditorApp) class SceneObjectCommands {
  public static function install(app:ReferenceEditorApp):Void {
    app.commands.register(new Command("scene.create", "Add rectangle", () -> {
      app.scene.createRectangle();

    }, null, () -> app.canEditObjects() && app.scene.canCreate()));
    app.commands.register(new Command("scene.duplicate", "Duplicate", () -> {
      app.runSceneEdit("Could not duplicate object", () -> app.scene.duplicateSelected());
    }, new Shortcut(UiKey.D, UiModifier.Control), () -> app.canEditObjects()
      && app.scene.canCreate() && app.scene.object(app.scene.selectedId) != null));
    app.commands.register(new Command("scene.delete", "Delete", () -> {
      app.runSceneEdit("Could not delete object", () -> app.scene.deleteSelected());
    }, null, () -> app.canEditObjects() && app.scene.object(app.scene.selectedId) != null));
  }
}
