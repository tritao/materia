package app.editor;

import app.Main.ReferenceEditorApp;
import cadkit.ui.PartSolidDraft;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.icons.IconName;
import haxeon.ui.style.StyleEnvironment.ScrollbarVisibility;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.SearchField;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/** Hierarchy dock panel. */
class HierarchyPanel {
  public static inline final SIMULATION_LOCK_HINT:String = "Simulation active. Press Stop to edit.";

  /** The least height the tree keeps above a part's tools: three rows. */
  static inline final PART_TREE_MIN_HEIGHT:Float = 84.0;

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

  /** The lock hint with the Stop it names beside it, for every panel a simulation locks. */
  public static function simulationLockHint(app:ReferenceEditorApp, context:BuildContext):View {
    final rowStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      childGap = 8.0,
      childAlignY = LayoutAlignmentY.Center
    };
    final textStyle = LayoutStyle {width = LayoutAxis.grow()};
    // Its accessible name tells it from the toolbar's Stop, which is on screen at the same time.
    final stop = Button("Stop", null, () -> _ = app.commands.execute("sim.stop"),
      (context.commandFlags(app.commands, "sim.stop") & 1) != 0, leadingIcon: IconName.Stop,
      accessibilityLabel: "Stop simulation");
    return Row([
      Keyed("hint", Text(SIMULATION_LOCK_HINT, textStyle, app.appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))),
      Keyed("stop", stop)
    ], rowStyle);
  }

  /** An icon-only scene action, explained on hover and keyboard focus with the key that runs it now. */
  static function iconAction(app:ReferenceEditorApp, commandId:String, icon:IconName, explanation:String):View {
    return Tooltip(app.sceneAction(commandId, "", icon, [app.core.ui.EditorStyles.ToolbarButton]),
      Text(explanation + app.shortcutHint(commandId)), placement: TooltipPlacement.Below);
  }

  /** `button`, which says why on hover while `reason` keeps it off. */
  internal static function explained(button:Button, reason:Null<String>):View
    return reason == null ? button : Tooltip(button, Text(reason), placement: TooltipPlacement.Below);

  /** A text field where Enter runs `apply`, which keeps a refused text open with its reason, and Escape `cancel`. */
  static function submitField(text:String, label:String, editable:Bool, changed:(String) -> Void, apply:() -> Void,
      cancel:() -> Void):View {
    return RootModifier().on(UiEventKind.KeyDown, event -> {
      if (event.key != UiKey.Escape || !event.modifiers.isEmpty()) return;
      event.preventDefault();
      event.stopPropagation();
      cancel();
    }).modify(TextField(text, changed, style: stretchWidthStyle(), label:, enabled: editable,
      onSubmit: _ -> apply()));
  }

  /**
   * Whether the row `key` or anything under it answers the search `text`, which is trimmed and in lower case. It reads
   * what the tree's own filter reads, except that the filter also keeps the selected row whatever it says.
   */
  static function matchesSearch(app:ReferenceEditorApp, key:String, text:String):Bool {
    final scene = app.scene;
    final tree = app.treeModel;
    function has(value:String):Bool return value.toLowerCase().contains(text);
    if (has(tree.itemName(key))) return true;
    final item = scene.object(key);
    if (item != null) {
      if (has(tree.visibilityLabel(key)) || has(item.kind) || has(scene.objectDetail(key))) return true;
      for (index in 0...scene.cadFeatureCount(key)) {
        if (has(scene.cadFeatureNameAt(key, index))) return true;
      }
      final map = scene.sourceMap;
      if (map != null) {
        for (feature in map.features) {
          if (app.session.assemblySceneId(feature.occurrence) == key && has(feature.label)) return true;
        }
      }
    }
    for (child in tree.visibilityChildren(key)) {
      if (matchesSearch(app, child, text)) return true;
    }
    return false;
  }

  static function buildTreeView(app:ReferenceEditorApp, search:String):TreeView {
    final treeViewport = ReferenceEditorApp.fillStyle();
    if (app.scene.part != null) treeViewport.height = LayoutAxis.grow(PART_TREE_MIN_HEIGHT);
    // A search shows its own selection and expansion, as a tree of its own.
    final treeController = search != "" ? app.treeModel.filteredTreeController : app.treeModel.treeController;
    final tree = TreeView(app.treeModel, treeViewport, app.treeModel.scrollController, 420.0, null, ["scene"], id -> {
      app.treeModel.selectKey(id);
      app.log("Selected " + id);
      app.invalidateView();
    }, id -> {
      app.treeModel.selectKey(id);
      app.commands.execute("scene.frame-selected");
      app.log("Framed " + id);
    }, null, null, onItemContextMenu: (id, event) -> {
      app.treeModel.selectKey(id);
      app.hierarchyMenuX = Math.max(8.0, Math.min(app.viewportWidth - 228.0, event.x));
      app.hierarchyMenuY = Math.max(8.0, Math.min(app.viewportHeight - 280.0, event.y));
      app.hierarchyMenuVisible = true;
      app.invalidateView();
    }, onItemRename: app.startRename, treeController:,
      // The tree follows the scene's selection: it opens the path to it and scrolls it into view when it moves.
      selectedPath: app.treeModel.selectionPath());
    app.treeModel.canChangeVisibility = () -> !app.documents.blocked();
    app.treeModel.onVisibilityChanged = app.invalidateView;
    return tree;
  }

  static function appendEdgeSelection(app:ReferenceEditorApp, part:cadkit.ui.HxonPartProject, enabled:Bool,
      rows:Array<Keyed>):Void {
    if (part.editingFeature || part.rolledBack || app.scene.selectedId != part.objectId
      || app.scene.selectedCadEdgeIndex < 0 || !part.hasSolid) {
      return;
    }
    function dress(kind:String):Void {
      part.beginEdgeSet(kind, app.scene.partEdgeIndices);
      app.invalidateView();
    }
    rows.push(keyedText("edge-count", app.scene.partEdgeIndices.length + " selected • Ctrl+click to toggle"));
    rows.push(Keyed("edge-actions", Row([
      keyedButton("fillet", "Fillet", () -> dress("fillet"), enabled),
      keyedButton("chamfer", "Chamfer", () -> dress("chamfer"), enabled)
    ])));
  }

  static function appendReferenceRepairs(app:ReferenceEditorApp, part:cadkit.ui.HxonPartProject, enabled:Bool,
      rows:Array<Keyed>):Void {
    if (part.recovering) rows.push(Keyed("recovery", app.sectionHeading("RECOVERY • ORIGINAL PRESERVED")));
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
        app.invalidateView();
      }, enabled, ellipsizeLabel: true);
      rows.push(Keyed("replace-" + target.id,
        Tooltip(repair, Text(title), placement: TooltipPlacement.Below, fillAnchor: true,
        onlyWhenTruncated: true)));
    }
    if (part.failedStep != null && !part.editingFeature) {
      rows.push(keyedButton("discard-failure", "Discard failed edit", () -> {
        part.discardFailure();
        app.invalidateView();
      }, enabled));
    }
  }

  static function appendLoftSections(loft:cadkit.ui.PartLoftSections, enabled:Bool, queue:() -> Void,
      rows:Array<Keyed>):Void {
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

  static function appendSolidDraft(solid:PartSolidDraft, enabled:Bool, queue:() -> Void,
      field:(String, String, Bool, String -> Void) -> View, rows:Array<Keyed>):Void {
    final style = stretchWidthStyle();
    final sections = solid.sections;
    if (sections != null) appendLoftSections(sections, enabled, queue, rows);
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

  static function appendHoleDraft(hole:cadkit.ui.PartHoleDraft, unit:String, enabled:Bool, queue:() -> Void,
      field:(String, String, Bool, String -> Void) -> View, rows:Array<Keyed>):Void {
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
        final label = dimension.label + " (" + (dimension.key == "included_angle" ? "deg" : unit) + ")";
        rows.push(keyedText(dimension.key + "-label", label));
        rows.push(Keyed(dimension.key, field(dimension.text, label, enabled && dimension.editable, text -> {
          dimension.text = text;
          queue();
        })));
      }
    }
  }

  static function appendFeatureDraft(app:ReferenceEditorApp, part:cadkit.ui.HxonPartProject,
      state:cadkit.ui.PartFeatureDraft,
      focus:Null<cadkit.parametric.DocumentHxon.HxonTimelineStep>, enabled:Bool, rows:Array<Keyed>):Void {
    final trialDoc = part.current.partDocument;
    final unit = trialDoc == null ? "mm" : trialDoc.part.length_unit;
    rows.push(Keyed("edit-label", app.sectionHeading(if (focus == null) "ADD • " + (if (state.solid == null)
      state.input.kind else PartSolidDraft.title(state.input.kind)) else "EDIT • " + focus.label)));
    function queue():Void {
      state.queue(haxeon.platform.app.PlatformClock.now());
      app.invalidateView();
    }
    function apply():Void {
      _ = part.applyFeature();
      app.invalidateView();
    }
    function cancel():Void {
      part.cancelFeature();
      app.invalidateView();
    }
    function field(text:String, label:String, editable:Bool, changed:(String) -> Void):View
      return submitField(text, label, editable, changed, apply, cancel);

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
          app.invalidateView();
        }, enabled && (edge ? app.scene.selectedCadEdgeIndex >= 0 : app.scene.pickedFace != null)));
      } else {
        if (state.validSource == null) rows.push(keyedText("staged", "Staged • choose next repair above"));
        rows.push(keyedButton("repair-again", "Pick again", () -> {
          part.repickReference();
          app.invalidateView();
        }, enabled));
      }
    }
    final size = state.length;
    final picks = size?.picks;
    if (picks != null) {
      if (part.pickingEdges) {
        rows.push(keyedText("pick-help", "Click edges to add or remove"));
        rows.push(keyedButton("preview-edges", "Preview edges (" + app.scene.partEdgeIndices.length + ")", () -> {
          part.previewEdges();
          app.invalidateView();
        }, enabled && app.scene.partEdgeIndices.length > 0));
      } else {
        rows.push(keyedButton("edit-edges", "Edit edges (" + picks.indices.length + ")", () -> {
          part.editEdges();
          app.invalidateView();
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
            app.invalidateView();
          }, enabled));
      }
    }
    final solid = state.solid;
    if (solid != null) appendSolidDraft(solid, enabled, queue, field, rows);
    final hole = state.hole;
    if (hole != null) appendHoleDraft(hole, unit, enabled, queue, field, rows);
    rows.push(Keyed("finish", Row([
      keyedButton("apply", "Apply", apply, enabled && (state.pending || state.validSource != null),
        ButtonVariant.Primary),
      keyedButton("cancel", "Cancel", cancel)
    ], ReferenceEditorApp.actionRowStyle())));
  }

  static function appendFocusStep(app:ReferenceEditorApp, part:cadkit.ui.HxonPartProject,
      step:cadkit.parametric.DocumentHxon.HxonTimelineStep, enabled:Bool, rows:Array<Keyed>):Void {
    final revision = part.revision;
    final index = part.timeline.indexOf(step);
    function perform(result:Result<Bool, String>):Void {
      switch result {
        case Ok(_): app.invalidateView();
        case Err(reason):
          part.report(reason);
          app.invalidateView();
      }
    }
    rows.push(Keyed("feature", app.sectionHeading(step.label)));
    // A sketch is edited by the one button under ACTIVE SKETCH.
    if (step.kind != "constrained" && part.canEditFeature(step)) {
      rows.push(keyedButton("edit-feature", "Edit feature", () -> {
        part.beginFeature(index);
        app.invalidateView();
      }, enabled));
    }
    if (part.renaming) {
      function finish():Void {
        part.finishRename();
        app.invalidateView();
      }
      function cancel():Void {
        part.cancelRename();
        app.invalidateView();
      }
      rows.push(Keyed("rename-field", FocusedOnce(submitField(part.renameText, "Feature name", enabled,
        text -> part.renameText = text, finish, cancel), part.takeRenameFocus)));
      rows.push(Keyed("rename-actions", Row([
        keyedButton("apply", "Rename", finish, enabled, ButtonVariant.Primary),
        keyedButton("cancel", "Cancel", cancel, accessibilityLabel: "Cancel rename")
      ], ReferenceEditorApp.actionRowStyle())));
    } else {
      rows.push(Keyed("feature-actions",
        Row([keyedButton("activation", step.active ? "Suppress" : "Restore",
        () -> perform(part.toggleStep(step.id, revision)), enabled),
        keyedButton("rename", "Rename", () -> {
          part.beginRename();
          app.invalidateView();
        }, enabled, accessibilityLabel: "Rename feature"),
          keyedButton("delete-feature", "Delete", () -> perform(part.deleteStep(step.id, revision)), enabled,
          leadingIcon: IconName.Trash, accessibilityLabel: "Delete feature")], ReferenceEditorApp.actionRowStyle())));
    }
    final earlier = part.moveBlock(step.id, -1);
    final later = part.moveBlock(step.id, 1);
    rows.push(Keyed("order", Row([
      Keyed("earlier", explained(Button("Earlier", null,
        () -> perform(part.moveStep(step.id, -1, revision)), enabled && earlier == null), earlier)),
      Keyed("later", explained(Button("Later", null,
        () -> perform(part.moveStep(step.id, 1, revision)), enabled && later == null), later))
    ], ReferenceEditorApp.actionRowStyle())));
  }

  static function appendSketchSection(app:ReferenceEditorApp, part:cadkit.ui.HxonPartProject, enabled:Bool,
      rows:Array<Keyed>):Void {
    final selectedSketch = part.activeSketch;
    if (part.rolledBack) {
      rows.push(keyedText("history", "History preview • read only"));
      rows.push(keyedButton("end", "Return to end", () -> {
        part.showStep(part.timeline.length - 1);
        app.invalidateView();
      }, enabled));
    } else if (part.creatingSketch) {
      rows.push(keyedText("new-face-sketch",
        if (selectedSketch?.openPath == true) "Draw one open chain of lines and arcs" else if (selectedSketch?.onOutput
        == true) "Draw a closed profile on the face" else "Draw a closed profile, then Apply and Pad"));
    } else if (selectedSketch != null) {
      final options = [for (node in part.sketches()) SelectOption<String>(node.id, node.label, node.id)];
      rows.push(Keyed("sketch-heading", app.sectionHeading("ACTIVE SKETCH")));
      rows.push(Keyed("sketch", Select<String>(options, selectedSketch.id, value -> {
        part.selectSketch(value);
        app.invalidateView();
      }, stretchWidthStyle(), enabled && !part.editingSketch, "Active sketch")));
      if (!part.editingSketch) {
        rows.push(keyedButton("edit-sketch", "Edit sketch", () -> {
          part.editActiveSketch();
          app.invalidateView();
        }, enabled, ButtonVariant.Primary));
      }
      else {
        rows.push(keyedText("draft", if (part.editingOnlyDimension) "Enter to apply · Esc to cancel" else if (app.scene
          .sketchEditingDimension() != null) "Enter to preview · Esc to stop typing" else "Apply to update the solid"));
      }
    }
  }

  static function appendPartActions(app:ReferenceEditorApp, part:cadkit.ui.HxonPartProject, enabled:Bool,
      rows:Array<Keyed>):Void {
    function extrusion(operation:String, label:String):Keyed {
      final blocked = part.extrusionBlock(operation);
      return Keyed(operation, explained(Button(label, null, () -> {
        part.beginExtrusion(operation);
        app.invalidateView();
      }, enabled && blocked == null, operation == "pad" ? ButtonVariant.Primary : ButtonVariant.Secondary), blocked));
    }
    rows.push(Keyed("extrude-actions", Row([extrusion("pad", "Pad"), extrusion("pocket", "Pocket"),
      keyedButton("open-2d-drawing", "2D Drawing", () -> {
        app.commands.execute("workspace.show.drawing");
        app.invalidateView();
      }, enabled && part.hasSolid)], ReferenceEditorApp.actionRowStyle())));
    if (part.canAddSheetBase()) {
      rows.push(keyedButton("sheet-base", "Sheet base (2 mm)", () -> {
        switch part.addSheetBase() {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        app.invalidateView();
      }, enabled));
    }
    if (part.isSheetPart) {
      rows.push(Keyed("sheet-heading", app.sectionHeading("SHEET METAL")));
      rows.push(Keyed("sheet-view-actions",
        Row([keyedButton("sheet-flat-toggle", part.sheetFlatView ? "Folded view" : "Flat pattern", () -> {
          part.setSheetFlatView(!part.sheetFlatView);
          app.invalidateView();
        }, enabled, part.sheetFlatView ? ButtonVariant.Primary : ButtonVariant.Secondary),
          keyedButton("sheet-flange", "Add flange", () -> {
        switch part.addSheetFlange() {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        app.invalidateView();
      }, enabled && part.canAddSheetFlange()),
        keyedButton("sheet-hem", "Add hem", () -> {
        switch part.addSheetHem() {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        app.invalidateView();
      }, enabled && part.canAddSheetFlange())], ReferenceEditorApp.actionRowStyle())));
      rows.push(Keyed("sheet-export-actions", Row([
        Keyed("sheet-export-dxf", app.sceneAction("scene.export-sheet-dxf", "Export DXF", null)),
        Keyed("sheet-export-svg", app.sceneAction("scene.export-sheet-svg", "Export SVG", null))
      ], ReferenceEditorApp.actionRowStyle())));
    }
    final ready = app.scene.canCreateFaceSketch();
    function faceTools():Void {
      rows.push(Keyed("face-tools", Row([keyedButton("sketch-on-face", "Sketch on face", () -> {
        app.scene.createFaceSketch();
        app.invalidateView();
      }, enabled && ready),
        keyedButton("hole", "Hole", () -> {
        part.beginHole();
        app.invalidateView();
      }, enabled && ready && app.scene.pickedFace?.pointMm != null),
        keyedButton("face-datum-plane", "+ Offset plane", () -> {
        final idx = app.scene.pickedFace?.index ?? -1;
        switch part.addFaceDatumPlane(idx, 10.0) {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        app.invalidateView();
      }, enabled && ready)], ReferenceEditorApp.actionRowStyle())));
    }
    // What a picked flat face is for comes before the tools that do not need one.
    if (ready) faceTools();
    function actions(key:String, kinds:Array<String>):Void {
      final operations:Array<Keyed> = [];
      for (kind in kinds) {
        if (part.canAddSolid(kind)) {
          operations.push(keyedButton(kind, kind == "sweep" && part.hasSweepEdge() ? "Sweep edge"
            : PartSolidDraft.title(kind), () -> {
              part.beginSolid(kind);
              app.invalidateView();
            }, enabled));
        }
      }
      if (operations.length > 0) rows.push(Keyed(key, Row(operations, ReferenceEditorApp.actionRowStyle())));
    }
    actions("solid-actions", ["revolve", "boolean", "mirror"]);
    actions("profile-actions", ["sweep", "loft"]);
    actions("patterns", ["linearPattern", "circularPattern"]);
    actions("face-actions", ["shell", "draft"]);
    rows.push(Keyed("sketch-planes",
      Row([for (plane in ["XY", "XZ", "YZ"]) keyedButton(plane, "Sketch " + plane, () -> {
        part.beginProfile(plane);
        app.invalidateView();
      }, enabled)], ReferenceEditorApp.actionRowStyle())));
    rows.push(Keyed("datum-planes",
      Row([for (plane in ["XY", "XZ", "YZ"]) keyedButton("datum-" + plane, "+ Plane " + plane, () -> {
        switch part.addDatumPlane(plane, 10.0) {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        app.invalidateView();
      }, enabled)], ReferenceEditorApp.actionRowStyle())));
    final datums = part.datumPlanes();
    if (datums.length > 0) {
      rows.push(Keyed("sketch-datum-planes",
        Row([for (datum in datums) keyedButton("sketch-datum-" + datum.id, "Sketch " + datum.label, () -> {
          part.beginDatumPlaneSketch(datum.id);
          app.invalidateView();
        }, enabled)], ReferenceEditorApp.actionRowStyle())));
    }
    rows.push(Keyed("path-planes",
      Row([for (plane in ["XY", "XZ", "YZ"]) keyedButton(plane, "Path " + plane, () -> {
        part.beginPath(plane);
        app.invalidateView();
      }, enabled)], ReferenceEditorApp.actionRowStyle())));
    if (!ready) {
      faceTools();
      rows.push(keyedText("pick-face", app.scene.pickedFace == null
        ? "Select a flat face for more tools" : "The picked face is not flat • select a flat one for more tools"));
    }
  }

  static function buildPartPanel(app:ReferenceEditorApp, context:BuildContext, part:cadkit.ui.HxonPartProject,
      tree:TreeView, treeStyle:LayoutStyle):View {
    final rows = [Keyed("tools-heading", app.sectionHeading("PART TOOLS"))];
    final enabled = !app.documents.blocked() && !app.simulation.isActive();
    final focus = part.focusedStep;
    appendEdgeSelection(app, part, enabled, rows);
    appendReferenceRepairs(app, part, enabled, rows);
    final trial = part.featureDraft;
    if (trial != null) appendFeatureDraft(app, part, trial, focus, enabled, rows);
    if (focus != null && !part.rolledBack && !part.editingFeature) appendFocusStep(app, part, focus, enabled, rows);
    appendSketchSection(app, part, enabled, rows);
    if (!part.editingFeature && !part.rolledBack) appendPartActions(app, part, enabled, rows);

    final panel = [Keyed("heading", app.sectionHeading("PART")), Keyed("tree", tree)];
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

  static function buildScenePanel(app:ReferenceEditorApp, context:BuildContext, search:String, tree:TreeView,
      treeStyle:LayoutStyle):View {
    final addStyle = LayoutStyle {padding = Insets(6.0, 8.0, 6.0, 8.0), childGap = 5.0};
    final addButton = Button("Add", addStyle, () -> {
      app.hierarchyAddVisible = true;
      app.invalidateView();
    }, null, ButtonVariant.Secondary, null, [app.core.ui.EditorStyles.ToolbarButton], IconName.Plus,
      IconName.ChevronDown,
      null, null, null, null, null, null, event -> {
      final bounds = app.menuTriggerBounds(event);
      app.hierarchyAddX = Math.max(8.0, Math.min(app.viewportWidth - 228.0, bounds.x));
      app.hierarchyAddY = bounds.y + bounds.height + 4.0;
      app.hierarchyAddVisible = true;
      app.invalidateView();
    });
    final rows:Array<Keyed> = [Keyed("heading", app.sectionHeading("SCENE"))];
    if (app.simulation.isActive()) rows.push(Keyed("simulation-hint", simulationLockHint(app, context)));
    function setSearch(value:String):Void {
      app.hierarchySearch = value;
      app.treeModel.setFilter(value);
      app.invalidateView();
    }
    rows.push(Keyed("actions", Row([
      Keyed("add", addButton),
      Keyed("duplicate", iconAction(app, "scene.duplicate", IconName.Copy, "Duplicate the selected object")),
      Keyed("delete", iconAction(app, "scene.delete", IconName.Trash, "Delete the selected object"))
    ], ReferenceEditorApp.actionRowStyle())));
    rows.push(Keyed("search", SearchField(search, setSearch, null, "Search objects...")));
    final searchText = search.trim().toLowerCase();
    if (searchText != "") {
      final tokens = app.appearance.theme.tokens;
      var found = false;
      for (key in app.treeModel.visibilityChildren("scene")) {
        if (matchesSearch(app, key, searchText)) {
          found = true;
          break;
        }
      }
      // The tree would still list the selected row here, as if it had been found.
      if (!found) {
        rows.push(Keyed("no-matches", Text("No matching objects", null, tokens.textSecondary)));
        // The field's own clear button is already named "Clear search".
        rows.push(keyedButton("clear-search", "Clear search", () -> setSearch(""),
          accessibilityLabel: "Clear search and show all objects"));
        return Column(rows, treeStyle);
      }
      final selected = app.treeModel.selectionKey();
      if (selected != "scene" && !matchesSearch(app, selected, searchText)) {
        rows.push(Keyed("selection-note",
          Text("The selected row is also listed, but does not match.", null, tokens.textSecondary,
          TextStyleOverride.text(Length.px(12.0)))));
      }
    }
    rows.push(Keyed(search != "" ? "filtered-tree" : "tree", HierarchyTreeView(tree, () -> {
      // The scene's selection, which the tree follows: a click has already moved it before the tree builds again.
      final selected = app.treeModel.selectionKey();
      if (selected != "scene" && !app.documents.blocked()) app.treeModel.toggleVisibility(selected);
    })));
    return Column(rows, treeStyle);
  }

  /** Retained by the observable scene and search fields; the tree tracks model fields for its own rows. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    final search = app.hierarchySearch;
    final treeStyle = ReferenceEditorApp.fillStyle();
    treeStyle.padding = Insets(10.0, 10.0, 10.0, 10.0);
    treeStyle.background = app.appearance.theme.tokens.surface;
    treeStyle.childGap = 6.0;
    final tree = buildTreeView(app, search);
    final part = app.scene.part;
    if (part != null) return buildPartPanel(app, context, part, tree, treeStyle);
    return buildScenePanel(app, context, search, tree, treeStyle);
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
