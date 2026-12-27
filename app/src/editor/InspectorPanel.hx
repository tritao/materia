package app.editor;

import app.Main.ReferenceEditorApp;
import app.editor.chrome.StyledBox;
import app.ui.EditorScene.EditorSceneObject;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materialkit.MaterialLibrary;

/** Selected-object inspector dock panel delegating domain-specific views to `EditorDomain` and `Workbench` hooks. */
class InspectorPanel {
  /** Base padded surface layout shared by domain and workbench inspector views. */
  internal static function contentStyle(app:ReferenceEditorApp):LayoutStyle {
    final style = ReferenceEditorApp.fillStyle();
    style.padding = new Insets(10.0, 10.0, 10.0, 10.0);
    style.background = app.appearance.theme.tokens.surface;
    return style;
  }

  static function buildGroupSection(app:ReferenceEditorApp, groupKey:String,
      group:{label:String, path:String, kind:String, count:Int, shown:Int}, style:LayoutStyle):View {
    final editable = !app.documents.blocked();
    final noun = group.kind.toLowerCase();
    final shown = app.treeModel.visibilityState(groupKey).own;
    final visibility = new Button(shown ? "Hide " + noun : "Show " + noun, null, () -> {
      if (!app.documents.blocked()) app.treeModel.toggleVisibility(groupKey);
    }, editable);
    final isolate = new Button("Isolate " + noun, null, () -> {
      if (!app.documents.blocked()) app.treeModel.isolateSelected();
    }, editable);
    final rows:Array<Keyed> = [
      new Keyed("heading", app.sectionHeading(group.label)),
      new Keyed("assembly-summary",
        new Text(group.kind + " · " + group.count + " part occurrences · " + group.shown + " shown")),
      new Keyed("assembly-path", new Text(group.path == "" ? "Root assembly" : group.path)),
      new Keyed("frame", app.sceneAction("scene.frame-selected", "Frame " + noun, null)),
      new Keyed("visibility", visibility),
      new Keyed("isolate", isolate)
    ];
    return scrollingRows(rows, style);
  }

  static function appendSheetAuthoring(app:ReferenceEditorApp, rows:Array<Keyed>):Void {
    final scene = app.scene;
    final session = app.session;
    if (!scene.canCreateExtrusion() && !scene.canCreateSheetFlange()) return;
    final input = scene.sheetAuthoring;
    final entries:Array<{key:String, label:String, read:() -> String, write:(String) -> Void}> = [];
    if (scene.canCreateExtrusion()) {
      final grades = MaterialLibrary.sheetMaterials();
      for (grade in session.customMaterials) {
        if (grade.sheet != null) grades.push(grade);
      }
      final options = [for (grade in grades) new SelectOption<String>(grade.id, grade.name, grade.id)];
      // Without this the list would show its first grade as if it were chosen.
      if ([for (grade in grades) if (grade.id == input.materialId) grade].length == 0) {
        options.unshift(new SelectOption<String>("unlisted",
          input.materialId == "" ? "Choose a sheet grade" : "Other: " + input.materialId, input.materialId));
      }
      rows.push(new Keyed("sheet-material-select",
        new Select<String>(options, input.materialId, value -> {
          input.materialId = value;
          input.kFactor = "";
        }, new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(32)},
          accessibilityLabel: "Sheet grade")));
      entries.push({
        key: "material",
        label: "Sheet material identity",
        read: () -> input.materialId,
        write: v -> input.materialId = v
      });
      entries.push({
        key: "thickness",
        label: "Thickness (mm)",
        read: () -> input.thickness,
        write: v -> input.thickness = v
      });
      entries.push({
        key: "k",
        label: "ANSI K factor override (blank uses sheet grade)",
        read: () -> input.kFactor,
        write: v -> input.kFactor = v
      });
      entries.push({
        key: "grain",
        label: "Rolling direction in sketch (deg)",
        read: () -> input.grainDegrees,
        write: v -> input.grainDegrees = v
      });
    } else {
      entries.push({
        key: "length",
        label: "Flange straight length (mm)",
        read: () -> input.length,
        write: v -> input.length = v
      });
      entries.push({
        key: "angle",
        label: "Signed bend angle (deg)",
        read: () -> input.angleDegrees,
        write: v -> input.angleDegrees = v
      });
      entries.push({
        key: "radius",
        label: "Inner radius (mm)",
        read: () -> input.radius,
        write: v -> input.radius = v
      });
    }
    final fieldStyle = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(32)};
    for (entry in entries) {
      rows.push(new Keyed("sheet-input-" + entry.key, new TextField(entry.read(), entry.write, fieldStyle,
        label: entry.label)));
    }
  }

  static function appendSketchAndReferenceStatus(app:ReferenceEditorApp, selected:EditorSceneObject,
      rows:Array<Keyed>):Void {
    final scene = app.scene;
    if (scene.selectedSheetFeature() != null) {
      rows.push(new Keyed("sheet-bend-table",
        ReferenceEditorApp.textLines(app.model.SceneCadFeatures.formatBendTable(scene.selectedSheetBends()))));
    }
    if (scene.hasActiveSketchEdit()) {
      final summary = scene.sketchEditSummary();
      if (summary != null) rows.push(new Keyed("sketch-draft-status", new Text(summary)));
      final sketchTools:Array<Keyed> = [];
      if (scene.canAddSketchDraftRectangle()) {
        sketchTools.push(new Keyed("add-rectangle",
          app.sceneAction("scene.add-sketch-rectangle", "Add rectangle", IconName.Plus)));
      }
      if (scene.canClearSketchDraft()) {
        sketchTools.push(new Keyed("clear-sketch",
          app.sceneAction("scene.clear-sketch-draft", "Clear sketch", IconName.Close)));
      }
      if (sketchTools.length > 0) {
        rows.push(new Keyed("sketch-draft-tools",
          new Row(sketchTools, ReferenceEditorApp.actionRowStyle())));
      }
      rows.push(new Keyed("sketch-draft-actions", new Row([
        new Keyed("apply", app.sceneAction("scene.apply-sketch", "Apply sketch", IconName.Save)),
        new Keyed("cancel", app.sceneAction("scene.cancel-sketch", "Cancel", IconName.Close))
      ], ReferenceEditorApp.actionRowStyle())));
    } else if (scene.canBeginSelectedSketchEdit()) {
      rows.push(new Keyed("sketch-edit-action",
        app.sceneAction("scene.edit-sketch", "Edit sketch", IconName.Inspect)));
    }
    // An edit waiting for the user to say which element a reference means (TN7).
    final pending = scene.pendingReferenceChoice();
    if (pending != null) {
      rows.push(new Keyed("pending-choice-status", new Text(pending.message)));
      for (candidate in 0...pending.candidates.length) {
        rows.push(new Keyed("pending-choice-" + candidate,
          new Button("Use " + pending.candidates[candidate], null, () -> {
            app.runSceneEdit("Could not apply the edit", () -> app.scene.resolvePendingReferenceChoice(candidate));
          })));
      }
      rows.push(new Keyed("pending-choice-cancel", new Button("Keep the previous model", null, () -> {
        app.scene.cancelPendingReferenceChoice();
      })));
    }
    // References that need a look (TN5): what each lost, with a button per element it could mean now.
    final referenceIssues = scene.selectedReferenceIssues();
    for (issue in referenceIssues) {
      final key = "reference-" + issue.index;
      rows.push(new Keyed(key + "-status", new Text(issue.message)));
      for (candidate in 0...issue.candidates.length) {
        final referenceIndex = issue.index;
        rows.push(new Keyed(key + "-candidate-" + candidate,
          new Button("Use " + issue.candidates[candidate], null, () -> {
            app.runSceneEdit("Could not repair reference",
              () -> app.scene.repairSelectedReference(referenceIndex, candidate));
          })));
      }
      if (issue.pickable) {
        final pickedIndex = issue.index;
        rows.push(new Keyed(key + "-picked", new Button("Use the selected " + issue.kind, null, () -> {
          app.runSceneEdit("Could not repair reference",
            () -> app.scene.repairSelectedReferenceWithPick(pickedIndex));
        })));
      }
    }
    final supportStatus = scene.selectedSketchSupportStatus();
    if (supportStatus != null) {
      if (referenceIssues.length == 0) rows.push(new Keyed("sketch-support-status", new Text(supportStatus)));
      if (scene.canRepairSelectedSketchSupportFace()) {
        rows.push(new Keyed("repair-sketch-support",
          app.sceneAction("scene.repair-sketch-support-face", "Repair support face", IconName.Inspect)));
      }
    }
    final pickedLabel = scene.selectedElementLabel();
    if (pickedLabel != null) rows.push(new Keyed("picked-element", new Text(pickedLabel)));
    if (scene.isCadPart(selected.id) && scene.hasCadOutput(selected.id)) {
      rows.push(new Keyed("face-selection",
        new Text(scene.selectedCadEdgeIndex >= 0 ? "Selected edge " + (scene.selectedCadEdgeIndex + 1)
        : scene.selectedCadFaceIndex < 0 ? "Click a CAD face or edge to select it" : selected.kind
        == "cad-plate" ? "Selected face " + (scene.selectedCadFaceIndex + 1) + " · Add hole uses the picked location"
        : "Selected face " + (scene.selectedCadFaceIndex + 1))));
    }
    if (selected.kind == "cad-preview" && scene.selectedCadEdgeIndex >= 0) {
      rows.push(new Keyed("edge-selection",
        new Text("Selected edge " + (scene.selectedCadEdgeIndex + 1))));
    }
  }

  static function appendKindCommands(app:ReferenceEditorApp, selected:EditorSceneObject, rows:Array<Keyed>):Void {
    final kindProvider = ObjectKindRegistry.find(selected.kind);
    if (kindProvider == null) return;
    final jobSteps:Array<Keyed> = [];
    for (commandId in kindProvider.commands(app.scene, selected.id)) {
      switch commandId {
        case "scene.create-sketch":
          rows.push(new Keyed("create-sketch", app.sceneAction(commandId, "Create sketch", IconName.Plus)));
        case "scene.create-face-sketch":
          rows.push(new Keyed("create-face-sketch", app.sceneAction(commandId, "Sketch on face", IconName.Plus)));
        case "scene.create-extrusion":
          rows.push(new Keyed("create-extrusion", app.sceneAction(commandId, "Extrude", IconName.Plus)));
        case "scene.create-sheet-base":
          rows.push(new Keyed("create-sheet-base", app.sceneAction(commandId, "Create sheet base", IconName.Plus)));
        case "scene.create-sheet-flange":
          rows.push(new Keyed("create-sheet-flange",
            app.sceneAction(commandId, "Create edge flange", IconName.Plus)));
        case "scene.export-sheet-dxf", "scene.export-sheet-svg":
          rows.push(new Keyed(commandId, app.sceneAction(commandId,
            commandId == "scene.export-sheet-dxf" ? "Export flat DXF" : "Export flat SVG", IconName.Save)));
        case "scene.roll-back-to-feature":
          rows.push(new Keyed("roll-back-to-feature",
            app.sceneAction(commandId, "Roll back to here", IconName.Undo)));
        case "scene.roll-forward":
          rows.push(new Keyed("roll-forward", app.sceneAction(commandId, "Roll forward", IconName.Redo)));
        case "scene.create-pocket":
          rows.push(new Keyed("create-pocket", app.sceneAction(commandId, "Pocket", IconName.Plus)));
        case "scene.create-vertical-fillet":
          rows.push(new Keyed("create-vertical-fillet",
            app.sceneAction(commandId, "Fillet vertical edges", IconName.Plus)));
        case "scene.worker-add-step":
          jobSteps.push(new Keyed("worker-add-step", app.sceneAction(commandId, "Add step", IconName.Plus)));
        case "scene.worker-remove-step":
          jobSteps.push(new Keyed("worker-remove-step", app.sceneAction(commandId, "Remove step", IconName.Close)));
        case "scene.worker-step-up":
          jobSteps.push(new Keyed("worker-step-up", app.sceneAction(commandId, "Move step up", IconName.ArrowUp)));
        case "scene.worker-step-down":
          jobSteps.push(new Keyed("worker-step-down",
            app.sceneAction(commandId, "Move step down", IconName.ArrowDown)));
        default:
      }
    }
    if (jobSteps.length > 0) {
      final stepStyle = ReferenceEditorApp.actionRowStyle();
      stepStyle.childGap = 6.0;
      stepStyle.rowGap = 6.0;
      rows.push(new Keyed("worker-steps", new Row(jobSteps, stepStyle)));
    }
  }

  static function buildSelectedObjectSection(app:ReferenceEditorApp, selected:EditorSceneObject, context:BuildContext,
      style:LayoutStyle):View {
    final scene = app.scene;
    final session = app.session;
    final simulation = app.simulation;
    final feature = scene.selectedFeatureKey;
    final modelKey = session.generation + ":" + selected.id.byteLength() + ":" + selected.id + ":"
      + (feature == null ? "-1:" : feature.byteLength() + ":" + feature);
    // The rows edit the selected object: they are made again only when the selection changes, so an equal
    // description keeps the inspector's body.
    var properties = app.sceneProperties;
    if (properties == null || app.inspectorSelectionRevision != scene.selectionRevision
      || app.scenePropertiesKey != modelKey) {
      properties = scene.properties();
      app.sceneProperties = properties;
      app.scenePropertiesKey = modelKey;
      app.inspectorSelectionRevision = scene.selectionRevision;
    }
    final propertyStyle = style;
    propertyStyle.height = LayoutAxis.fit();
    final widthClass = app.viewportWidth < 760.0 ? 0 : app.viewportWidth < 1180.0 ? 1 : 2;
    final ownership = session.scriptOwnership;
    final inspectorState = app.inspectorState(modelKey);
    final inspector = new PropertyInspector(properties, propertyStyle, null, null, inspectorState,
      "Selected object inspector",
      enabled: ownership == null && !simulation.isActive() && app.kinematicPreview == null
      && !(app.perspectiveViewport != null && app.perspectiveViewport.dragging()),
      labelWidth: widthClass == 0 ? 56.0 : widthClass == 1 ? 76.0 : 108.0,
      scrollable: false);
    app.sceneInspector = inspector;
    final rows:Array<Keyed> = [new Keyed("heading", new ObservableInspectorHeading(app, selected))];
    if (simulation.isActive()) {
      rows.push(new Keyed("simulation-hint",
        HierarchyPanel.simulationLockHint(app, context)));
    }
    final assembly = session.projectAssemblyDefinition;
    final instanceId = session.assemblyOccurrenceId(selected.id);
    if (assembly != null && instanceId != null) {
      final jointLines:Array<String> = [];
      for (joint in assembly.joints) {
        if (joint.parent == instanceId || joint.child == instanceId) {
          jointLines.push(joint.id
            + " · " + joint.type + " · " + joint.parentConnector + " → " + joint.childConnector);
        }
      }
      if (jointLines.length > 0) rows.push(new Keyed("assembly-joints", ReferenceEditorApp.textLines(jointLines)));
    }
    if (instanceId != null) {
      // When the part's mates leave it one turn or slide, offer the joint they amount to.
      final mateJoint = session.assemblyMateJoint(selected.id);
      final mateJointType = mateJoint?.type;
      if (session.assemblyPartStillFree(selected.id)) {
        rows.push(new Keyed("mate-freedom",
          new Text("Still free to move under its mates", null, app.appearance.theme.tokens.textSecondary,
          TextStyleOverride.text(Length.px(12.0)))));
      }
      if (mateJointType != null) {
        rows.push(new Keyed("convert-mates-to-joint",
          app.sceneAction("assembly.convert-to-joint", "Make " + mateJointType + " joint", IconName.Plus)));
      }
    }
    appendSheetAuthoring(app, rows);
    appendSketchAndReferenceStatus(app, selected, rows);
    appendKindCommands(app, selected, rows);
    if (ownership != null) {
      rows.push(new Keyed("origin",
        ReferenceEditorApp.textLines(["Script-owned"].concat(ownership.propertyOrigins(selected.id,
        ["position", "dimensions", "mass", "collisionEnabled", "dynamicBody", "visible"])))));
      rows.push(new Keyed("revert", new Button("Revert object overrides", null, () -> {
        if (ownership.revertTarget(selected.id)) app.refreshScriptMaterialization("Object overrides reverted");
      })));
    }
    // Each selected object has its own mount and keeps its state (`inspectorState`) when the selection moves away and back.
    rows.push(new Keyed("properties:" + modelKey, inspector));
    _ = addProjectSections(app, rows);
    return scrollingRows(rows, style, inspectorState.scroll);
  }

  /** Retained by the observable fields read by the inspector, domain, and workbench panels. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    _ = app.perspectiveViewport;
    for (domain in app.domains) {
      final view = domain.inspectorView(app, context);
      if (view != null) return view;
    }
    final workbenchView = app.session.workbenches().findInspectorView(app, context);
    if (workbenchView != null) return workbenchView;
    final style = contentStyle(app);
    final groupKey = app.treeModel.selectionKey();
    final group = app.treeModel.groupInfo(groupKey);
    if (group != null) return buildGroupSection(app, groupKey, group, style);
    final selected = app.scene.object(app.scene.selectedId);
    if (selected == null) {
      final emptyRows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("INSPECTOR"))];
      // The hint is for an Inspector with nothing else to show.
      if (!addProjectSections(app, emptyRows))
        emptyRows.push(new Keyed("hint", new Text("Select an object to edit its properties.")));
      return scrollingRows(emptyRows, style);
    }
    return buildSelectedObjectSection(app, selected, context, style);
  }

  /** Adds the project's own panel and workbench footer sections, each below a divider. */
  static function addProjectSections(app:ReferenceEditorApp, rows:Array<Keyed>):Bool {
    var added = false;
    final projectPanel = app.projectUiPanel();
    if (projectPanel != null) {
      rows.push(new Keyed("project-ui-divider", sectionDivider(app)));
      rows.push(new Keyed("project-ui", projectPanel));
      added = true;
    }
    for (section in app.session.workbenches().collectInspectorFooterSections(app)) {
      rows.push(new Keyed(section.key + "-divider", sectionDivider(app)));
      rows.push(new Keyed(section.key, section.view));
      added = true;
    }
    return added;
  }

  /** A line with room above and below it, between two sections of the Inspector. */
  static function sectionDivider(app:ReferenceEditorApp):View {
    final style = new LayoutStyle {width = LayoutAxis.grow(), padding = new Insets(0.0, 12.0, 0.0, 12.0)};
    return new Column([
      new Keyed("line",
        new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), app.appearance.theme.tokens.border))
    ], style);
  }

  /** Metadata and property editors share one scroll document, so wrapping can grow naturally. */
  internal static function scrollingRows(rows:Array<Keyed>, style:LayoutStyle,
      ?controller:ScrollController):View {
    final contentStyle = style;
    contentStyle.height = LayoutAxis.fit();
    final viewportStyle = style;
    viewportStyle.padding = new Insets(0, 0, 0, 0);
    viewportStyle.childGap = 0;
    return new ScrollView(new Column(rows, contentStyle),
      viewportStyle, ScrollAxis.Vertical, controller);
  }
}

/** Rebuilds only the title when the selected object's label changes. */
private class ObservableInspectorHeading implements View {
  final app:ReferenceEditorApp;
  final selected:EditorSceneObject;

  public function new(app:ReferenceEditorApp, selected:EditorSceneObject) {
    this.app = app;
    this.selected = selected;
  }

  public function build(context:BuildContext):ViewRoot {
    final id = context.id("heading-root");
    return new Column([
      new Keyed("text", app.sectionHeading(selected.label))
    ]).buildWithId(context, id);
  }
}
