package app.workbench;

import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchDescriptor;

import app.Main.ReferenceEditorApp;
import app.core.hxon.HxonSchemaInspector;
import app.core.ui.EditorStyles;
import app.editor.InspectorPanel;
import app.editor.cad.CadInspectorSections;
import app.editor.cad.CadObjectKinds;
import app.editor.commands.CadCommands;
import app.ui.EditorScene;
import app.ui.EditorScene.EditorSceneObject;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import cadkit.ui.HxonPartProject;
import cadkit.ui.MechanicalDrawingPanel;
import cadkit.ui.MechanicalDrawingSession;
import cadkit.ui.PartContextPopover;
import cadkit.ui.PartHandles;
import cadkit.ui.PartInspector;
import cadkit.ui.PartSolidDraft;
import cadkit.ui.PartTimeline;
import cadkit.ui.SheetBendOverlayLayer;
import cadkit.ui.SheetBendOverlayLayer.SheetBendOverlaySource;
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
import machinekit.ui.SheetWorkflowPanel;
import simkit.blueprint.ui.FamilyPublishPanel;

/** Built-in CAD workbench: parametric part modeling, sheet metal, drawings, timeline, overlays, and STEP import/export. */
class CadWorkbench {
  public static function create():Workbench {
    return DeclaredWorkbench(WorkbenchDescriptor("cad", "CAD", Cad,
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
      ]), CadCommands.register, {kinds: CadObjectKinds.all(),
      panels: [
        DockPanelDescriptor("cutting-plan", "Cutting Plan", true, true, IconName.Grid),
        DockPanelDescriptor("drawing", "2D Drawing", true, true, IconName.Grid)
      ],
      registerPanels: (_workspace, contents, host) -> {
        contents.push(DockPanelContent.observing("cutting-plan", _ -> SheetWorkflowPanel.panel(host)));
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("drawing",
            context -> MechanicalDrawingPanel.build(host, MechanicalDrawingSession.of(host), host.scene,
            host.session.blueprintAssembly, context)));
        }
      },
        viewportOverlays: context -> {
      final scene = context.scene;
      return scene is SheetBendOverlaySource ? [SheetBendOverlayLayer(scene)] : [];
    },
      viewportFooter: host -> {
      if (!(host is EditorWorkbenchHost)) return null;
      final part = host.scene.part;
      if (part != null && (!part.editingSketch || part.historyStep != null) && part.timeline.length > 0) {
        return PartTimeline.build(part,
          !part.editingFeature && !host.documents.blocked() && !host.isSimulationActive(), host.invalidateView);
      }
      return null;
    },
      viewportHudLayers: (host, _width) -> {
      if (host is ReferenceEditorApp) {
        final partContext = PartContextPopover.buildLayer(host, host.scene);
        if (partContext != null) {
          return [
            StackChild("part-context-popover", partContext, 0.0, 0.0, 3,
              LayoutAxis.grow(), LayoutAxis.grow(), false)
          ];
        }
      }
      return [];
    },
      inspectorView: (host, context) -> {
      if (!(host is ReferenceEditorApp)) return null;
      final part = host.scene.part;
      return part == null ? null : buildPartSection(host, part, context);
    },
      inspectorFooterSections: host -> {
      final sheetWorkflow = SheetWorkflowPanel.inspectorSection(host);
      return sheetWorkflow == null ? [] : [{key: "sheet-workflow", view: sheetWorkflow}];
    },
      inspectorSelectedObjectRows: (host, selected) -> host is ReferenceEditorApp && selected is EditorSceneObject
      ? CadInspectorSections.selectedObjectRows(host, selected) : [],
      viewportHandles: context -> {
      final scene = context.scene;
      if (!(scene is EditorScene)) return null;
      final part = scene.part;
      return part != null ? PartHandles(part, scene) : null;
    },
      onDocumentChanged: host -> {
      host.extensions.get(MechanicalDrawingSession.HOST_KEY)?.invalidate();
    },
      onFrameUpdate: host -> {
      if (host is ReferenceEditorApp) {
        MechanicalDrawingPanel.update(host, MechanicalDrawingSession.of(host), host.scene,
          host.session.blueprintAssembly);
      }
    }
    });
  }

  static function buildPartSection(app:ReferenceEditorApp, part:HxonPartProject,
      context:BuildContext):View {
    final style = InspectorPanel.contentStyle(app);
    final draft = part.featureDraft;
    if (part.pickingEdges) return Text("Choose edges on the input solid", style);
    final replacement = draft?.replacement;
    if (replacement != null) {
      if (replacement.picking) {
        return Text(replacement.repair.edge
          ? "Select an edge on the source solid" : "Select a flat face on the source solid", style);
      }
      return Text(draft?.validSource == null ? "Partial preview • continue repairs" : "Previewing rebuilt part",
        style);
    }
    if (draft != null) {
      return Text(if (draft.pending) "Waiting for input" else if (draft.validSource == null)
        "Showing last valid preview" else if (draft.solid != null) "Previewing "
        + PartSolidDraft.title(draft.input.kind) else if (draft.hole != null) "Hole preview" else draft.length?.label
        + " • " + draft.length?.text, style);
    }
    final rows = PartInspector.rows(part);
    final focus = part.focusedStep;
    final title = focus == null ? "Part dimensions" : focus.label;
    final enabled = !app.documents.blocked() && !app.simulation.isActive();
    final family = app.session.familyDraft();
    var content:View;
    if (rows.length == 0) {
      content = Text(title + " • No dimensions", family == null ? null : style);
    } else {
      final inspector = HxonSchemaInspector.render(rows, null, {
        label: title,
        style: style,
        controller: app.inspectorState("part:" + app.session.generation + ":" + (focus?.id ?? "")),
        enabled: enabled,
        labelWidth: 96.0
      });
      app.sceneInspector = inspector;
      content = inspector;
    }
    final hasSheetBends = part.isSheetPart;
    if (family == null && !hasSheetBends) return content;
    final parts:Array<Keyed> = [Keyed("dimensions", content)];
    if (hasSheetBends) {
      parts.push(Keyed("part-sheet-bends-heading",
        EditorStyles.sectionHeading("BEND TABLE", app.appearance.theme.tokens)));
      parts.push(Keyed("part-sheet-bends",
        EditorStyles.textLines(app.model.SceneCadFeatures.formatBendTable(part.sheetBends()))));
    }
    if (family != null) parts.push(Keyed("family", FamilyPublishPanel.build(family, enabled, context)));
    return Column(parts, EditorStyles.fillStyle());
  }
}
