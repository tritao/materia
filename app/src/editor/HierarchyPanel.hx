package app.editor;

import app.Main.ReferenceEditorApp;
import app.PartSolidDraft;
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
@:access(app.Main.ReferenceEditorApp) class HierarchyPanel {
  public static inline var SIMULATION_LOCK_HINT:String = "Simulation active. Press Stop to edit.";

  /** The least height the tree keeps above a part's tools: three rows. */
  static inline var PART_TREE_MIN_HEIGHT:Float = 84.0;

  /** The lock hint with the Stop it names beside it, for every panel a simulation locks. */
  public static function simulationLockHint(app:ReferenceEditorApp, context:BuildContext):View {
    final rowStyle = new LayoutStyle();
    rowStyle.width = LayoutAxis.stretch();
    rowStyle.childGap = 8.0;
    rowStyle.childAlignY = LayoutAlignmentY.Center;
    final textStyle = new LayoutStyle();
    textStyle.width = LayoutAxis.grow();
    // Its accessible name tells it from the toolbar's Stop, which is on screen at the same time.
    final stop = new Button("Stop", null, () -> _ = app.commands.execute("sim.stop"),
      (context.commandFlags(app.commands, "sim.stop") & 1) != 0, leadingIcon: IconName.Stop,
      accessibilityLabel: "Stop simulation");
    return new Row([
      new Keyed("hint", new Text(SIMULATION_LOCK_HINT, textStyle, app.appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))),
      new Keyed("stop", stop)
    ], rowStyle);
  }

  /** An icon-only scene action, explained on hover and keyboard focus with the key that runs it now. */
  static function iconAction(app:ReferenceEditorApp, commandId:String, icon:IconName, explanation:String):View {
    return new Tooltip(app.sceneAction(commandId, "", icon, [app.EditorStyles.ToolbarButton]),
      new Text(explanation + app.shortcutHint(commandId)), placement: TooltipPlacement.Below);
  }

  /** `button`, which says why on hover while `reason` keeps it off. */
  static function explained(button:Button, reason:Null<String>):View
    return reason == null ? button : new Tooltip(button, new Text(reason), placement: TooltipPlacement.Below);

  /** A text field where Enter runs `apply`, which keeps a refused text open with its reason, and Escape `cancel`. */
  static function submitField(text:String, label:String, editable:Bool, changed:String->Void, apply:Void->Void,
      cancel:Void->Void):View {
    var fieldStyle = new LayoutStyle();
    fieldStyle.width = LayoutAxis.stretch();
    return new RootModifier().on(UiEventKind.KeyDown, event -> {
      if (event.key != UiKey.Escape || !event.modifiers.isEmpty()) return;
      event.preventDefault();
      event.stopPropagation();
      cancel();
    }).modify(new TextField(text, changed, style: fieldStyle, label:, enabled: editable, onSubmit: _ -> apply()));
  }

  /**
   * Whether the row `key` or anything under it answers the search `text`, which is trimmed and in lower case. It reads
   * what the tree's own filter reads, except that the filter also keeps the selected row whatever it says.
   */
  static function matchesSearch(app:ReferenceEditorApp, key:String, text:String):Bool {
    final scene = app.scene;
    final tree = app.treeModel;
    function has(value:String):Bool return value.toLowerCase().indexOf(text) >= 0;
    if (has(tree.itemName(key))) return true;
    final item = scene.object(key);
    if (item != null) {
      if (has(tree.visibilityLabel(key)) || has(item.kind) || has(scene.objectDetail(key))) return true;
      for (index in 0...scene.cadFeatureCount(key)) if (has(scene.cadFeatureNameAt(key, index))) return true;
      final map = scene.sourceMap;
      if (map != null) for (feature in map.features)
        if ("project:" + feature.occurrence == key && has(feature.label)) return true;
    }
    for (child in tree.visibilityChildren(key)) if (matchesSearch(app, child, text)) return true;
    return false;
  }

  /** Retained by the observable scene and search fields; the tree tracks model fields for its own rows. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    var search = app.hierarchySearch;
    var addStyle = new LayoutStyle();
    addStyle.padding = new Insets(6.0, 8.0, 6.0, 8.0);
    addStyle.childGap = 5.0;
    var addButton = new Button("Add", addStyle, () -> {
      app.hierarchyAddVisible = true;
      app.invalidateView();
    }, null, ButtonVariant.Secondary, null, [app.EditorStyles.ToolbarButton], IconName.Plus, IconName.ChevronDown, null,
      null, null, null, null,
      null, event -> {
      var bounds = app.menuTriggerBounds(event);
      app.hierarchyAddX = Math.max(8.0, Math.min(app.viewportWidth - 228.0, bounds.x));
      app.hierarchyAddY = bounds.y + bounds.height + 4.0;
      app.hierarchyAddVisible = true;
      app.invalidateView();
    });
    var treeStyle = ReferenceEditorApp.fillStyle();
    treeStyle.padding = new Insets(10.0, 10.0, 10.0, 10.0);
    treeStyle.background = app.appearance.theme.tokens.surface;
    treeStyle.childGap = 6.0;
    var treeViewport = ReferenceEditorApp.fillStyle();
    if (app.scene.part != null) treeViewport.height = LayoutAxis.grow(PART_TREE_MIN_HEIGHT);
    // A search shows its own selection and expansion, as a tree of its own.
    var filtered = search != "";
    var treeController = filtered ? app.treeModel.filteredTreeController : app.treeModel.treeController;
    var tree = new TreeView(app.treeModel,
      treeViewport, app.treeModel.scrollController, 420.0, null, ["scene"], id -> {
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
    final part = app.scene.part;
    if (part != null) {
      // The tools, shown below the tree.
      final rows = [new Keyed("tools-heading", app.sectionHeading("PART TOOLS"))];
      final selectedSketch = part.activeSketch;
      final enabled = !app.documents.blocked() && !app.simulation.isActive();
      final focus = part.focusedStep;
      if (!part.editingFeature && !part.rolledBack && app.scene.selectedId == part.objectId
        && app.scene.selectedCadEdgeIndex >= 0 && part.hasSolid) {
        final project:app.HxdPartProject = part;
        function dress(kind:String):Void {
          project.beginEdgeSet(kind, app.scene.partEdgeIndices);
          app.invalidateView();
        }
        rows.push(new Keyed("edge-count",
          new Text(app.scene.partEdgeIndices.length + " selected • Ctrl+click to toggle")));
        rows.push(new Keyed("edge-actions", new Row([
          new Keyed("fillet", new Button("Fillet", null, () -> dress("fillet"), enabled)),
          new Keyed("chamfer", new Button("Chamfer", null, () -> dress("chamfer"), enabled))
        ])));
      }
      if (part.recovering) rows.push(new Keyed("recovery", app.sectionHeading("RECOVERY • ORIGINAL PRESERVED")));
      if (part.brokenPicks.length > 0)
        rows.push(new Keyed("broken", new Text("Unresolved picks • " + part.brokenPicks.length)));
      for (target in part.referenceTargets()) {
        final project:app.HxdPartProject = part;
        final owner = project.timeline.find(step -> step.id == target.owner);
        final title = part.failedStep == null
          ? "Replace " + target.label : (owner?.label ?? target.owner) + " • " + target.label;
        final repairStyle = new LayoutStyle();
        repairStyle.width = LayoutAxis.grow();
        // A narrow panel shortens the title; the tooltip then gives it whole.
        final repair = new Button(title, repairStyle, () -> {
          project.beginReferenceRepair(target.id);
          app.invalidateView();
        }, enabled, ellipsizeLabel: true);
        rows.push(new Keyed("replace-" + target.id,
          new Tooltip(repair, new Text(title), placement: TooltipPlacement.Below, fillAnchor: true,
          onlyWhenTruncated: true)));
      }
      if (part.failedStep != null && !part.editingFeature) {
        final project:app.HxdPartProject = part;
        rows.push(new Keyed("discard-failure", new Button("Discard failed edit", null, () -> {
          project.discardFailure();
          app.invalidateView();
        }, enabled)));
      }
      final trial = part.featureDraft;
      if (trial != null) {
        final project:app.HxdPartProject = part;
        final state:app.PartFeatureDraft = trial;
        final trialDoc = project.current.partDocument;
        final unit = trialDoc == null ? "mm" : trialDoc.part.length_unit;
        rows.push(new Keyed("edit-label", app.sectionHeading(focus == null ? "ADD • " + (state.solid == null
          ? state.input.kind : PartSolidDraft.title(state.input.kind)) : "EDIT • " + focus.label)));
        function queue():Void {
          state.queue(haxeon.platform.app.PlatformClock.now());
          app.invalidateView();
        }
        function apply():Void {
          _ = project.applyFeature();
          app.invalidateView();
        }
        function cancel():Void {
          project.cancelFeature();
          app.invalidateView();
        }
        function field(text:String, label:String, editable:Bool, changed:String->Void):View
          return submitField(text, label, editable, changed, apply, cancel);
        final change = state.replacement;
        if (change != null) {
          if (change.picking) {
            final edge = change.repair.edge;
            final lost = change.repair.target;
            final owner = project.timeline.find(step -> step.id == lost.owner);
            rows.push(new Keyed("repair-help", new Text((edge ? "Pick an edge for " : "Pick a flat face for ")
              + (owner?.label ?? lost.owner) + " • " + lost.label)));
            rows.push(new Keyed("repair-preview", new Button("Preview replacement", null, () -> {
              project.previewReplacement();
              app.invalidateView();
            }, enabled && (edge ? app.scene.selectedCadEdgeIndex >= 0 : app.scene.pickedFace != null))));
          } else {
            if (state.validSource == null) rows.push(new Keyed("staged",
              new Text("Staged • choose next repair above")));
            rows.push(new Keyed("repair-again", new Button("Pick again", null, () -> {
              project.repickReference();
              app.invalidateView();
            }, enabled)));
          }
        }
        final size = state.length;
        final picks = size?.picks;
        if (picks != null) {
          if (part.pickingEdges) {
            rows.push(new Keyed("pick-help", new Text("Click edges to add or remove")));
            rows.push(new Keyed("preview-edges",
              new Button("Preview edges (" + app.scene.partEdgeIndices.length + ")", null, () -> {
                project.previewEdges();
                app.invalidateView();
              }, enabled && app.scene.partEdgeIndices.length > 0)));
          } else rows.push(new Keyed("edit-edges", new Button("Edit edges (" + picks.indices.length + ")", null, () -> {
            project.editEdges();
            app.invalidateView();
          }, enabled)));
        }
        if (size != null && !part.pickingEdges) {
          final draft:app.PartLengthDraft = size;
          final label = draft.label + " (" + unit + ")";
          rows.push(new Keyed("trial-label", new Text(label)));
          rows.push(new Keyed("trial-depth", field(draft.text, label, enabled, text -> {
            draft.setInput(text, draft.reversed);
            queue();
          })));
          if (draft.canReverse) rows.push(new Keyed("reverse",
            new Button(draft.reversed ? "Use forward direction" : "Reverse direction",
            null, () -> {
              project.previewLength(draft.text, !draft.reversed);
              app.invalidateView();
            }, enabled)));
        }
        final solid = state.solid;
        if (solid != null) {
          final style = new LayoutStyle();
          style.width = haxeon.ui.LayoutAxis.stretch();
          final sections = solid.sections;
          if (sections != null) {
            final loft:app.PartLoftSections = sections;
            rows.push(new Keyed("section-hint",
              new Text(loft.editable ? "Pick a used section to swap" : "Sections driven by HXD")));
            final options = [for (item in loft.options) new SelectOption<String>(item.value, item.label, item.value)];
            final sectionRow = new LayoutStyle();
            final sectionStyle = new LayoutStyle();
            sectionStyle.width = haxeon.ui.LayoutAxis.grow();
            sectionRow.width = haxeon.ui.LayoutAxis.stretch();
            sectionRow.childGap = 6;
            sectionRow.childAlignY = haxeon.ui.LayoutStyle.LayoutAlignmentY.Center;
            for (index => id in loft.values) {
              final label = "Section " + (index + 1);
              rows.push(new Keyed("section-" + index, new Row([new Keyed("order", new Text("" + (index + 1))),
                new Keyed("profile", new Select<String>(options, id, value -> {
                  loft.choose(index, value);
                  queue();
                }, sectionStyle, enabled && loft.editable, label)),
                  new Keyed("remove", new Button("−", null, () -> {
                loft.remove(index);
                queue();
              }, enabled && loft.editable && loft.values.length > 2))], sectionRow)));
            }
            rows.push(new Keyed("more", new Button("Add section", null, () -> {
              loft.add();
              queue();
            }, enabled && loft.editable && loft.values.length < loft.options.length)));
          }
          final path = solid.pathLabel;
          if (path != null) rows.push(new Keyed("path", new Text("Edge on " + path)));
          if (solid.kind == "sweep") rows.push(new Keyed("alignment", new Text("Place the section on the guide")));
          for (pick in solid.choices) {
            rows.push(new Keyed("label-" + pick.key, new Text(pick.label)));
            final options = [for (item in pick.options) new SelectOption<String>(item.value, item.label, item.value)];
            rows.push(new Keyed("choice-" + pick.key, new Select<String>(options, pick.value, value -> {
              pick.value = value;
              queue();
            }, style, enabled && pick.editable, pick.label)));
          }
          for (dimension in solid.dimensions) {
            rows.push(new Keyed("label-" + dimension.key, new Text(dimension.label)));
            rows.push(new Keyed("field-" + dimension.key,
              field(dimension.text, dimension.label, enabled && dimension.editable, text -> {
                dimension.text = text;
                queue();
              })));
          }
        }
        final drilling = state.hole;
        if (drilling != null) {
          final hole:app.PartHoleDraft = drilling;
          final selectStyle = new LayoutStyle();
          selectStyle.width = haxeon.ui.LayoutAxis.stretch();
          rows.push(new Keyed("style", new Select<String>([
            new SelectOption<String>("plain", "Plain", "plain"),
            new SelectOption<String>("counterbore", "Counterbore", "counterbore"),
            new SelectOption<String>("countersink", "Countersink", "countersink")
          ], hole.style, value -> {
            hole.style = value;
            queue();
          }, selectStyle, enabled && hole.styleEditable, "Hole style")));
          rows.push(new Keyed("mode", new Select<String>([
            new SelectOption<String>("through-all", "Through all", "through-all"),
            new SelectOption<String>("blind", "Blind", "blind")
          ], hole.mode, value -> {
            hole.mode = value;
            queue();
          }, selectStyle, enabled && hole.modeEditable, "Depth mode")));
          for (dimension in hole.fields) if (hole.visible(dimension.key)) {
            final label = dimension.label + " (" + (dimension.key == "included_angle" ? "deg" : unit) + ")";
            rows.push(new Keyed(dimension.key + "-label", new Text(label)));
            rows.push(new Keyed(dimension.key, field(dimension.text, label, enabled && dimension.editable, text -> {
              dimension.text = text;
              queue();
            })));
          }
        }
        rows.push(new Keyed("finish", new Row([
          new Keyed("apply", new Button("Apply", null, apply,
            enabled && (state.pending || state.validSource != null), ButtonVariant.Primary)),
          new Keyed("cancel", new Button("Cancel", null, cancel))
        ], ReferenceEditorApp.actionRowStyle())));
      }
      if (focus != null && !part.rolledBack && !part.editingFeature) {
        final step:cadkit.parametric.DocumentHxd.HxdTimelineStep = focus;
        final project:app.HxdPartProject = part;
        final revision = part.revision;
        final index = part.timeline.indexOf(step);
        function perform(result:Result<Bool, String>):Void {
          switch result {
            case Ok(_): app.invalidateView();
            case Err(reason): project.report(reason);
              app.invalidateView();
          }
        }
        rows.push(new Keyed("feature", app.sectionHeading(step.label)));
        // A sketch is edited by the one button under ACTIVE SKETCH.
        if (step.kind != "constrained" && part.canEditFeature(step))
          rows.push(new Keyed("edit-feature", new Button("Edit feature", null, () -> {
            project.beginFeature(index);
            app.invalidateView();
          }, enabled)));
        if (part.renaming) {
          function finish():Void {
            project.finishRename();
            app.invalidateView();
          }
          function cancel():Void {
            project.cancelRename();
            app.invalidateView();
          }
          rows.push(new Keyed("rename-field", new FocusedOnce(submitField(project.renameText, "Feature name", enabled,
            text -> project.renameText = text, finish, cancel), project.takeRenameFocus)));
          rows.push(new Keyed("rename-actions", new Row([
            new Keyed("apply", new Button("Rename", null, finish, enabled, ButtonVariant.Primary)),
            new Keyed("cancel", new Button("Cancel", null, cancel, accessibilityLabel: "Cancel rename"))
          ], ReferenceEditorApp.actionRowStyle())));
        } else rows.push(new Keyed("feature-actions",
          new Row([new Keyed("activation", new Button(step.active ? "Suppress" : "Restore", null,
          () -> perform(part.toggleStep(step.id, revision)), enabled)),
          new Keyed("rename", new Button("Rename", null, () -> {
            project.beginRename();
            app.invalidateView();
          }, enabled, accessibilityLabel: "Rename feature")),
            new Keyed("delete-feature", new Button("Delete", null,
            () -> perform(part.deleteStep(step.id, revision)), enabled, leadingIcon: IconName.Trash,
            accessibilityLabel: "Delete feature"))], ReferenceEditorApp.actionRowStyle())));
        final earlier = part.moveBlock(step.id, -1);
        final later = part.moveBlock(step.id, 1);
        rows.push(new Keyed("order", new Row([
          new Keyed("earlier", explained(new Button("Earlier", null,
            () -> perform(part.moveStep(step.id, -1, revision)), enabled && earlier == null), earlier)),
          new Keyed("later", explained(new Button("Later", null,
            () -> perform(part.moveStep(step.id, 1, revision)), enabled && later == null), later))
        ], ReferenceEditorApp.actionRowStyle())));
      }
      if (part.rolledBack) {
        rows.push(new Keyed("history", new Text("History preview • read only")));
        rows.push(new Keyed("end", new Button("Return to end", null, () -> {
          part.showStep(part.timeline.length - 1);
          app.invalidateView();
        }, enabled)));
      } else if (part.creatingSketch) {
        rows.push(new Keyed("new-face-sketch", new Text(selectedSketch?.openPath == true
          ? "Draw one open chain of lines and arcs" : selectedSketch?.onOutput == true
          ? "Draw a closed profile on the face" : "Draw a closed profile, then Apply and Pad")));
      } else if (selectedSketch != null) {
        final sketch:app.PartSketch = selectedSketch;
        final options = [for (node in part.sketches()) new SelectOption<String>(node.id, node.label, node.id)];
        rows.push(new Keyed("sketch-heading", app.sectionHeading("ACTIVE SKETCH")));
        final selectStyle = new LayoutStyle();
        selectStyle.width = haxeon.ui.LayoutAxis.stretch();
        rows.push(new Keyed("sketch", new Select<String>(options, sketch.id, value -> {
          part.selectSketch(value);
          app.invalidateView();
        }, selectStyle, enabled && !part.editingSketch, "Active sketch")));
        if (!part.editingSketch) rows.push(new Keyed("edit-sketch", new Button("Edit sketch", null, () -> {
          part.editActiveSketch();
          app.invalidateView();
        }, enabled, ButtonVariant.Primary)));
        else rows.push(new Keyed("draft", new Text(part.editingOnlyDimension
          ? "Enter to apply · Esc to cancel" : app.scene.sketchEditingDimension() != null
          ? "Enter to preview · Esc to stop typing" : "Apply to update the solid")));
      }
      if (!part.editingFeature && !part.rolledBack) {
        final project:app.HxdPartProject = part;
        function extrusion(operation:String, label:String):Keyed {
          final blocked = project.extrusionBlock(operation);
          return new Keyed(operation, explained(new Button(label, null, () -> {
            project.beginExtrusion(operation);
            app.invalidateView();
          }, enabled && blocked == null, operation == "pad" ? ButtonVariant.Primary : ButtonVariant.Secondary),
            blocked));
        }
        rows.push(new Keyed("extrude-actions", new Row([extrusion("pad", "Pad"), extrusion("pocket", "Pocket")],
          ReferenceEditorApp.actionRowStyle())));
        final ready = app.scene.canCreateFaceSketch();
        function faceTools():Void {
          rows.push(new Keyed("face-tools",
            new Row([new Keyed("sketch-on-face", new Button("Sketch on face", null, () -> {
              app.scene.createFaceSketch();
              app.invalidateView();
            }, enabled && ready)),
              new Keyed("hole", new Button("Hole", null, () -> {
            project.beginHole();
            app.invalidateView();
          }, enabled && ready && app.scene.pickedFace?.pointMm != null))], ReferenceEditorApp.actionRowStyle())));
        }
        // What a picked flat face is for comes before the tools that do not need one.
        if (ready) faceTools();
        function actions(key:String, kinds:Array<String>):Void {
          final operations:Array<Keyed> = [];
          for (kind in kinds) if (project.canAddSolid(kind))
            operations.push(new Keyed(kind, new Button(kind == "sweep"
            && project.hasSweepEdge() ? "Sweep edge" : PartSolidDraft.title(kind), null, () -> {
              project.beginSolid(kind);
              app.invalidateView();
            }, enabled)));
          if (operations.length > 0) rows.push(new Keyed(key,
            new Row(operations, ReferenceEditorApp.actionRowStyle())));
        }
        actions("solid-actions", ["revolve", "boolean", "mirror"]);
        actions("profile-actions", ["sweep", "loft"]);
        actions("patterns", ["linearPattern", "circularPattern"]);
        actions("face-actions", ["shell", "draft"]);
        final profiles:Array<Keyed> = [];
        for (plane in ["XY", "XZ", "YZ"])
          profiles.push(new Keyed(plane, new Button("Sketch " + plane, null, () -> {
            project.beginProfile(plane);
            app.invalidateView();
          }, enabled)));
        rows.push(new Keyed("sketch-planes", new Row(profiles, ReferenceEditorApp.actionRowStyle())));
        final planes:Array<Keyed> = [];
        for (plane in ["XY", "XZ", "YZ"])
          planes.push(new Keyed(plane, new Button("Path " + plane, null, () -> {
            project.beginPath(plane);
            app.invalidateView();
          }, enabled)));
        rows.push(new Keyed("path-planes", new Row(planes, ReferenceEditorApp.actionRowStyle())));
        if (!ready) {
          faceTools();
          rows.push(new Keyed("pick-face", new Text(app.scene.pickedFace == null
            ? "Select a flat face for more tools" : "The picked face is not flat • select a flat one for more tools")));
        }
      }
      final panel = [new Keyed("heading", app.sectionHeading("PART")), new Keyed("tree", tree)];
      // Outside the scrolled tools, so that a refused edit is never out of sight.
      if (part.sketchMessage != "") {
        final guidance = (part.recovering && trial == null)
          || (trial?.replacement?.picking == false && trial?.validSource == null);
        panel.push(new Keyed("dimension-error", guidance ? new Text(part.sketchMessage)
          : new Text(part.sketchMessage, null, context.theme.tokens.danger)));
      }
      final toolsStyle = new LayoutStyle();
      toolsStyle.width = LayoutAxis.stretch();
      toolsStyle.childGap = 6.0;
      // Keeps the controls clear of the scrollbar.
      toolsStyle.padding = new Insets(0.0, 0.0, 12.0, 0.0);
      // As tall as the tools, and scrolled only when the panel is too short for them and the tree.
      final toolsViewport = new LayoutStyle();
      toolsViewport.width = LayoutAxis.grow();
      toolsViewport.height = LayoutAxis.fit();
      // The scrollbar shows without hovering: it is all that tells of the tools below the panel's edge.
      panel.push(new Keyed("tools", new ScrollView(new Column(rows, toolsStyle), toolsViewport, label: "Part tools",
        scrollbarVisibility: ScrollbarVisibility.Always)));
      return new Column(panel, treeStyle);
    }
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("SCENE"))];
    if (app.simulation.isActive()) rows.push(new Keyed("simulation-hint",
      simulationLockHint(app, context)));
    function setSearch(value:String):Void {
      app.hierarchySearch = value;
      app.treeModel.setFilter(value);
      app.invalidateView();
    }
    rows.push(new Keyed("actions", new Row([
      new Keyed("add", addButton),
      new Keyed("duplicate", iconAction(app, "scene.duplicate", IconName.Copy, "Duplicate the selected object")),
      new Keyed("delete", iconAction(app, "scene.delete", IconName.Trash, "Delete the selected object"))
    ], ReferenceEditorApp.actionRowStyle())));
    rows.push(new Keyed("search", new SearchField(search, setSearch, null, "Search objects...")));
    final searchText = search.trim().toLowerCase();
    if (searchText != "") {
      final tokens = app.appearance.theme.tokens;
      var found = false;
      for (key in app.treeModel.visibilityChildren("scene")) if (matchesSearch(app, key, searchText)) {
        found = true;
        break;
      }
      // The tree would still list the selected row here, as if it had been found.
      if (!found) {
        rows.push(new Keyed("no-matches", new Text("No matching objects", null, tokens.textSecondary)));
        // The field's own clear button is already named "Clear search".
        rows.push(new Keyed("clear-search", new Button("Clear search", null, () -> setSearch(""),
          accessibilityLabel: "Clear search and show all objects")));
        return new Column(rows, treeStyle);
      }
      final selected = app.treeModel.selectionKey();
      if (selected != "scene" && !matchesSearch(app, selected, searchText)) rows.push(new Keyed("selection-note",
        new Text("The selected row is also listed, but does not match.", null, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
    }
    rows.push(new Keyed(filtered ? "filtered-tree" : "tree", new HierarchyTreeView(tree, () -> {
      // The scene's selection, which the tree follows: a click has already moved it before the tree builds again.
      var selected = app.treeModel.selectionKey();
      if (selected != "scene" && !app.documents.blocked()) app.treeModel.toggleVisibility(selected);
    })));
    return new Column(rows, treeStyle);
  }

}

/** A field that takes the keyboard on the first build for which `wanted` holds. */
private class FocusedOnce implements View {
  final field:View;
  final wanted:Void->Bool;

  public function new(field:View, wanted:Void->Bool) {
    this.field = field;
    this.wanted = wanted;
  }

  public function build(context:BuildContext):ViewRoot {
    final root = field.build(context);
    if (wanted()) context.requestFocusAfterLayout(root.id);
    return root;
  }
}
