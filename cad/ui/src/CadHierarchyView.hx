package materia.cad.ui;

import app.core.ui.EditorStyles;
import app.core.ui.StudioPanel;
import app.core.ui.StudioPanel.ToolTileOptions;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.platform.app.PlatformClock;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.icons.IconName;
import haxeon.ui.style.StyleEnvironment.ScrollbarVisibility;
import haxeon.ui.theme.TextRole;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Box;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.cad.parametric.DocumentHxon.HxonTimelineStep;
import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;

/** Parametric part hierarchy panel and part tools contributed to the Hierarchy dock by `CadWorkbench`. */
class CadHierarchyView {
  /** The least height the tree keeps above a part's tools: three rows. */
  static inline final PART_TREE_MIN_HEIGHT:Float = 84.0;

  /** Returns the CAD part hierarchy panel when a parametric part is open, or null for the generic scene tree. */
  public static function build(host:WorkbenchHost, context:BuildContext,
      buildTree:(Float) -> View):Null<View> {
    final scene = CadSceneSurfaces.of(host.sceneSurface);
    if (scene == null) return null;
    final part = scene.activePart();
    if (part == null) return null;
    final treeStyle = EditorStyles.fillStyle();
    treeStyle.padding = Insets(10.0, 10.0, 10.0, 10.0);
    treeStyle.background = host.themeTokens().surface;
    treeStyle.childGap = 6.0;
    return PartToolsBuilder(host, scene, part).build(context, buildTree(PART_TREE_MIN_HEIGHT), treeStyle);
  }
}

private class PartToolsBuilder {
  final enabled:Bool;
  final rows:Array<Keyed> = [];

  public function new(final host:WorkbenchHost, final scene:CadPartSceneSurface, final part:HxonPartProject) {
    enabled = !host.isDocumentBlocked() && !host.isSimulationActive();
  }

  public function build(context:BuildContext, tree:View, treeStyle:LayoutStyle):View {
    final tokens = host.themeTokens();
    rows.push(Keyed("tools-heading", StudioPanel.sectionBar("PART TOOLS", tokens)));
    final focus = part.focusedStep;
    appendEdgeSelection();
    appendReferenceRepairs();
    final trial = part.featureDraft;
    if (trial != null) appendFeatureDraft(trial, focus);
    if (focus != null && !part.rolledBack && !part.editingFeature) appendFocusStep(focus);
    appendSketchSection();
    if (!part.editingFeature && !part.rolledBack) appendPartActions();

    final panel = [
      Keyed("heading", StudioPanel.sectionBar("PART", tokens)),
      Keyed("tree", tree),
      Keyed("part-divider", Box(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border))
    ];
    // Outside the scrolled tools, so that a refused edit is never out of sight.
    if (part.sketchMessage != "") {
      final guidance = (part.recovering && trial == null)
        || (trial?.replacement?.picking == false && trial?.validSource == null);
      panel.push(Keyed("dimension-error", guidance ? Text(part.sketchMessage)
        : Text(part.sketchMessage, null, context.theme.tokens.danger)));
    }
    final toolsStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      childGap = 6.0,
      // Keeps the controls clear of the scrollbar.
      padding = Insets(0.0, 0.0, 12.0, 0.0)
    };
    // As tall as the tools, and scrolled only when the panel is too short for them and the tree.
    final toolsViewport = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit()};
    // The scrollbar shows without hovering: it is all that tells of the tools below the panel's edge.
    panel.push(Keyed("tools", ScrollView(Column(rows, toolsStyle), toolsViewport, label: "Part tools",
      scrollbarVisibility: ScrollbarVisibility.Always)));
    return Column(panel, treeStyle);
  }

  static function stretchWidthStyle():LayoutStyle {
    return LayoutStyle {width = LayoutAxis.stretch()};
  }

  static function keyedButton(key:String, label:String, onClick:() -> Void, enabled:Bool = true,
      variant:ButtonVariant = ButtonVariant.Secondary, ?leadingIcon:IconName, ?accessibilityLabel:String):Keyed {
    final icon = leadingIcon ?? IconName.Cube;
    if (leadingIcon != null || variant != ButtonVariant.Primary) {
      return Keyed(key, StudioPanel.toolTile(label, icon, onClick, ToolTileOptions(enabled:, variant:,
        accessibilityLabel:)));
    }
    return Keyed(key, Button(label, stretchWidthStyle(), onClick, enabled, variant, accessibilityLabel:));
  }

  static function solidIcon(kind:String):IconName {
    return switch kind {
      case "revolve": IconName.Revolve;
      case "boolean": IconName.Boolean;
      case "mirror": IconName.Mirror;
      case "sweep": IconName.Sweep;
      case "loft": IconName.Loft;
      case "linearPattern": IconName.Pattern;
      case "circularPattern": IconName.CircularPattern;
      case "shell": IconName.Shell;
      case "draft": IconName.Draft;
      default: IconName.Cube;
    };
  }

  function groupCaption(text:String):View {
    return Text(text, null, host.themeTokens().textSecondary, TextStyleOverride.text(Length.px(11.0)));
  }

  static function keyedText(key:String, text:String):Keyed {
    return Keyed(key, Text(text));
  }

  /** `button`, which says why on hover while `reason` keeps it off. */
  static function explained(button:View, reason:Null<String>):View
    return reason == null ? button : Tooltip(button, Text(reason), placement: TooltipPlacement.Below,
      fillAnchor: true);

  static final UnitTextStyle = TextStyleOverride.paragraph(TextWrap.None);

  /** A text field where Enter runs `apply`, which keeps a refused text open with its reason, and Escape `cancel`. */
  function submitField(text:String, label:String, editable:Bool, changed:(String) -> Void,
      apply:() -> Void, cancel:() -> Void, ?unitSuffix:String):View {
    final trailingUnit:Null<View> = unitSuffix == null ? null
      : Text(unitSuffix, null, host.themeTokens().textSecondary, UnitTextStyle, TextRole.Caption);
    return RootModifier().on(UiEventKind.KeyDown, event -> {
      if (event.key != UiKey.Escape || !event.modifiers.isEmpty()) return;
      event.preventDefault();
      event.stopPropagation();
      cancel();
    }).modify(TextField(text, changed, style: stretchWidthStyle(), label:, enabled: editable,
      onSubmit: _ -> apply(), trailing: trailingUnit));
  }

  function appendEdgeSelection():Void {
    final edges = scene.partEdgeSelection();
    if (part.editingFeature || part.rolledBack || scene.selectedId != part.objectId
      || scene.selectedCadEdgeIndex < 0 || !part.hasSolid) {
      return;
    }
    function dress(kind:String):Void {
      part.beginEdgeSet(kind, edges);
      host.invalidateView();
    }
    rows.push(keyedText("edge-count", edges.length + " selected • Ctrl+click to toggle"));
    rows.push(Keyed("edge-actions", StudioPanel.toolGrid("edge", [
      keyedButton("fillet", "Fillet", () -> dress("fillet"), enabled, leadingIcon: IconName.Fillet),
      keyedButton("chamfer", "Chamfer", () -> dress("chamfer"), enabled, leadingIcon: IconName.Chamfer)
    ], 2)));
  }

  function appendReferenceRepairs():Void {
    if (part.recovering) {
      rows.push(Keyed("recovery",
        EditorStyles.sectionHeading("RECOVERY • ORIGINAL PRESERVED", host.themeTokens())));
    }
    if (part.brokenPicks.length > 0)
      rows.push(keyedText("broken", "Unresolved picks • " + part.brokenPicks.length));
    for (target in part.referenceTargets()) {
      final owner = part.timeline.find(step -> step.id == target.owner);
      final title = part.failedStep == null
        ? "Replace " + target.label : (owner?.label ?? target.owner) + " • " + target.label;
      final repairStyle = LayoutStyle {width = LayoutAxis.grow()};
      // A narrow panel shortens the title; the tooltip then gives it whole.
      final repair = Button(title, repairStyle, () -> {
        part.beginReferenceRepair(target.id);
        host.invalidateView();
      }, enabled, ellipsizeLabel: true);
      rows.push(Keyed("replace-" + target.id,
        Tooltip(repair, Text(title), placement: TooltipPlacement.Below, fillAnchor: true,
        onlyWhenTruncated: true)));
    }
    if (part.failedStep != null && !part.editingFeature) {
      rows.push(keyedButton("discard-failure", "Discard failed edit", () -> {
        part.discardFailure();
        host.invalidateView();
      }, enabled));
    }
  }

  function appendLoftSections(loft:PartLoftSections, queue:() -> Void):Void {
    rows.push(keyedText("section-hint",
      loft.editable ? "Pick a used section to swap" : "Sections driven by HXON"));
    final options = [for (item in loft.options) SelectOption<String>(item.value, item.label, item.value)];
    final sectionStyle = LayoutStyle {width = LayoutAxis.grow()};
    final sectionRow = LayoutStyle {
      width = LayoutAxis.stretch(),
      childGap = 6.0,
      childAlignY = LayoutAlignmentY.Center
    };
    for (index => id in loft.values) {
      final label = "Section " + (index + 1);
      rows.push(Keyed("section-" + index, Row([keyedText("order", "" + (index + 1)),
        Keyed("profile", Select<String>(options, id, value -> {
          loft.choose(index, value);
          queue();
        }, sectionStyle, enabled && loft.editable, label)),
          keyedButton("remove", "−", () -> {
        loft.remove(index);
        queue();
      }, enabled && loft.editable && loft.values.length > 2)], sectionRow)));
    }
    rows.push(keyedButton("more", "Add section", () -> {
      loft.add();
      queue();
    }, enabled && loft.editable && loft.values.length < loft.options.length));
  }

  function appendSolidDraft(solid:PartSolidDraft, queue:() -> Void,
      field:(String, String, Bool, String -> Void, ?String) -> View):Void {
    final style = stretchWidthStyle();
    final sections = solid.sections;
    if (sections != null) appendLoftSections(sections, queue);
    if (solid.pathLabel != null) rows.push(keyedText("path", "Edge on " + solid.pathLabel));
    if (solid.kind == "sweep") rows.push(keyedText("alignment", "Place the section on the guide"));
    for (pick in solid.choices) {
      rows.push(keyedText("label-" + pick.key, pick.label));
      final options = [for (item in pick.options) SelectOption<String>(item.value, item.label, item.value)];
      rows.push(Keyed("choice-" + pick.key, Select<String>(options, pick.value, value -> {
        pick.value = value;
        queue();
      }, style, enabled && pick.editable, pick.label)));
    }
    for (dimension in solid.dimensions) {
      rows.push(keyedText("label-" + dimension.key, dimension.label));
      rows.push(Keyed("field-" + dimension.key,
        field(dimension.text, dimension.label, enabled && dimension.editable, text -> {
          dimension.text = text;
          queue();
        })));
    }
  }

  function appendHoleDraft(hole:PartHoleDraft, unit:String, queue:() -> Void,
      field:(String, String, Bool, String -> Void, ?String) -> View):Void {
    final selectStyle = stretchWidthStyle();
    rows.push(Keyed("style", Select<String>([
      SelectOption<String>("plain", "Plain", "plain"),
      SelectOption<String>("counterbore", "Counterbore", "counterbore"),
      SelectOption<String>("countersink", "Countersink", "countersink")
    ], hole.style, value -> {
      hole.style = value;
      queue();
    }, selectStyle, enabled && hole.styleEditable, "Hole style")));
    rows.push(Keyed("mode", Select<String>([
      SelectOption<String>("through-all", "Through all", "through-all"),
      SelectOption<String>("blind", "Blind", "blind")
    ], hole.mode, value -> {
      hole.mode = value;
      queue();
    }, selectStyle, enabled && hole.modeEditable, "Depth mode")));
    for (dimension in hole.fields) {
      if (hole.visible(dimension.key)) {
        final suffix = dimension.key == "included_angle" ? "deg" : unit;
        final label = dimension.label + " (" + suffix + ")";
        rows.push(keyedText(dimension.key + "-label", dimension.label));
        rows.push(Keyed(dimension.key, field(dimension.text, label, enabled && dimension.editable, text -> {
          dimension.text = text;
          queue();
        }, suffix)));
      }
    }
  }

  function appendFeatureDraft(state:PartFeatureDraft, focus:Null<HxonTimelineStep>):Void {
    final trialDoc = part.current.partDocument;
    final unit = trialDoc == null ? "mm" : trialDoc.part.length_unit;
    final heading = if (focus != null) {
      "EDIT • " + focus.label;
    } else {
      "ADD • " + (state.solid == null ? state.input.kind : PartSolidDraft.title(state.input.kind));
    };
    rows.push(Keyed("edit-label", EditorStyles.sectionHeading(heading, host.themeTokens())));
    function queue():Void {
      state.queue(PlatformClock.now());
      host.invalidateView();
    }
    function apply():Void {
      _ = part.applyFeature();
      host.invalidateView();
    }
    function cancel():Void {
      part.cancelFeature();
      host.invalidateView();
    }
    function field(text:String, label:String, editable:Bool, changed:(String) -> Void, ?unitSuffix:String):View
      return submitField(text, label, editable, changed, apply, cancel, unitSuffix);

    final change = state.replacement;
    if (change != null) {
      if (change.picking) {
        final edge = change.repair.edge;
        final lost = change.repair.target;
        final owner = part.timeline.find(step -> step.id == lost.owner);
        rows.push(keyedText("repair-help", (edge ? "Pick an edge for " : "Pick a flat face for ")
          + (owner?.label ?? lost.owner) + " • " + lost.label));
        rows.push(keyedButton("repair-preview", "Preview replacement", () -> {
          part.previewReplacement();
          host.invalidateView();
        }, enabled && (edge ? scene.selectedCadEdgeIndex >= 0 : scene.pickedFaceInfo() != null)));
      } else {
        if (state.validSource == null) rows.push(keyedText("staged", "Staged • choose next repair above"));
        rows.push(keyedButton("repair-again", "Pick again", () -> {
          part.repickReference();
          host.invalidateView();
        }, enabled));
      }
    }
    final size = state.length;
    final picks = size?.picks;
    final edges = scene.partEdgeSelection();
    if (picks != null) {
      if (part.pickingEdges) {
        rows.push(keyedText("pick-help", "Click edges to add or remove"));
        rows.push(keyedButton("preview-edges", "Preview edges (" + edges.length + ")", () -> {
          part.previewEdges();
          host.invalidateView();
        }, enabled && edges.length > 0));
      } else {
        rows.push(keyedButton("edit-edges", "Edit edges (" + picks.indices.length + ")", () -> {
          part.editEdges();
          host.invalidateView();
        }, enabled));
      }
    }
    if (size != null && !part.pickingEdges) {
      final label = size.label + " (" + unit + ")";
      rows.push(keyedText("trial-label", label));
      rows.push(Keyed("trial-depth", field(size.text, label, enabled, text -> {
        size.setInput(text, size.reversed);
        queue();
      })));
      if (size.canReverse) {
        rows.push(keyedButton("reverse",
          size.reversed ? "Use forward direction" : "Reverse direction", () -> {
            part.previewLength(size.text, !size.reversed);
            host.invalidateView();
          }, enabled));
      }
    }
    final solid = state.solid;
    if (solid != null) appendSolidDraft(solid, queue, field);
    final hole = state.hole;
    if (hole != null) appendHoleDraft(hole, unit, queue, field);
    rows.push(Keyed("finish", Row([
      keyedButton("apply", "Apply", apply, enabled && (state.pending || state.validSource != null),
        ButtonVariant.Primary),
      keyedButton("cancel", "Cancel", cancel)
    ], EditorStyles.actionRowStyle())));
  }

  function appendFocusStep(step:HxonTimelineStep):Void {
    final revision = part.revision;
    final index = part.timeline.indexOf(step);
    function perform(result:Result<Bool, String>):Void {
      switch result {
        case Ok(_): host.invalidateView();
        case Err(reason):
          part.report(reason);
          host.invalidateView();
      }
    }
    rows.push(Keyed("feature", StudioPanel.sectionBar(step.label, host.themeTokens(), topSpace: 4.0)));
    // A sketch is edited by the one button under ACTIVE SKETCH.
    if (step.kind != "constrained" && part.canEditFeature(step)) {
      rows.push(keyedButton("edit-feature", "Edit feature", () -> {
        part.beginFeature(index);
        host.invalidateView();
      }, enabled, ButtonVariant.Primary, IconName.Edit));
    }
    if (part.renaming) {
      function finish():Void {
        part.finishRename();
        host.invalidateView();
      }
      function cancel():Void {
        part.cancelRename();
        host.invalidateView();
      }
      rows.push(Keyed("rename-field", FocusedOnce(submitField(part.renameText, "Feature name", enabled,
        text -> part.renameText = text, finish, cancel), part.takeRenameFocus)));
      rows.push(Keyed("rename-actions", StudioPanel.toolGrid("rename", [
        keyedButton("apply", "Rename", finish, enabled, ButtonVariant.Primary, IconName.Check),
        keyedButton("cancel", "Cancel", cancel, leadingIcon: IconName.Close, accessibilityLabel: "Cancel rename")
      ], 2)));
    } else {
      rows.push(Keyed("feature-actions",
        StudioPanel.toolGrid("feature-act", [keyedButton("activation", step.active ? "Suppress" : "Restore",
        () -> perform(part.toggleStep(step.id, revision)), enabled,
        leadingIcon: step.active ? IconName.EyeOff : IconName.Eye),
        keyedButton("rename", "Rename", () -> {
          part.beginRename();
          host.invalidateView();
        }, enabled, leadingIcon: IconName.Edit, accessibilityLabel: "Rename feature"),
          Keyed("delete-feature", StudioPanel.toolTile("Delete", IconName.Trash,
          () -> perform(part.deleteStep(step.id, revision)),
          ToolTileOptions(enabled:, danger: true, accessibilityLabel: "Delete feature")))], 2)));
    }
    final earlier = part.moveBlock(step.id, -1);
    final later = part.moveBlock(step.id, 1);
    rows.push(Keyed("order", StudioPanel.toolGrid("order", [
      Keyed("earlier", explained(StudioPanel.toolTile("Earlier", IconName.ArrowUp,
        () -> perform(part.moveStep(step.id, -1, revision)), ToolTileOptions(enabled: enabled && earlier == null)),
        earlier)),
      Keyed("later", explained(StudioPanel.toolTile("Later", IconName.ArrowDown,
        () -> perform(part.moveStep(step.id, 1, revision)), ToolTileOptions(enabled: enabled && later == null)),
        later))
    ], 2)));
  }

  function appendSketchSection():Void {
    final selectedSketch = part.activeSketch;
    if (part.rolledBack) {
      rows.push(keyedText("history", "History preview • read only"));
      rows.push(keyedButton("end", "Return to end", () -> {
        part.showStep(part.timeline.length - 1);
        host.invalidateView();
      }, enabled));
    } else if (part.creatingSketch) {
      final hint = if (selectedSketch?.openPath == true) {
        "Draw one open chain of lines and arcs";
      } else if (selectedSketch?.onOutput == true) {
        "Draw a closed profile on the face";
      } else {
        "Draw a closed profile, then Apply and Pad";
      };
      rows.push(keyedText("new-face-sketch", hint));
    } else if (selectedSketch != null) {
      final options = [for (node in part.sketches()) SelectOption<String>(node.id, node.label, node.id)];
      rows.push(Keyed("sketch-heading", StudioPanel.sectionBar("ACTIVE SKETCH", host.themeTokens(), topSpace: 4.0)));
      rows.push(Keyed("sketch", Select<String>(options, selectedSketch.id, value -> {
        part.selectSketch(value);
        host.invalidateView();
      }, stretchWidthStyle(), enabled && !part.editingSketch, "Active sketch")));
      if (!part.editingSketch) {
        rows.push(keyedButton("edit-sketch", "Edit sketch", () -> {
          part.editActiveSketch();
          host.invalidateView();
        }, enabled, ButtonVariant.Primary, IconName.Edit));
      } else {
        final draftHint = if (part.editingOnlyDimension) {
          "Enter to apply · Esc to cancel";
        } else if (scene.sketchControllerRef().editingDimension() != null) {
          "Enter to preview · Esc to stop typing";
        } else {
          "Apply to update the solid";
        };
        rows.push(keyedText("draft", draftHint));
      }
    }
  }

  function appendPartActions():Void {
    final tokens = host.themeTokens();
    function extrusion(operation:String, label:String, icon:IconName):Keyed {
      final blocked = part.extrusionBlock(operation);
      return Keyed(operation, explained(StudioPanel.toolTile(label, icon, () -> {
        part.beginExtrusion(operation);
        host.invalidateView();
      }, ToolTileOptions(enabled: enabled && blocked == null,
        variant: operation == "pad" ? ButtonVariant.Primary : ButtonVariant.Secondary)), blocked));
    }
    rows.push(Keyed("features-heading", StudioPanel.sectionBar("FEATURES", tokens, topSpace: 4.0)));
    rows.push(Keyed("extrude-actions", StudioPanel.toolGrid("extrude", [extrusion("pad", "Pad", IconName.Extrude),
      extrusion("pocket", "Pocket", IconName.Pocket),
      keyedButton("open-2d-drawing", "2D Drawing", () -> {
        host.commands.execute("workspace.show.drawing");
        host.invalidateView();
      }, enabled && part.hasSolid, leadingIcon: IconName.Drawing)], 2)));
    if (part.canAddSheetBase()) {
      rows.push(keyedButton("sheet-base", "Sheet base (2 mm)", () -> {
        switch part.addSheetBase() {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        host.invalidateView();
      }, enabled, leadingIcon: IconName.SheetMetal));
    }
    if (part.isSheetPart) {
      rows.push(Keyed("sheet-heading", StudioPanel.sectionBar("SHEET METAL", tokens, topSpace: 4.0)));
      rows.push(Keyed("sheet-view-actions", StudioPanel.toolGrid("sheet",
        [keyedButton("sheet-flat-toggle", part.sheetFlatView ? "Folded view" : "Flat pattern", () -> {
          part.setSheetFlatView(!part.sheetFlatView);
          host.invalidateView();
        }, enabled, part.sheetFlatView ? ButtonVariant.Primary : ButtonVariant.Secondary, IconName.SheetMetal),
          keyedButton("sheet-flange", "Add flange", () -> {
        switch part.addSheetFlange() {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        host.invalidateView();
      }, enabled && part.canAddSheetFlange(), leadingIcon: IconName.Plus),
        keyedButton("sheet-hem", "Add hem", () -> {
        switch part.addSheetHem() {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        host.invalidateView();
      }, enabled && part.canAddSheetFlange(), leadingIcon: IconName.Plus)], 2)));
      rows.push(Keyed("sheet-export-actions", StudioPanel.toolGrid("sheet-export", [
        Keyed("sheet-export-dxf", CommandButton("scene.export-sheet-dxf", host.commands,
          style: StudioPanel.tileStyle(), variant: ButtonVariant.Secondary, displayLabel: "Export DXF",
          leadingIcon: IconName.Export, classes: [EditorStyles.ToolTile], iconSize: Length.px(14.0),
          ellipsizeLabel: true)),
        Keyed("sheet-export-svg", CommandButton("scene.export-sheet-svg", host.commands,
          style: StudioPanel.tileStyle(), variant: ButtonVariant.Secondary, displayLabel: "Export SVG",
          leadingIcon: IconName.Export, classes: [EditorStyles.ToolTile], iconSize: Length.px(14.0),
          ellipsizeLabel: true))
      ], 2)));
    }
    final ready = scene.canCreateFaceSketch();
    final face = scene.pickedFaceInfo();
    function faceTools():Void {
      rows.push(Keyed("face-tools-heading", StudioPanel.sectionBar("FACE TOOLS", tokens, topSpace: 4.0)));
      rows.push(Keyed("face-tools",
        StudioPanel.toolGrid("face", [keyedButton("sketch-on-face", "Sketch on face", () -> {
          scene.createFaceSketch();
          host.invalidateView();
        }, enabled && ready, leadingIcon: IconName.Edit),
          keyedButton("hole", "Hole", () -> {
        part.beginHole();
        host.invalidateView();
      }, enabled && ready && face?.pointMm != null, leadingIcon: IconName.Hole),
        Keyed("face-datum-plane", StudioPanel.toolTile("Offset plane", IconName.Plane, () -> {
          final idx = face?.index ?? -1;
          switch part.addFaceDatumPlane(idx, 10.0) {
            case Ok(_): part.report("");
            case Err(reason): part.report(reason);
          }
          host.invalidateView();
        }, ToolTileOptions(enabled: enabled && ready, accessibilityLabel: "Offset plane",
          tooltip: "Add an offset datum plane parallel to the selected face")))], 2)));
    }
    // What a picked flat face is for comes before the tools that do not need one.
    if (ready) faceTools();
    final solidOps:Array<Keyed> = [];
    for (kind in ["revolve", "boolean", "mirror", "sweep", "loft", "linearPattern", "circularPattern", "shell",
      "draft"]) {
      if (part.canAddSolid(kind)) {
        final title = kind == "sweep" && part.hasSweepEdge() ? "Sweep edge" : PartSolidDraft.title(kind);
        solidOps.push(keyedButton(kind, title, () -> {
          part.beginSolid(kind);
          host.invalidateView();
        }, enabled, leadingIcon: solidIcon(kind)));
      }
    }
    if (solidOps.length > 0) {
      rows.push(Keyed("solid-ops-grid", StudioPanel.toolGrid("solid-ops", solidOps, 2)));
    }
    rows.push(Keyed("sketches-datums-heading",
      StudioPanel.sectionBar("SKETCHES & DATUMS", tokens, topSpace: 4.0)));
    rows.push(Keyed("sketch-planes-label", groupCaption("New sketch")));
    rows.push(Keyed("sketch-planes", StudioPanel.toolGrid("sketch-plane", [for (plane in ["XY", "XZ", "YZ"])
      Keyed(plane, StudioPanel.toolTile(plane, IconName.Grid, () -> {
        part.beginProfile(plane);
        host.invalidateView();
      }, ToolTileOptions(enabled:, accessibilityLabel: "Sketch " + plane,
        tooltip: "Sketch on " + plane + " plane")))], 3)));
    rows.push(Keyed("datum-planes-label", groupCaption("Datum plane")));
    rows.push(Keyed("datum-planes", StudioPanel.toolGrid("datum-plane", [for (plane in ["XY", "XZ", "YZ"])
      Keyed("datum-" + plane, StudioPanel.toolTile(plane, IconName.Plane, () -> {
        switch part.addDatumPlane(plane, 10.0) {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        host.invalidateView();
      }, ToolTileOptions(enabled:, accessibilityLabel: "Plane " + plane,
        tooltip: "Add offset datum plane parallel to " + plane)))], 3)));
    final datums = part.datumPlanes();
    if (datums.length > 0) {
      rows.push(Keyed("sketch-datum-planes", StudioPanel.toolGrid("sketch-datum", [for (datum in datums)
        keyedButton("sketch-datum-" + datum.id, "Sketch " + datum.label, () -> {
          part.beginDatumPlaneSketch(datum.id);
          host.invalidateView();
        }, enabled, leadingIcon: IconName.Plane)], 2)));
    }
    rows.push(Keyed("path-planes-label", groupCaption("Sweep path")));
    rows.push(Keyed("path-planes", StudioPanel.toolGrid("path-plane", [for (plane in ["XY", "XZ", "YZ"])
      Keyed(plane, StudioPanel.toolTile(plane, IconName.Spline, () -> {
        part.beginPath(plane);
        host.invalidateView();
      }, ToolTileOptions(enabled:, accessibilityLabel: "Path " + plane,
        tooltip: "Draw open sweep path on " + plane + " plane")))], 3)));
    if (!ready) {
      faceTools();
      rows.push(Keyed("pick-face", Text(face == null
        ? "Select a flat face for more tools" : "The picked face is not flat • select a flat one for more tools",
        null, tokens.textSecondary)));
    }
  }
}

/** A field that takes the keyboard on the first build for which `wanted` holds. */
private struct FocusedOnce implements View {
  public function new(final field:View, final wanted:() -> Bool) {}

  public function build(context:BuildContext):ViewRoot {
    final root = field.build(context);
    if (wanted()) context.requestFocusAfterLayout(root.id);
    return root;
  }
}
