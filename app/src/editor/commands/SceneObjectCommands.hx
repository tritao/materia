package app.editor.commands;

import app.Main.ReferenceEditorApp;
import app.bim.ArchitectureSession;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** Commands on any scene object, whichever workbench its kind belongs to. */
class SceneObjectCommands {
  /** Whether Delete applies to a building element. ArchitectureSession decides, and explains a refusal. */
  static function canDeleteBuildingElement(app:ReferenceEditorApp):Bool {
    final editing = app.session.architecture, viewport = app.perspectiveViewport;
    if (editing == null || app.documents.blocked() || (viewport != null && viewport.dragging())) return false;
    final key = app.scene.treeSelectionKey();
    return key.startsWith("hxon:") || key.startsWith("arch:space:") || editing.code.localRoom != "";
  }

  /** Deletes the selected building element, as the Inspector's Delete button does. */
  static function deleteBuildingElement(app:ReferenceEditorApp, editing:ArchitectureSession):Bool {
    final before = editing.plan;
    if (editing.tool != "Select") editing.setTool("Select");
    editing.deleteSelected();
    if (editing.plan != before) return true;
    // The plan that shows the refusal may be closed.
    if (editing.status != "") app.reportFailure(editing.status);
    return false;
  }

  public static function install(app:ReferenceEditorApp):Void {
    app.commands.register(new Command("scene.create", "Add rectangle", () -> {
      app.scene.createRectangle();

    }, null, () -> app.canEditObjects() && app.scene.canCreate()));
    app.commands.register(new Command("scene.duplicate", "Duplicate", () -> {
      app.runSceneEdit("Could not duplicate object", () -> app.scene.duplicateSelected());
    }, new Shortcut(UiKey.D, UiModifier.Control), () -> app.canEditObjects()
      && app.scene.canCreate() && app.scene.object(app.scene.selectedId) != null));
    // Off while a sketch is edited: Delete with nothing selected in the sketch would otherwise reach the whole object.
    app.commands.register(new Command("scene.delete", "Delete", () -> {
      app.runSceneEdit("Could not delete object", () -> {
        final editing = app.session.architecture;
        return editing != null ? deleteBuildingElement(app, editing) : app.scene.deleteSelected();
      });
    }, new Shortcut(UiKey.Delete), () -> canDeleteBuildingElement(app) || (app.canEditObjects()
      && !app.scene.hasActiveSketchEdit() && app.scene.object(app.scene.selectedId) != null)));
  }
}
