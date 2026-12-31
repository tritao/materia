package app.commands;

import app.EditorApp;
import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** Commands on any scene object, whichever workbench its kind belongs to. */
class SceneObjectCommands {
  public static function install(app:EditorApp):Void {
    app.commands.register(Command("scene.create", "Add rectangle", () -> {
      app.scene.createRectangle();
    }, null, () -> app.canEditObjects() && app.scene.canCreate()));
    app.commands.register(Command("scene.duplicate", "Duplicate", () -> {
      app.runSceneEdit("Could not duplicate object", () -> app.scene.duplicateSelected());
    }, Shortcut(UiKey.D, UiModifier.Control), () -> app.canEditObjects()
      && app.scene.canCreate() && app.scene.object(app.scene.selectedId) != null));
    // Off while a sketch is edited: Delete with nothing selected in the sketch would otherwise reach the whole object.
    app.commands.register(Command("scene.delete", "Delete", () -> {
      app.runSceneEdit("Could not delete object", () -> {
        final domain = app.activeDomain();
        return domain != null && domain.canDeleteSelection(app)
          ? domain.deleteSelection(app) : app.scene.deleteSelected();
      });
    }, Shortcut(UiKey.Delete), () -> app.activeDomain()?.canDeleteSelection(app) == true || (app.canEditObjects()
      && SceneModelingSurfaces.existing(app.scene)?.hasActiveSketchEdit() != true
      && app.scene.object(app.scene.selectedId) != null)));
  }
}
