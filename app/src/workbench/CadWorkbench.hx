package app.workbench;

import app.Main.ReferenceEditorApp;
import app.editor.cad.MechanicalDrawingPanel;
import app.editor.cad.SheetWorkflowPanel;
import app.editor.commands.CadCommands;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;

/** Built-in CAD workbench: parametric part modeling, sheet metal, drawings, and STEP import/export. */
class CadWorkbench {
  public static function create():Workbench {
    return new DeclaredWorkbench(new WorkbenchDescriptor("cad", "CAD", Cad,
      "Model parts from features, sheet metal and imported STEP files", true, [
        "scene.create-part",
        "scene.create-plate",
        "scene.create-bracket",
        "scene.import-step",
        "scene.export-step",
        "scene.add-face-hole",
        "scene.create-extrusion",
        "scene.create-pocket",
        "scene.create-vertical-fillet",
        "scene.create-sheet-base",
        "scene.create-sheet-flange",
        "scene.export-sheet-dxf",
        "scene.export-sheet-svg",
        "scene.roll-back-to-feature",
        "scene.roll-forward"
      ]), CadCommands.register, [
        "cad-part",
        "cad-plate",
        "cad-bracket",
        "cad-step",
        "cad-preview"
      ], null, [
        new DockPanelDescriptor("cutting-plan", "Cutting Plan", true, true, IconName.Grid),
        new DockPanelDescriptor("drawing", "2D Drawing", true, true, IconName.Grid)
      ], (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("cutting-plan", _ -> SheetWorkflowPanel.panel(host)));
          contents.push(DockPanelContent.observing("drawing", context -> MechanicalDrawingPanel.build(host, context)));
        }
      });
  }
}
