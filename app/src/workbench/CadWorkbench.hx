package app.workbench;

import app.Main.ReferenceEditorApp;
import app.cad.PartHandles;
import app.cad.PartSolidDraft;
import app.editor.InspectorPanel;
import app.editor.blueprint.FamilyPublishPanel;
import app.editor.blueprint.HxonSchemaInspector;
import app.editor.cad.CadInspectorSections;
import app.editor.cad.CadObjectKinds;
import app.editor.cad.MechanicalDrawingPanel;
import app.editor.cad.PartContextPopover;
import app.editor.cad.PartInspector;
import app.editor.cad.PartTimeline;
import app.editor.cad.SheetBendOverlayLayer;
import app.editor.cad.SheetWorkflowPanel;
import app.editor.commands.CadCommands;
import haxeon.ui.LayoutAxis;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;

/** Built-in CAD workbench: parametric part modeling, sheet metal, drawings, timeline, overlays, and STEP import/export. */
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
        "sheet.create-plan",
        "scene.roll-back-to-feature",
        "scene.roll-forward"
      ]), CadCommands.register, CadObjectKinds.all(), null, [
        new DockPanelDescriptor("cutting-plan", "Cutting Plan", true, true, IconName.Grid),
        new DockPanelDescriptor("drawing", "2D Drawing", true, true, IconName.Grid)
      ], (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("cutting-plan", _ -> SheetWorkflowPanel.panel(host)));
          contents.push(DockPanelContent.observing("drawing", context -> MechanicalDrawingPanel.build(host, context)));
        }
      }, context -> {
      final scene = context.scene;
      return scene == null ? [] : [new SheetBendOverlayLayer(scene)];
    }, null, host -> {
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
    }, (host, context) -> {
      if (!(host is ReferenceEditorApp)) return null;
      final part = host.scene.part;
      return part == null ? null : buildPartSection(host, part, context);
    }, host -> {
      if (!(host is ReferenceEditorApp)) return [];
      final sheetWorkflow = SheetWorkflowPanel.inspectorSection(host);
      return sheetWorkflow == null ? [] : [{key: "sheet-workflow", view: sheetWorkflow}];
    }, (host, selected) -> host is ReferenceEditorApp ? CadInspectorSections.selectedObjectRows(host, selected) : [],
      context -> {
      final scene = context.scene;
      final part = scene?.part;
      return scene != null && part != null ? new PartHandles(part, scene) : null;
    }, null, host -> {
      if (host is ReferenceEditorApp) MechanicalDrawingPanel.update(host);
    });
  }

  static function buildPartSection(app:ReferenceEditorApp, part:app.cad.HxonPartProject,
      context:BuildContext):View {
    final style = InspectorPanel.contentStyle(app);
    final draft = part.featureDraft;
    if (part.pickingEdges) return new Text("Choose edges on the input solid", style);
    final replacement = draft?.replacement;
    if (replacement != null) {
      if (replacement.picking) {
        return new Text(replacement.repair.edge
          ? "Select an edge on the source solid" : "Select a flat face on the source solid", style);
      }
      return new Text(draft?.validSource == null ? "Partial preview • continue repairs" : "Previewing rebuilt part",
        style);
    }
    if (draft != null) {
      return new Text(draft.pending ? "Waiting for input" : (draft.validSource == null
        ? "Showing last valid preview" : draft.solid != null ? "Previewing " + PartSolidDraft.title(draft.input.kind)
        : draft.hole != null ? "Hole preview" : draft.length?.label + " • " + draft.length?.text), style);
    }
    final rows = PartInspector.rows(part);
    final focus = part.focusedStep;
    final title = focus == null ? "Part dimensions" : focus.label;
    final enabled = !app.documents.blocked() && !app.simulation.isActive();
    final family = app.session.familyDraft();
    var content:View;
    if (rows.length == 0) {
      content = new Text(title + " • No dimensions", family == null ? null : style);
    } else {
      final inspector = HxonSchemaInspector.render(rows, label: title, style:,
        controller: app.inspectorState("part:" + app.session.generation + ":" + (focus?.id ?? "")),
        enabled:, labelWidth: 96.0);
      app.sceneInspector = inspector;
      content = inspector;
    }
    final hasSheetBends = part.isSheetPart;
    if (family == null && !hasSheetBends) return content;
    final parts:Array<Keyed> = [new Keyed("dimensions", content)];
    if (hasSheetBends) {
      parts.push(new Keyed("part-sheet-bends-heading", app.sectionHeading("BEND TABLE")));
      parts.push(new Keyed("part-sheet-bends",
        ReferenceEditorApp.textLines(app.model.SceneCadFeatures.formatBendTable(part.sheetBends()))));
    }
    if (family != null) parts.push(new Keyed("family", FamilyPublishPanel.build(family, enabled, context)));
    return new Column(parts, ReferenceEditorApp.fillStyle());
  }
}
