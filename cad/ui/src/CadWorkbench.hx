package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.editor.viewport.ActiveViewportTool;
import app.core.editor.viewport.ViewportOverlayLayer;
import haxeon.ui.hxon.HxonSchemaInspector;
import app.core.ui.EditorStyles;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchContributions;
import app.core.workbench.WorkbenchDescriptor;
import materia.cad.ui.CadHostService.CadHostServices;
import materia.cad.ui.CadObjectKinds.StepPropertyContributor;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.cad.ui.PartMaterialDropper.MaterialSwatch;
import materia.cad.ui.PartProtractorTool.PartProtractorOverlayLayer;
import materia.cad.ui.PartTapeMeasureTool.PartTapeOverlayLayer;
import materia.cad.ui.SectionPlaneViewport.SectionPlaneOverlayLayer;
import materia.cad.ui.SectionPlaneViewport.SectionPlaneStrip;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/** Contributed to the CAD workbench, runs its "Create cutting plan" command, which is disabled without one. */
class CuttingPlanCapability implements WorkbenchCapability {
  public function new(public final create:(WorkbenchHost) -> Void) {}
}

/** Contributed to the CAD workbench, adds rows below the open part's dimensions; the flag says whether they can edit. */
class PartInspectorCapability implements WorkbenchCapability {
  public function new(public final rows:(WorkbenchHost, HxonPartProject, Bool, BuildContext) -> Array<Keyed>) {}
}

/** Contributed to the CAD workbench, adds read-only properties to imported STEP objects. */
class StepPropertyCapability implements WorkbenchCapability {
  public function new(public final append:StepPropertyContributor) {}
}

/** What a paint bucket offers and shows, for a part or an assembly. */
typedef MaterialPicker = {
  final category:String;
  final activeId:String;
  final swatches:Array<MaterialSwatch>;
  final hint:String;
  /** Whether `hint` says why the last click was refused. */
  final failed:Bool;
  final setCategory:(String) -> Void;
  final choose:(String) -> Void;
}

/** CAD workbench: parametric part modeling, sheet metal, 2D drawings, timeline, overlays, and viewport handles. */
class CadWorkbench {
  public static function create(?contributed:WorkbenchContributions):Workbench {
    final cuttingPlans = contributed?.capabilitiesMatching(cap -> cap as? CuttingPlanCapability) ?? [];
    final partInspectors = contributed?.capabilitiesMatching(cap -> cap as? PartInspectorCapability) ?? [];
    final stepProperties = contributed?.capabilitiesMatching(cap -> cap as? StepPropertyCapability) ?? [];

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
        "cad.export-flat-dxf",
        "cad.toggle-flat-pattern",
        "sheet.create-plan",
        "scene.roll-back-to-feature",
        "scene.roll-forward"
      ].concat(CadCommands.drawIds()).concat(CadCommands.directIds()).concat(CadCommands.viewIds())),
      (commands, host) -> {
        CadCommands.register(commands, host,
          {createCuttingPlan: cuttingPlans.length == 0 ? null : () -> cuttingPlans[0].create(host)});
      }, {contributed: contributed,
        kinds: CadObjectKinds.all([for (properties in stepProperties) properties.append]),
        panels: [DockPanelDescriptor("drawing", "2D Drawing", true, true, IconName.Grid)],
        placements: [
          "drawing" => PanelDockPlacement(showNeighbours: ["perspective"], menuCommandName: "drawing", menuOrder: 40)
        ],
        registerPanels: (_workspace, contents, host) -> {
          contents.push(DockPanelContent.observing("drawing", context -> {
            final scene = CadSceneSurfaces.of(host.sceneSurface);
            if (scene == null) return Text("2D Drawing is unavailable for this scene.");
            return MechanicalDrawingPanel.build(host, MechanicalDrawingSession.of(host), scene,
              host.extensions.get(CadHostServices.HOST)?.drawingAssembly(), context);
          }));
        },
          viewportOverlays: context -> {
      final scene = context.scene;
      final layers:Array<ViewportOverlayLayer> = [];
      final part = CadSceneSurfaces.of(scene);
      if (part != null) {
        layers.push(SheetBendOverlayLayer(part));
        layers.push(PartTapeOverlayLayer(part));
        layers.push(PartProtractorOverlayLayer(part));
      }
      if (scene != null) layers.push(SectionPlaneOverlayLayer(scene));
      return layers;
    },
      viewportFooter: host -> {
      final scene = CadSceneSurfaces.of(host.sceneSurface);
      if (scene == null) return null;
      final part = scene.activePart();
      if (part != null && (!part.editingSketch || part.historyStep != null) && part.timeline.length > 0) {
        return PartTimeline.build(part,
          !part.editingFeature && !host.isDocumentBlocked() && !host.isSimulationActive(), host.invalidateView);
      }
      return null;
    },
      viewportHudLayers: (host, width) -> {
      final scene = CadSceneSurfaces.of(host.sceneSurface);
      final section = SectionPlaneStrip.build(host);
      final shown:Array<StackChild> = section == null ? [] : [
        StackChild("section-plane-hud", section, 10.0, 96.0, 2, LayoutAxis.fixed(Math.max(320.0, width * 0.7)))
      ];
      if (scene != null) {
        final strip = toolStrip(host, scene);
        if (strip != null) {
          shown.push(StackChild("face-tool-hud", strip, 10.0, 52.0, 2,
            LayoutAxis.fixed(Math.max(200.0, width * 0.5))));
          return shown;
        }
        final partContext = PartContextPopover.buildLayer(host, scene);
        if (partContext != null) {
          shown.push(StackChild("part-context-popover", partContext, 0.0, 0.0, 3,
            LayoutAxis.grow(), LayoutAxis.grow(), false));
        }
      }
      return shown;
    },
      inspectorView: (host, context) -> {
      final scene = CadSceneSurfaces.of(host.sceneSurface);
      if (scene == null) return null;
      final part = scene.activePart();
      return part == null ? null : buildPartSection(host, part, context, partInspectors);
    },
      hierarchyView: (host, context, buildTree) -> CadHierarchyView.build(host, context, buildTree),
      inspectorSelectedObjectRows: (host, selected) -> CadInspectorSections.selectedObjectRows(host, selected),
      viewportHandles: context -> {
      final scene = CadSceneSurfaces.of(context.scene);
      if (scene == null) return null;
      final part = scene.activePart();
      return part != null ? PartHandles(part, scene) : null;
    },
      onDocumentChanged: host -> {
      host.extensions.get(MechanicalDrawingSession.HOST_KEY)?.invalidate();
    },
      onFrameUpdate: host -> {
      final scene = CadSceneSurfaces.of(host.sceneSurface);
      if (scene != null) {
        MechanicalDrawingPanel.update(host, MechanicalDrawingSession.of(host), scene,
          host.extensions.get(CadHostServices.HOST)?.drawingAssembly());
      }
    }
    });
  }

  /** Controls and status of the face tool that has the pointer, or null when none has. */
  static function toolStrip(host:WorkbenchHost, scene:CadPartSceneSurface):Null<View> {
    final tools = ActiveViewportTool.of(scene);
    final status = tools.activeStatus() ?? "";
    return switch tools.activeId() {
      case CadViewportTools.FACE_SKETCH: drawingStrip(host, scene, status);
      case CadViewportTools.TAPE: tapeStrip(host, scene, status);
      case CadViewportTools.PROTRACTOR: protractorStrip(host, scene, status);
      case CadViewportTools.PAINT: materialStrip(host, scene, status);
      default: null;
    };
  }

  /** The quick tools and the way into the full sketcher, while a face is being drawn on. */
  static function drawingStrip(host:WorkbenchHost, scene:CadPartSceneSurface, hint:String):Null<View> {
    final controller = scene.extensions.get(ModelessFaceSketchController.KEY);
    if (controller == null || !controller.engaged) return null;
    final items = [for (tool in ModelessFaceSketchController.tools())
      Keyed("draw-" + tool.name, CommandButton("cad.draw." + tool.name, host.commands,
      variant: controller.tool == tool.name ? ButtonVariant.Primary : ButtonVariant.Secondary,
      displayLabel: tool.label))];
    items.push(Keyed("edit-in-sketcher", CommandButton("cad.draw.edit-in-sketcher", host.commands,
      variant: ButtonVariant.Secondary, displayLabel: "Edit in Sketcher")));
    if (hint != "") {
      final tokens = host.themeTokens();
      items.push(Keyed("hint", Text(hint, null, controller.message == "" ? tokens.textSecondary : tokens.danger)));
    }
    return stripRow(items);
  }

  static function stripRow(items:Array<Keyed>):View {
    final style = EditorStyles.actionRowStyle();
    style.wrapMode = LayoutWrapMode.Wrap;
    style.childGap = 4.0;
    style.rowGap = 4.0;
    return Row(items, style);
  }

  /** The tape measure's reading and what can be done with its guides. */
  static function tapeStrip(host:WorkbenchHost, scene:CadPartSceneSurface, status:String):Null<View> {
    final tool = PartTapeMeasureTool.existing(scene);
    if (tool == null || !tool.engaged) return null;
    final tokens = host.themeTokens();
    final items = [
      Keyed("tape-reading", Text(status, null, tool.message == "" ? tokens.textPrimary : tokens.danger))
    ];
    if (tool.canCommitDatumPlane()) {
      items.push(Keyed("tape-datum", CommandButton("cad.tool.drop-datum-plane", host.commands,
        variant: ButtonVariant.Primary, displayLabel: "Drop Datum Plane")));
    }
    if (tool.guides.length > 0) {
      items.push(Keyed("tape-clear", CommandButton("cad.tool.clear-guides", host.commands,
        variant: ButtonVariant.Secondary, displayLabel: "Clear Guides")));
    }
    return stripRow(items);
  }

  /** The protractor's angle and what can be done with it. */
  static function protractorStrip(host:WorkbenchHost, scene:CadPartSceneSurface, status:String):Null<View> {
    final tool = PartProtractorTool.existing(scene);
    if (tool == null || !tool.engaged) return null;
    final tokens = host.themeTokens();
    final items = [
      Keyed("protractor-reading", Text(status, null, tool.message == "" ? tokens.textPrimary : tokens.danger))
    ];
    if (tool.canCommitDatumPlane()) {
      items.push(Keyed("protractor-datum", CommandButton("cad.tool.protractor-datum-plane", host.commands,
        variant: ButtonVariant.Primary, displayLabel: "Angled Datum Plane")));
    }
    if (tool.guides.length > 0) {
      items.push(Keyed("protractor-clear", CommandButton("cad.tool.clear-guides", host.commands,
        variant: ButtonVariant.Secondary, displayLabel: "Clear Guides")));
    }
    return stripRow(items);
  }

  /** The label, sizes and depth of open face lettering. */
  static function embossFields(part:HxonPartProject, emboss:PartEmbossDraft, style:LayoutStyle):View {
    final fieldStyle = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(32)};
    function field(key:String, name:String, value:String, write:(String) -> Void):Keyed
      return Keyed("emboss-" + key, TextField(value, text -> {
        write(text);
        if (part.previewFeatureFast()) part.featureDraft?.queue(0.0);
      }, fieldStyle, label: name));
    return Column([
      Keyed("emboss-status", Text(PartContextPopover.liveStatus(part) ?? "")),
      field("text", "Label text", emboss.label, text -> emboss.label = text),
      field("height", "Font height", emboss.heightText, text -> emboss.heightText = text),
      field("depth", "Depth (negative engraves)", emboss.depthText, text -> emboss.depthText = text),
      field("stroke", "Stroke width", emboss.strokeText, text -> emboss.strokeText = text)
    ], style);
  }

  /** The paint bucket's categories and swatches. */
  static function materialStrip(host:WorkbenchHost, scene:CadPartSceneSurface, status:String):Null<View> {
    final tool = PartMaterialDropper.existing(scene);
    if (tool == null || !tool.engaged) return null;
    return materialPicker(host, {category: tool.category,
      activeId: tool.activeId,
      swatches: tool.swatches(tool.category),
      hint: status,
      failed: tool.failed,
      setCategory: name -> tool.setCategory(name),
      choose: id -> {
        _ = tool.choose(id);
      }
    });
  }

  /** Rows of categories and swatches for a paint bucket, with its hint below. */
  public static function materialPicker(host:WorkbenchHost, picker:MaterialPicker):View {
    final tokens = host.themeTokens();
    final pills = [for (name in PartMaterialDropper.categories())
      Keyed("category-" + name, Button(name, null, () -> {
        picker.setCategory(name);
        host.invalidateView();
      }, true, picker.category == name ? ButtonVariant.Primary : ButtonVariant.Secondary))];
    final swatches = [for (item in picker.swatches) {
      final chip = LayoutStyle {
        width = LayoutAxis.fixed(12.0),
        height = LayoutAxis.fixed(12.0),
        background = Color.rgba(item.red, item.green, item.blue, 1.0)
      };
      Keyed("swatch-" + item.id, Button(item.label, null, () -> {
        picker.choose(item.id);
        host.invalidateView();
      }, true, picker.activeId == item.id ? ButtonVariant.Primary : ButtonVariant.Secondary,
        leadingView: Row([], chip)));
    }];
    return Column([
      Keyed("categories", stripRow(pills)),
      Keyed("swatches", stripRow(swatches)),
      Keyed("hint", Text(picker.hint, null, picker.failed ? tokens.danger : tokens.textSecondary))
    ], LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 4.0
    });
  }

  /** The live dimensions of a mirror, rib, jog, hem or corner-relief draft, or null for any other draft. */
  static function wave8Status(draft:PartFeatureDraft):Null<String> {
    final mirror = draft.mirror;
    if (mirror != null) {
      final plane = if (mirror.datumId != null) "#" + mirror.datumId else mirror.plane ?? "face";
      return 'Mirror preview • $plane ${mirror.offsetText} (${mirror.merge ? "merged" : "copy only"})';
    }
    final rib = draft.rib;
    if (rib != null) {
      return 'Rib preview • ${rib.thicknessText}${rib.openWeb ? " × " + rib.depthText : ""} (${rib.side})';
    }
    final jog = draft.sheetJog;
    if (jog != null) return 'Jog preview • ${jog.offsetText} × ${jog.heightText} @ ${jog.angleText}';
    final hem = draft.sheetHem;
    if (hem != null) return 'Hem preview • ${hem.style} ${hem.lengthText}';
    final corner = draft.sheetCorner;
    if (corner != null) return 'Corner relief preview • ${corner.reliefKind} R ${corner.radiusText}';
    return null;
  }

  static function buildPartSection(host:WorkbenchHost, part:HxonPartProject, context:BuildContext,
      inspectors:Array<PartInspectorCapability>):View {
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
    final emboss = draft?.emboss;
    if (emboss != null) return embossFields(part, emboss, style);
    if (draft != null) {
      final split = draft.split;
      final thread = draft.thread;
      final flange = draft.sheetFlange;
      return Text(if (draft.pending) "Waiting for input" else if (draft.validSource == null)
        "Showing last valid preview" else if (draft.solid != null) "Previewing "
        + PartSolidDraft.title(draft.input.kind) else if (draft.hole != null) "Hole preview"
        else if (split != null) 'Split preview • ${split.offsetText} (${split.keep})'
        else if (thread != null) 'Thread preview • ${thread.diameterText} × ${thread.pitchText}'
        else if (flange != null) 'Flange preview • ${flange.lengthText} @ ${flange.angleText}'
        else wave8Status(draft) ?? PartContextPopover.liveStatus(part)
        ?? draft.length?.label + " • " + draft.length?.text, style);
    }
    final rows = PartInspector.rows(part);
    final focus = part.focusedStep;
    final title = focus == null ? "Part dimensions" : focus.label;
    final enabled = !host.isDocumentBlocked() && !host.isSimulationActive();
    final extras = [for (inspector in inspectors) for (row in inspector.rows(host, part, enabled, context)) row];
    var content:View;
    if (rows.length == 0) {
      content = Text(title + " • No dimensions", extras.length == 0 ? null : style);
    } else {
      final inspectorService = host.extensions.get(HostServices.INSPECTOR);
      final stateKey = "part:" + host.documentSession.generation + ":" + (focus?.id ?? "");
      final inspector = HxonSchemaInspector.render(rows, null, {
        label: title,
        style: style,
        controller: inspectorService?.inspectorController(stateKey),
        enabled: enabled,
        labelWidth: host.viewportWidthPx() < 1180.0 ? 96.0 : 140.0
      });
      inspectorService?.inspectorBuilt(inspector);
      content = inspector;
    }
    final hasSheetBends = part.isSheetPart;
    if (extras.length == 0 && !hasSheetBends) return content;
    final parts:Array<Keyed> = [Keyed("dimensions", content)];
    if (hasSheetBends) {
      parts.push(Keyed("part-sheet-bends-heading",
        EditorStyles.sectionHeading("BEND TABLE", host.themeTokens())));
      final lines = PartInspector.bendTableLines(part);
      parts.push(Keyed("part-sheet-bends", EditorStyles.textLines(lines.length == 0 ? ["No bends yet"] : lines)));
      parts.push(Keyed("part-sheet-actions", Row([
        Keyed("flat-pattern", CommandButton("cad.toggle-flat-pattern", host.commands,
          variant: part.sheetFlatView ? ButtonVariant.Primary : ButtonVariant.Secondary,
          displayLabel: "Flat Pattern")),
        Keyed("export-flat-dxf", CommandButton("cad.export-flat-dxf", host.commands,
          variant: ButtonVariant.Secondary, displayLabel: "Export Flat DXF"))
      ], EditorStyles.actionRowStyle())));
    }
    for (extra in extras) parts.push(extra);
    return Column(parts, EditorStyles.fillStyle());
  }
}
