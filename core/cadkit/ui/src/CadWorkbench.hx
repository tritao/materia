package cadkit.ui;

import app.core.hxon.HxonSchemaInspector;
import app.core.ui.EditorStyles;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import cadkit.ui.HxonPartProject.CadPartSceneSurface;
import cadkit.ui.MechanicalDrawingSession.DrawingAssemblySource;
import cadkit.ui.MechanicalDrawingSession.DrawingSceneSource;
import cadkit.ui.SheetBendOverlayLayer.SheetBendOverlaySource;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import materialkit.MaterialDef;
import std.collections.ReadonlyArray;

/** Optional host-side extensions wired into `CadWorkbench` (app commands, sheet workflow, family publish, materials). */
typedef CadWorkbenchOptions = {
  ?registerCommands:(CommandRegistry, WorkbenchHost) -> Void,
  ?capabilities:Array<WorkbenchCapability>,
  ?extraPanels:Array<DockPanelDescriptor>,
  ?registerExtraPanels:(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void,
  ?drawingAssembly:(WorkbenchHost) -> Null<DrawingAssemblySource>,
  ?inspectorFooterSections:(WorkbenchHost) -> Array<{key:String, view:View}>,
  ?customMaterials:(WorkbenchHost) -> Null<ReadonlyArray<MaterialDef>>,
  ?partInspectorController:(WorkbenchHost, String) -> PropertyInspectorController,
  ?onPartInspectorBuilt:(WorkbenchHost, PropertyInspector) -> Void,
  ?partInspectorExtras:(WorkbenchHost, HxonPartProject, Bool, BuildContext) -> Array<Keyed>
}

/** CAD workbench: parametric part modeling, sheet metal, 2D drawings, timeline, overlays, and viewport handles. */
class CadWorkbench {
  public static function create(?options:CadWorkbenchOptions):Workbench {
    final panels:Array<DockPanelDescriptor> = [];
    final extraPanels = options?.extraPanels;
    if (extraPanels != null) {
      for (descriptor in extraPanels) panels.push(descriptor);
    }
    panels.push(DockPanelDescriptor("drawing", "2D Drawing", true, true, IconName.Grid));
    final registerCommands = options?.registerCommands;
    final registerExtraPanels = options?.registerExtraPanels;
    final drawingAssembly = options?.drawingAssembly;
    final inspectorFooterSections = options?.inspectorFooterSections;
    final customMaterials = options?.customMaterials;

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
      ]), (commands, host) -> {
        if (registerCommands != null) registerCommands(commands, host);
      }, {kinds: CadObjectKinds.all(),
        capabilities: options?.capabilities ?? [],
        panels: panels,
        registerPanels: (workspace, contents, host) -> {
          if (registerExtraPanels != null) registerExtraPanels(workspace, contents, host);
          contents.push(DockPanelContent.observing("drawing", context -> {
            final scene = host.sceneSurface;
            if (!(scene is DrawingSceneSource)) return Text("2D Drawing is unavailable for this scene.");
            return MechanicalDrawingPanel.build(host, MechanicalDrawingSession.of(host), scene,
              drawingAssembly == null ? null : drawingAssembly(host), context);
          }));
        },
          viewportOverlays: context -> {
      final scene = context.scene;
      return scene is SheetBendOverlaySource ? [SheetBendOverlayLayer(scene)] : [];
    },
      viewportFooter: host -> {
      final scene = host.sceneSurface;
      if (!(scene is CadPartSceneSurface)) return null;
      final part = scene.activePart();
      if (part != null && (!part.editingSketch || part.historyStep != null) && part.timeline.length > 0) {
        return PartTimeline.build(part,
          !part.editingFeature && !host.isDocumentBlocked() && !host.isSimulationActive(), host.invalidateView);
      }
      return null;
    },
      viewportHudLayers: (host, _width) -> {
      final scene = host.sceneSurface;
      if (scene is CadPartSceneSurface) {
        final partContext = PartContextPopover.buildLayer(host, scene);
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
      final scene = host.sceneSurface;
      if (!(scene is CadPartSceneSurface)) return null;
      final part = scene.activePart();
      return part == null ? null : buildPartSection(host, part, context, options);
    },
      inspectorFooterSections: host -> inspectorFooterSections == null ? [] : inspectorFooterSections(host),
      inspectorSelectedObjectRows: (host, selected) -> CadInspectorSections.selectedObjectRows(host, selected,
      customMaterials == null ? null : customMaterials(host)),
      viewportHandles: context -> {
      final scene = context.scene;
      if (!(scene is CadPartSceneSurface)) return null;
      final part = scene.activePart();
      return part != null ? PartHandles(part, scene) : null;
    },
      onDocumentChanged: host -> {
      host.extensions.get(MechanicalDrawingSession.HOST_KEY)?.invalidate();
    },
      onFrameUpdate: host -> {
      final scene = host.sceneSurface;
      if (scene is DrawingSceneSource) {
        MechanicalDrawingPanel.update(host, MechanicalDrawingSession.of(host), scene,
          drawingAssembly == null ? null : drawingAssembly(host));
      }
    }
    });
  }

  static function buildPartSection(host:WorkbenchHost, part:HxonPartProject, context:BuildContext,
      options:Null<CadWorkbenchOptions>):View {
    final style = EditorStyles.fillStyle();
    style.padding = Insets(10.0, 10.0, 10.0, 10.0);
    style.background = host.themeTokens().surface;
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
    final enabled = !host.isDocumentBlocked() && !host.isSimulationActive();
    final extrasFn = options?.partInspectorExtras;
    final extras = extrasFn == null ? [] : extrasFn(host, part, enabled, context);
    var content:View;
    if (rows.length == 0) {
      content = Text(title + " • No dimensions", extras.length == 0 ? null : style);
    } else {
      final controllerFn = options?.partInspectorController;
      final stateKey = "part:" + host.documentSession.generation + ":" + (focus?.id ?? "");
      final inspector = HxonSchemaInspector.render(rows, null, {
        label: title,
        style: style,
        controller: controllerFn == null ? null : controllerFn(host, stateKey),
        enabled: enabled,
        labelWidth: 96.0
      });
      final onBuilt = options?.onPartInspectorBuilt;
      if (onBuilt != null) onBuilt(host, inspector);
      content = inspector;
    }
    final hasSheetBends = part.isSheetPart;
    if (extras.length == 0 && !hasSheetBends) return content;
    final parts:Array<Keyed> = [Keyed("dimensions", content)];
    if (hasSheetBends) {
      parts.push(Keyed("part-sheet-bends-heading",
        EditorStyles.sectionHeading("BEND TABLE", host.themeTokens())));
      parts.push(Keyed("part-sheet-bends",
        EditorStyles.textLines(CadInspectorSections.formatBendTable(part.sheetBends()))));
    }
    for (extra in extras) parts.push(extra);
    return Column(parts, EditorStyles.fillStyle());
  }
}
