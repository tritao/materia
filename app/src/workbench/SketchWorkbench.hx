package app.workbench;

import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchDescriptor;

import app.Main.ReferenceEditorApp;
import app.editor.sketch.SketchCommands;
import cadkit.sketch.edit.SketchConstrainer;
import cadkit.ui.SketchPanel;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack.StackChild;

/** Built-in Sketch workbench: 2D profile drawing, geometric constraints, HUD, and solver diagnostics. */
class SketchWorkbench {
  public static function create():Workbench {
    return DeclaredWorkbench(WorkbenchDescriptor("sketch", "Sketch", Sketch,
      "Draw and constrain the profiles of part features", true, commandIds()), SketchCommands.register,
      {panels: [DockPanelDescriptor("sketch", "Sketch", true, true, IconName.Grid)],
      registerPanels: (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("sketch",
            context -> SketchPanel.build(host, host.scene, SketchCommands.tools(), host.sketchFolded,
            host.sketchPanelRevision, name -> {
              if (host.sketchFolded.exists(name)) host.sketchFolded.remove(name);
              else host.sketchFolded.set(name, true);
              host.sketchPanelRevision++;
            }, context)));
        }
      },
        viewportHudLayers: (host, availableWidth) -> {
      if (host is ReferenceEditorApp) {
        final sketchCorner = SketchPanel.corner(host, host.scene);
        final sketchStrip = SketchPanel.strip(host, host.scene, SketchCommands.tools());
        if (sketchCorner != null || sketchStrip != null) {
          final hudItems:Array<Keyed> = [];
          if (sketchCorner != null) hudItems.push(Keyed("sketch-corner", sketchCorner));
          if (sketchStrip != null) hudItems.push(Keyed("sketch-strip", sketchStrip));
          final hudStyle = LayoutStyle {width = LayoutAxis.stretch(), childGap = 6.0};
          return [
            StackChild("sketch-hud", Column(hudItems, hudStyle), 10.0, 52.0, 2,
              LayoutAxis.fixed(Math.max(200.0, availableWidth * 0.5)))
          ];
        }
      }
      return [];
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
