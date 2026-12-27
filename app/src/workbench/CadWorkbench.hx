package app.workbench;

import app.Main.ReferenceEditorApp;
import app.editor.cad.MechanicalDrawingPanel;
import app.editor.cad.PartContextPopover;
import app.editor.cad.PartTimeline;
import app.editor.cad.SheetWorkflowPanel;
import app.editor.commands.CadCommands;
import haxeon.ui.LayoutAxis;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.layout.Stack.StackChild;

/** Built-in CAD workbench: parametric part modeling, sheet metal, drawings, timeline, and STEP import/export. */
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
      }, null, null, host -> {
      final part = host.scene.part;
      if (part != null && (!part.editingSketch || part.historyStep != null) && part.timeline.length > 0) {
        return PartTimeline.build(part,
          !part.editingFeature && !host.documents.blocked() && !host.simulation.isActive(), host.invalidateView);
      }
      return null;
    }, (host, _width) -> {
      if (host is ReferenceEditorApp) {
        final partContext = PartContextPopover.buildLayer(host);
        if (partContext != null) {
          return [
            new StackChild("part-context-popover", partContext, 0.0, 0.0, 3,
              LayoutAxis.grow(), LayoutAxis.grow(), false)
          ];
        }
      }
      return [];
    });
  }
}
