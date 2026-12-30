package materia.cad.ui;

import app.core.ui.EditorStyles;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.platform.app.PlatformClock;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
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
    rows.push(Keyed("tools-heading", EditorStyles.sectionHeading("PART TOOLS", host.themeTokens())));
    final focus = part.focusedStep;
    appendEdgeSelection();
    appendReferenceRepairs();
    final trial = part.featureDraft;
    if (trial != null) appendFeatureDraft(trial, focus);
    if (focus != null && !part.rolledBack && !part.editingFeature) appendFocusStep(focus);
    appendSketchSection();
    if (!part.editingFeature && !part.rolledBack) appendPartActions();

    final panel = [
      Keyed("heading", EditorStyles.sectionHeading("PART", host.themeTokens())),
      Keyed("tree", tree),
      Keyed("part-divider", Box(LayoutAxis.grow(), LayoutAxis.fixed(1.0), host.themeTokens().border))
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
    return Keyed(key, Button(label, null, onClick, enabled, variant, leadingIcon:, accessibilityLabel:));
  }

  static function keyedText(key:String, text:String):Keyed {
    return Keyed(key, Text(text));
  }

  /** `button`, which says why on hover while `reason` keeps it off. */
  static function explained(button:Button, reason:Null<String>):View
    return reason == null ? button : Tooltip(button, Text(reason), placement: TooltipPlacement.Below);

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
    rows.push(Keyed("edge-actions", Row([
      keyedButton("fillet", "Fillet", () -> dress("fillet"), enabled),
      keyedButton("chamfer", "Chamfer", () -> dress("chamfer"), enabled)
    ])));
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
    rows.push(Keyed("feature", EditorStyles.sectionHeading(step.label, host.themeTokens())));
    // A sketch is edited by the one button under ACTIVE SKETCH.
    if (step.kind != "constrained" && part.canEditFeature(step)) {
      rows.push(keyedButton("edit-feature", "Edit feature", () -> {
        part.beginFeature(index);
        host.invalidateView();
      }, enabled));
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
      rows.push(Keyed("rename-actions", Row([
        keyedButton("apply", "Rename", finish, enabled, ButtonVariant.Primary),
        keyedButton("cancel", "Cancel", cancel, accessibilityLabel: "Cancel rename")
      ], EditorStyles.actionRowStyle())));
    } else {
      rows.push(Keyed("feature-actions", Row([keyedButton("activation", step.active ? "Suppress" : "Restore",
        () -> perform(part.toggleStep(step.id, revision)), enabled),
        keyedButton("rename", "Rename", () -> {
          part.beginRename();
          host.invalidateView();
        }, enabled, accessibilityLabel: "Rename feature"),
          keyedButton("delete-feature", "Delete", () -> perform(part.deleteStep(step.id, revision)), enabled,
          leadingIcon: IconName.Trash, accessibilityLabel: "Delete feature")], EditorStyles.actionRowStyle())));
    }
    final earlier = part.moveBlock(step.id, -1);
    final later = part.moveBlock(step.id, 1);
    rows.push(Keyed("order", Row([
      Keyed("earlier", explained(Button("Earlier", null,
        () -> perform(part.moveStep(step.id, -1, revision)), enabled && earlier == null), earlier)),
      Keyed("later", explained(Button("Later", null,
        () -> perform(part.moveStep(step.id, 1, revision)), enabled && later == null), later))
    ], EditorStyles.actionRowStyle())));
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
      rows.push(Keyed("sketch-heading", EditorStyles.sectionHeading("ACTIVE SKETCH", host.themeTokens())));
      rows.push(Keyed("sketch", Select<String>(options, selectedSketch.id, value -> {
        part.selectSketch(value);
        host.invalidateView();
      }, stretchWidthStyle(), enabled && !part.editingSketch, "Active sketch")));
      if (!part.editingSketch) {
        rows.push(keyedButton("edit-sketch", "Edit sketch", () -> {
          part.editActiveSketch();
          host.invalidateView();
        }, enabled, ButtonVariant.Primary));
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
    final subheadStyle = LayoutStyle {padding = Insets(0.0, 4.0, 0.0, 0.0)};
    function extrusion(operation:String, label:String):Keyed {
      final blocked = part.extrusionBlock(operation);
      return Keyed(operation, explained(Button(label, null, () -> {
        part.beginExtrusion(operation);
        host.invalidateView();
      }, enabled && blocked == null, operation == "pad" ? ButtonVariant.Primary : ButtonVariant.Secondary), blocked));
    }
    rows.push(Keyed("features-heading", EditorStyles.sectionHeading("FEATURES", tokens, subheadStyle)));
    rows.push(Keyed("extrude-actions", Row([extrusion("pad", "Pad"),
      extrusion("pocket", "Pocket"),
      keyedButton("open-2d-drawing", "2D Drawing", () -> {
        host.commands.execute("workspace.show.drawing");
        host.invalidateView();
      }, enabled && part.hasSolid)], EditorStyles.actionRowStyle())));
    if (part.canAddSheetBase()) {
      rows.push(keyedButton("sheet-base", "Sheet base (2 mm)", () -> {
        switch part.addSheetBase() {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        host.invalidateView();
      }, enabled));
    }
    if (part.isSheetPart) {
      rows.push(Keyed("sheet-heading", EditorStyles.sectionHeading("SHEET METAL", tokens, subheadStyle)));
      rows.push(Keyed("sheet-view-actions",
        Row([keyedButton("sheet-flat-toggle", part.sheetFlatView ? "Folded view" : "Flat pattern", () -> {
          part.setSheetFlatView(!part.sheetFlatView);
          host.invalidateView();
        }, enabled, part.sheetFlatView ? ButtonVariant.Primary : ButtonVariant.Secondary),
          keyedButton("sheet-flange", "Add flange", () -> {
        switch part.addSheetFlange() {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        host.invalidateView();
      }, enabled && part.canAddSheetFlange()),
        keyedButton("sheet-hem", "Add hem", () -> {
        switch part.addSheetHem() {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        host.invalidateView();
      }, enabled && part.canAddSheetFlange())], EditorStyles.actionRowStyle())));
      rows.push(Keyed("sheet-export-actions", Row([
        Keyed("sheet-export-dxf", CommandButton("scene.export-sheet-dxf", host.commands,
          variant: ButtonVariant.Secondary, displayLabel: "Export DXF")),
        Keyed("sheet-export-svg", CommandButton("scene.export-sheet-svg", host.commands,
          variant: ButtonVariant.Secondary, displayLabel: "Export SVG"))
      ], EditorStyles.actionRowStyle())));
    }
    final ready = scene.canCreateFaceSketch();
    final face = scene.pickedFaceInfo();
    function faceTools():Void {
      rows.push(Keyed("face-tools-heading", EditorStyles.sectionHeading("FACE TOOLS", tokens, subheadStyle)));
      rows.push(Keyed("face-tools", Row([keyedButton("sketch-on-face", "Sketch on face", () -> {
        scene.createFaceSketch();
        host.invalidateView();
      }, enabled && ready),
        keyedButton("hole", "Hole", () -> {
        part.beginHole();
        host.invalidateView();
      }, enabled && ready && face?.pointMm != null),
        keyedButton("face-datum-plane", "+ Offset plane", () -> {
        final idx = face?.index ?? -1;
        switch part.addFaceDatumPlane(idx, 10.0) {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        host.invalidateView();
      }, enabled && ready)], EditorStyles.actionRowStyle())));
    }
    // What a picked flat face is for comes before the tools that do not need one.
    if (ready) faceTools();
    function actions(key:String, kinds:Array<String>):Void {
      final operations:Array<Keyed> = [];
      for (kind in kinds) {
        if (part.canAddSolid(kind)) {
          final title = kind == "sweep" && part.hasSweepEdge() ? "Sweep edge" : PartSolidDraft.title(kind);
          operations.push(keyedButton(kind, title, () -> {
            part.beginSolid(kind);
            host.invalidateView();
          }, enabled));
        }
      }
      if (operations.length > 0) rows.push(Keyed(key, Row(operations, EditorStyles.actionRowStyle())));
    }
    actions("solid-actions", ["revolve", "boolean", "mirror"]);
    actions("profile-actions", ["sweep", "loft"]);
    actions("patterns", ["linearPattern", "circularPattern"]);
    actions("face-actions", ["shell", "draft"]);
    rows.push(Keyed("sketches-datums-heading",
      EditorStyles.sectionHeading("SKETCHES & DATUMS", tokens, subheadStyle)));
    rows.push(Keyed("sketch-planes",
      Row([for (plane in ["XY", "XZ", "YZ"]) keyedButton(plane, "Sketch " + plane, () -> {
        part.beginProfile(plane);
        host.invalidateView();
      }, enabled)], EditorStyles.actionRowStyle())));
    rows.push(Keyed("datum-planes",
      Row([for (plane in ["XY", "XZ", "YZ"]) keyedButton("datum-" + plane, "+ Plane " + plane, () -> {
        switch part.addDatumPlane(plane, 10.0) {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        host.invalidateView();
      }, enabled)], EditorStyles.actionRowStyle())));
    final datums = part.datumPlanes();
    if (datums.length > 0) {
      rows.push(Keyed("sketch-datum-planes",
        Row([for (datum in datums) keyedButton("sketch-datum-" + datum.id, "Sketch " + datum.label, () -> {
          part.beginDatumPlaneSketch(datum.id);
          host.invalidateView();
        }, enabled)], EditorStyles.actionRowStyle())));
    }
    rows.push(Keyed("path-planes", Row([for (plane in ["XY", "XZ", "YZ"]) keyedButton(plane, "Path " + plane, () -> {
      part.beginPath(plane);
      host.invalidateView();
    }, enabled)], EditorStyles.actionRowStyle())));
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
