package app.editor;

import app.Main.ReferenceEditorApp;
import app.bim.ArchKitPanel;
import app.bim.SheetInspector;
import app.blueprint.BlueprintAssemblyExporter.BlueprintExportKind;
import app.blueprint.BlueprintScene;
import app.blueprint.RecipeInspector;
import app.blueprint.RecipeProject;
import app.blueprint.RecipeScene;
import app.cad.PartSolidDraft;
import app.editor.bim.AecDeliveryPanel;
import app.editor.blueprint.BlueprintInspectorPanel;
import app.editor.blueprint.FamilyPublishPanel;
import app.editor.blueprint.HxonSchemaInspector;
import app.editor.cad.AssemblyLinkInspector;
import app.editor.cad.FastenerInspector;
import app.editor.cad.InterferenceResults;
import app.editor.cad.MateInspector;
import app.editor.cad.PartInspector;
import app.editor.cad.PatternInspector;
import app.editor.cad.RelationsInspector;
import app.editor.cad.SheetWorkflowPanel;
import app.editor.chrome.StyledBox;
import app.editor.commands.AssemblyCommands;
import app.ui.EditorScene.EditorSceneObject;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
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

/** Selected-object inspector dock panel. */
class InspectorPanel {
  static function buildBlueprintSection(app:ReferenceEditorApp, blueprint:app.blueprint.BlueprintAssemblySession,
      groupKey:String,
      context:BuildContext, _style:LayoutStyle):View {
    final enabled = !app.documents.blocked() && !app.simulation.isActive();
    final targetId = app.session.selectedBlueprintTarget() ?? BlueprintScene.targetId(blueprint, groupKey);
    final onRetry = () -> {
      _ = app.session.retryBlueprintRegistry();
    };
    final onExport = (kind:BlueprintExportKind) -> AssemblyCommands.exportBlueprint(app, kind);
    if (targetId != null) {
      return BlueprintInspectorPanel.build(blueprint, targetId, context, enabled, onRetry, onExport);
    }
    return BlueprintInspectorPanel.buildAssemblyOverview(blueprint, context, enabled, onRetry, onExport);
  }

  static function buildPartSection(app:ReferenceEditorApp, part:app.cad.HxonPartProject, context:BuildContext,
      style:LayoutStyle):View {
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
    }
    else {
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

  static function buildMechanicalSection(app:ReferenceEditorApp, mechanical:app.blueprint.RecipeProject,
      groupKey:String,
      group:Null<{label:String, path:String, kind:String, count:Int, shown:Int}>, style:LayoutStyle):View {
    final scene = app.scene;
    final session = app.session;
    final selected = scene.object(scene.selectedId);
    final title = group != null ? group.label : selected == null ? "Mechanical assembly" : selected.label;
    final info = mechanical.current.lines().length
      + (session.canSaveAssembly() ? " BOM lines · Linked placements"
      : session.canSaveRecipeAssembly() ? " BOM lines" : " BOM lines · Read-only");
    final rows = [
      new Keyed("heading", app.sectionHeading(title)),
      new Keyed("recipe-summary", new Text(info))
    ];
    final assembly = mechanical.current.assembly;
    if (assembly != null && selected != null) {
      final path = mechanical.current.memberOf(scene.selectedId);
      final part = path == null ? null : assembly.occurrence(path).part;
      if (part != null) {
        rows.push(new Keyed("linked-quantity",
          new Text('Part #$part · Quantity in assembly: ${assembly.partQuantity(part)}')));
      }
    }
    _ = scene.contentRevision;
    function warning(key:String, message:Null<String>):Void {
      if (message != null) {
        rows.push(new Keyed(key, new Text(message, null, app.appearance.theme.tokens.danger,
          TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      }
    }
    warning("refresh-warning", session.assemblyRefreshError);
    warning("placement-warning", session.placementError);
    final insertion = session.activeInsertion();
    final advisory = session.placementReport;
    if (advisory != null) {
      InterferenceResults.appendPreview(rows, session, advisory, insertion,
        app.appearance.theme.tokens.danger);
    }
    if (insertion != null) {
      AssemblyLinkInspector.placement(rows, session, insertion, app.perspectiveViewport,
        key -> app.treeModel.selectKey(key),
        () -> app.session != session || app.documents.blocked());
      return scrollingRows(rows, style);
    }
    final member = mechanical.current.memberOf(scene.selectedId);
    if (componentRows(rows, app, mechanical, member)) return scrollingRows(rows, style);
    if (member != null && session.canSaveAssembly()) {
      MateInspector.appendFreedom(rows, mechanical.current.source,
        member);
    }
    AssemblyLinkInspector.append(rows, session, mechanical, groupKey, key -> app.treeModel.selectKey(key),
      () -> app.session != session || app.documents.blocked() || app.perspectiveViewport?.activeMatePick() != null
      || app.treeModel.selectionKey() != groupKey);
    if (session.canSaveAssembly()) {
      rows.push(new Keyed("concentric",
        app.sceneAction("assembly.mate-coaxial", "Concentric mate", null)));
    }
    final isStale = () -> app.session != session || app.documents.blocked();
    for (mate in mechanical.current.source.coaxialMates()) {
      if (scene.selectedId == RecipeScene.objectId(mate.child))
        MateInspector.appendConcentric(rows, session, mechanical, mate, isStale);
    }
    for (mate in mechanical.current.source.coaxialMates()) {
      if (scene.selectedId == RecipeScene.objectId(mate.child)) {
        final joint = mechanical.current.source.prismaticJoints().find(other -> other.mate.id == mate.id);
        if (joint != null) MateInspector.appendPrismatic(rows, session, mechanical, joint, isStale);
        else if (session.prismaticCandidate(RecipeScene.objectId(mate.child))?.id == mate.id) {
          rows.push(new Keyed("convert-mates-to-joint",
            app.sceneAction("assembly.convert-to-joint", "Make Prismatic joint", IconName.Plus)));
        }
        else if (session.canSaveAssembly() && mate.twist == null && mate.offset == null)
          rows.push(new Keyed("prismatic-hint", new Text("Set a twist to allow a prismatic joint")));
        final turn = mechanical.current.source.revoluteJoints().find(other -> other.mate.id == mate.id);
        if (turn != null) MateInspector.appendRevolute(rows, session, mechanical, turn, isStale);
        else if (session.revoluteCandidate(RecipeScene.objectId(mate.child))?.id == mate.id) {
          rows.push(new Keyed("convert-mates-to-joint",
            app.sceneAction("assembly.convert-to-joint", "Make Revolute joint", IconName.Plus)));
        }
      }
    }
    for (mate in mechanical.current.source.faceMates()) {
      if (scene.selectedId == RecipeScene.objectId(mate.child))
        MateInspector.append(rows, session, mechanical, mate, isStale, app.perspectiveViewport);
    }
    FastenerInspector.append(rows, session, mechanical, isStale);
    PatternInspector.append(rows, session, mechanical, groupKey, key -> app.treeModel.selectKey(key), isStale,
      () -> app.invalidateView());
    RelationsInspector.append(rows, session, mechanical, key -> app.treeModel.selectKey(key), isStale);
    if (session.canCheckInterference()) {
      rows.push(new Keyed("interference", app.sceneAction("assembly.check-interference", "Check interference", null)));
      InterferenceResults.append(rows, session, isStale, app.appearance.theme.tokens.danger);
    }
    rows.push(new Keyed("frame", app.sceneAction("scene.frame-selected", "Frame selection", null)));
    return scrollingRows(rows, style);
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
        if (joint.parent == instanceId
          || joint.child == instanceId) {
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

  /** Retained by the observable fields read by the inspector, sheet, and project panels. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    final architecture = app.session.architecture;
    if (architecture != null && architecture.tool == "Sheet") return SheetInspector.build(architecture, app.files);
    if (architecture != null) {
      return ArchKitPanel.build(app.session, false, () -> app.showDrawingPanel("hxon-source"),
        app.files, context.theme.tokens);
    }
    final openSite = app.session.site;
    if (openSite != null) {
      return AecDeliveryPanel.build(openSite.delivery, null, context.theme.tokens,
        app.session.path);
    }
    _ = app.perspectiveViewport;
    final style = ReferenceEditorApp.fillStyle();
    style.padding = new Insets(10.0, 10.0, 10.0, 10.0);
    style.background = app.appearance.theme.tokens.surface;
    final groupKey = app.treeModel.selectionKey();
    final blueprint = app.session.blueprintAssembly;
    if (blueprint != null) return buildBlueprintSection(app, blueprint, groupKey, context, style);
    final part = app.scene.part;
    if (part != null) return buildPartSection(app, part, context, style);
    final group = app.treeModel.groupInfo(groupKey);
    final mechanical = app.session.mechanical;
    if (mechanical != null) return buildMechanicalSection(app, mechanical, groupKey, group, style);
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

  /** Adds the project's own panel and its cutting plan, each below a divider. Returns whether there was either. */
  static function addProjectSections(app:ReferenceEditorApp, rows:Array<Keyed>):Bool {
    final projectPanel = app.projectUiPanel();
    if (projectPanel != null) {
      rows.push(new Keyed("project-ui-divider", sectionDivider(app)));
      rows.push(new Keyed("project-ui", projectPanel));
    }
    final sheetWorkflow = SheetWorkflowPanel.inspectorSection(app);
    if (sheetWorkflow != null) {
      rows.push(new Keyed("sheet-workflow-divider", sectionDivider(app)));
      rows.push(new Keyed("sheet-workflow", sheetWorkflow));
    }
    return projectPanel != null || sheetWorkflow != null;
  }

  /** A line with room above and below it, between two sections of the Inspector. */
  static function sectionDivider(app:ReferenceEditorApp):View {
    final style = new LayoutStyle {width = LayoutAxis.grow(), padding = new Insets(0.0, 12.0, 0.0, 12.0)};
    return new Column([
      new Keyed("line",
        new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), app.appearance.theme.tokens.border))
    ], style);
  }

  /** Only a directly authored recipe occurrence owns editable parameters. */
  static function componentRows(rows:Array<Keyed>, app:ReferenceEditorApp, project:RecipeProject,
      member:Null<String>):Bool {
    final session = app.session;
    final draft = session.recipeDraft;
    if (draft != null && !draft.live(session)) draft.cancel();
    if (member == null || !session.canSaveRecipeAssembly()) return false;
    final source = project.current.source;
    final block = source.document.byId(member);
    if (block == null || !source.binding.isMember(block.kind)) return false;
    function available():Bool return app.session == session && session.mechanical == project
      && project.current.source == source && project.current.memberOf(session.scene.selectedId) == member
      && !app.documents.blocked() && !app.simulation.isActive() && session.canSaveRecipeAssembly();
    if (draft == null || !draft.live(session)) {
      rows.push(new Keyed("edit-component", new Button("Edit component", null, () -> {
        if (available()) session.recipeDraft = new RecipeInspector(project, member);
      }, available())));
      return false;
    }
    final fields = draft.rows();
    if (fields.length > 0) {
      rows.push(new Keyed("component-fields",
        HxonSchemaInspector.render(fields, label: "Component parameters",
        style: new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit()},
        enabled: available(), labelWidth: 112.0, scrollable: false)));
    }
    function current():Bool return available() && session.recipeDraft == draft && draft.live(session);
    rows.push(new Keyed("component-apply", new Button("Apply", null, () -> {
      if (!current()) return;
      switch draft.apply() {
        case Rejected(reason): session.rejectEdit(reason);
        case Applied | Unchanged: session.recipeDraft = null;
        case Pending(_):
      }
    }, available() && draft.hasChanges())));
    rows.push(new Keyed("component-cancel", new Button("Cancel", null, () -> {
      if (!current()) return;
      draft.cancel();
      session.recipeDraft = null;
      session.placementError = null;
    }, available())));
    return true;
  }

  /** Metadata and property editors share one scroll document, so wrapping can grow naturally. */
  static function scrollingRows(rows:Array<Keyed>, style:LayoutStyle,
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
