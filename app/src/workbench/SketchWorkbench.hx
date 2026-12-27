package app.workbench;

import app.Main.ReferenceEditorApp;
import app.editor.sketch.SketchCommands;
import app.editor.sketch.SketchPanel;
import cadkit.sketch.edit.SketchConstrainer;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;

/** Built-in Sketch workbench: 2D profile drawing, geometric constraints, and solver diagnostics. */
class SketchWorkbench {
  public static function create():Workbench {
    return new DeclaredWorkbench(new WorkbenchDescriptor("sketch", "Sketch", Sketch,
      "Draw and constrain the profiles of part features", true, commandIds()), SketchCommands.register, null, null, [
        new DockPanelDescriptor("sketch", "Sketch", true, true, IconName.Grid)
      ], (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("sketch", context -> SketchPanel.build(host, context)));
        }
      });
  }

  static function commandIds():Array<String> {
    final ids = [for (tool in SketchCommands.tools()) "sketch.tool." + tool[0]];
    for (kind in SketchConstrainer.kinds()) ids.push("sketch.constrain." + kind);
    for (name in [
      "create-sketch",
      "create-face-sketch",
      "edit-sketch",
      "repair-sketch-support-face",
      "apply-sketch",
      "cancel-sketch",
      "add-sketch-rectangle",
      "clear-sketch-draft"
    ]) {
      ids.push("scene." + name);
    }
    for (name in [
      "fully-define",
      "select-culprits",
      "resolve",
      "remove-redundant",
      "delete",
      "construction",
      "undo",
      "redo",
      "look-at",
      "slice",
      "copy",
      "paste",
      "escape",
      "enter"
    ]) {
      ids.push("sketch." + name);
    }
    return ids;
  }
}
