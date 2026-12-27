package app.editor.cad;

import app.Main.ReferenceEditorApp;
import app.core.ui.EditorStyles;
import app.model.SceneCadFeatures;
import app.model.SceneReferenceRepair;
import app.ui.EditorScene.EditorSceneObject;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materialkit.MaterialLibrary;

/** CAD, sheet-metal, sketch, and reference-repair rows contributed to the Inspector by `CadWorkbench`. */
class CadInspectorSections {
  public static function selectedObjectRows(app:ReferenceEditorApp, selected:EditorSceneObject):Array<Keyed> {
    final rows:Array<Keyed> = [];
    appendSheetAuthoring(app, rows);
    appendSketchAndReferenceStatus(app, selected, rows);
    return rows;
  }

  static function appendSheetAuthoring(app:ReferenceEditorApp, rows:Array<Keyed>):Void {
    final scene = app.scene;
    final session = app.session;
    if (!scene.canCreateExtrusion() && !SceneCadFeatures.canCreateSheetFlange(scene)) return;
    final input = scene.sheetAuthoring;
    final entries:Array<{key:String, label:String, read:() -> String, write:(String) -> Void}> = [];
    if (scene.canCreateExtrusion()) {
      final grades = MaterialLibrary.sheetMaterials();
      for (grade in session.customMaterials) {
        if (grade.sheet != null) grades.push(grade);
      }
      final options = [for (grade in grades) SelectOption<String>(grade.id, grade.name, grade.id)];
      // Without this the list would show its first grade as if it were chosen.
      if ([for (grade in grades) if (grade.id == input.materialId) grade].length == 0) {
        options.unshift(SelectOption<String>("unlisted",
          input.materialId == "" ? "Choose a sheet grade" : "Other: " + input.materialId, input.materialId));
      }
      rows.push(Keyed("sheet-material-select",
        Select<String>(options, input.materialId, value -> {
          input.materialId = value;
          input.kFactor = "";
        }, LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(32)},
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
    final fieldStyle = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(32)};
    for (entry in entries) {
      rows.push(Keyed("sheet-input-" + entry.key, TextField(entry.read(), entry.write, fieldStyle,
        label: entry.label)));
    }
  }

  static function appendSketchAndReferenceStatus(app:ReferenceEditorApp, selected:EditorSceneObject,
      rows:Array<Keyed>):Void {
    final scene = app.scene;
    if (SceneCadFeatures.selectedSheetFeature(scene) != null) {
      rows.push(Keyed("sheet-bend-table",
        EditorStyles.textLines(SceneCadFeatures.formatBendTable(SceneCadFeatures.selectedSheetBends(scene)))));
    }
    if (scene.hasActiveSketchEdit()) {
      final summary = scene.sketchEditSummary();
      if (summary != null) rows.push(Keyed("sketch-draft-status", Text(summary)));
      final sketchTools:Array<Keyed> = [];
      if (scene.canAddSketchDraftRectangle()) {
        sketchTools.push(Keyed("add-rectangle",
          app.sceneAction("scene.add-sketch-rectangle", "Add rectangle", IconName.Plus)));
      }
      if (scene.canClearSketchDraft()) {
        sketchTools.push(Keyed("clear-sketch",
          app.sceneAction("scene.clear-sketch-draft", "Clear sketch", IconName.Close)));
      }
      if (sketchTools.length > 0) {
        rows.push(Keyed("sketch-draft-tools",
          Row(sketchTools, EditorStyles.actionRowStyle())));
      }
      rows.push(Keyed("sketch-draft-actions", Row([
        Keyed("apply", app.sceneAction("scene.apply-sketch", "Apply sketch", IconName.Save)),
        Keyed("cancel", app.sceneAction("scene.cancel-sketch", "Cancel", IconName.Close))
      ], EditorStyles.actionRowStyle())));
    } else if (scene.canBeginSelectedSketchEdit()) {
      rows.push(Keyed("sketch-edit-action",
        app.sceneAction("scene.edit-sketch", "Edit sketch", IconName.Inspect)));
    }
    // An edit waiting for the user to say which element a reference means (TN7).
    final pending = SceneReferenceRepair.pendingReferenceChoice(scene);
    if (pending != null) {
      rows.push(Keyed("pending-choice-status", Text(pending.message)));
      for (candidate in 0...pending.candidates.length) {
        rows.push(Keyed("pending-choice-" + candidate,
          Button("Use " + pending.candidates[candidate], null, () -> {
            app.runSceneEdit("Could not apply the edit",
              () -> SceneReferenceRepair.resolvePendingReferenceChoice(app.scene, candidate));
          })));
      }
      rows.push(Keyed("pending-choice-cancel", Button("Keep the previous model", null, () -> {
        SceneReferenceRepair.cancelPendingReferenceChoice(app.scene);
      })));
    }
    // References that need a look (TN5): what each lost, with a button per element it could mean now.
    final referenceIssues = SceneReferenceRepair.selectedReferenceIssues(scene);
    for (issue in referenceIssues) {
      final key = "reference-" + issue.index;
      rows.push(Keyed(key + "-status", Text(issue.message)));
      for (candidate in 0...issue.candidates.length) {
        final referenceIndex = issue.index;
        rows.push(Keyed(key + "-candidate-" + candidate,
          Button("Use " + issue.candidates[candidate], null, () -> {
            app.runSceneEdit("Could not repair reference",
              () -> SceneReferenceRepair.repairSelectedReference(app.scene, referenceIndex, candidate));
          })));
      }
      if (issue.pickable) {
        final pickedIndex = issue.index;
        rows.push(Keyed(key + "-picked", Button("Use the selected " + issue.kind, null, () -> {
          app.runSceneEdit("Could not repair reference",
            () -> SceneReferenceRepair.repairSelectedReferenceWithPick(app.scene, pickedIndex));
        })));
      }
    }
    final supportStatus = SceneReferenceRepair.selectedSketchSupportStatus(scene);
    if (supportStatus != null) {
      if (referenceIssues.length == 0) rows.push(Keyed("sketch-support-status", Text(supportStatus)));
      if (SceneReferenceRepair.canRepairSelectedSketchSupportFace(scene)) {
        rows.push(Keyed("repair-sketch-support",
          app.sceneAction("scene.repair-sketch-support-face", "Repair support face", IconName.Inspect)));
      }
    }
    final pickedLabel = SceneReferenceRepair.selectedElementLabel(scene);
    if (pickedLabel != null) rows.push(Keyed("picked-element", Text(pickedLabel)));
    if (scene.isCadPart(selected.id) && scene.hasCadOutput(selected.id)) {
      rows.push(Keyed("face-selection",
        Text(if (scene.selectedCadEdgeIndex >= 0) "Selected edge " + (scene.selectedCadEdgeIndex + 1)
        else if (scene.selectedCadFaceIndex < 0) "Click a CAD face or edge to select it" else if (selected.kind
        == "cad-plate") "Selected face " + (scene.selectedCadFaceIndex + 1)
        + " · Add hole uses the picked location" else "Selected face " + (scene.selectedCadFaceIndex + 1))));
    }
    if (selected.kind == "cad-preview" && scene.selectedCadEdgeIndex >= 0) {
      rows.push(Keyed("edge-selection",
        Text("Selected edge " + (scene.selectedCadEdgeIndex + 1))));
    }
  }
}
