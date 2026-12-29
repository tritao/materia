package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.ui.EditorStyles;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.sheetmetal.FlatBend;
import materia.cad.ui.CadObjectKinds.CadObjectSceneSurface;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.material.MaterialDef;
import materia.material.MaterialLibrary;
import materia.spatial.Radians;
import std.collections.ReadonlyArray;

/** CAD, sheet-metal, sketch, and reference-repair rows contributed to the Inspector by `CadWorkbench`. */
class CadInspectorSections {
  public static function formatBendTable(bends:ReadonlyArray<FlatBend>):Array<String> {
    final lines:Array<String> = ["Bend · direction · angle (deg) · radius (mm) · allowance (mm) · length (mm)"];
    for (bend in bends) {
      lines.push("B" + bend.id + " · " + (bend.up() ? "up" : "down") + " · "
        + '${Radians.of(bend.angle).toDegrees().value.roundTo(2)}' + " · "
        + '${bend.innerRadius.roundTo(2)}' + " · "
        + '${bend.allowance.roundTo(2)}' + " · "
        + '${bend.length().roundTo(2)}');
    }
    return lines;
  }

  public static function selectedObjectRows(host:WorkbenchHost, selected:SceneItemView,
      ?customMaterials:ReadonlyArray<MaterialDef>):Array<Keyed> {
    final scene = CadSceneSurfaces.of(host.sceneSurface) as? CadObjectSceneSurface;
    if (scene == null) return [];
    final rows:Array<Keyed> = [];
    appendSheetAuthoring(scene, customMaterials, rows);
    appendSketchAndReferenceStatus(host, scene, selected, rows);
    return rows;
  }

  static function sceneAction(host:WorkbenchHost, commandId:String, label:String,
      icon:Null<IconName>):CommandButton {
    return CommandButton(commandId, host.commands, variant: commandId == "scene.apply-sketch"
      ? ButtonVariant.Primary : ButtonVariant.Secondary, displayLabel: label, leadingIcon: icon);
  }

  static function appendSheetAuthoring(scene:CadObjectSceneSurface, customMaterials:Null<ReadonlyArray<MaterialDef>>,
      rows:Array<Keyed>):Void {
    if (!scene.canCreateExtrusion() && !scene.canCreateSheetFlange()) return;
    final input = scene.sheetAuthoring;
    final entries:Array<{key:String, label:String, read:() -> String, write:(String) -> Void}> = [];
    if (scene.canCreateExtrusion()) {
      final grades = MaterialLibrary.sheetMaterials();
      if (customMaterials != null) {
        for (grade in customMaterials) {
          if (grade.sheet != null) grades.push(grade);
        }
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

  static function appendSketchAndReferenceStatus(host:WorkbenchHost, scene:CadObjectSceneSurface,
      selected:SceneItemView, rows:Array<Keyed>):Void {
    if (scene.hasSelectedSheetFeature()) {
      rows.push(Keyed("sheet-bend-table",
        EditorStyles.textLines(formatBendTable(scene.selectedSheetBends()))));
    }
    if (scene.hasActiveSketchEdit()) {
      final summary = scene.sketchEditSummary();
      if (summary != null) rows.push(Keyed("sketch-draft-status", Text(summary)));
      final sketchTools:Array<Keyed> = [];
      if (scene.canAddSketchDraftRectangle()) {
        sketchTools.push(Keyed("add-rectangle",
          sceneAction(host, "scene.add-sketch-rectangle", "Add rectangle", IconName.Plus)));
      }
      if (scene.canClearSketchDraft()) {
        sketchTools.push(Keyed("clear-sketch",
          sceneAction(host, "scene.clear-sketch-draft", "Clear sketch", IconName.Close)));
      }
      if (sketchTools.length > 0) {
        rows.push(Keyed("sketch-draft-tools",
          Row(sketchTools, EditorStyles.actionRowStyle())));
      }
      rows.push(Keyed("sketch-draft-actions", Row([
        Keyed("apply", sceneAction(host, "scene.apply-sketch", "Apply sketch", IconName.Save)),
        Keyed("cancel", sceneAction(host, "scene.cancel-sketch", "Cancel", IconName.Close))
      ], EditorStyles.actionRowStyle())));
    } else if (scene.canBeginSelectedSketchEdit()) {
      rows.push(Keyed("sketch-edit-action",
        sceneAction(host, "scene.edit-sketch", "Edit sketch", IconName.Inspect)));
    }
    // An edit waiting for the user to say which element a reference means (TN7).
    final pending = scene.pendingReferenceChoice();
    if (pending != null) {
      rows.push(Keyed("pending-choice-status", Text(pending.message)));
      for (candidate in 0...pending.candidates.length) {
        rows.push(Keyed("pending-choice-" + candidate,
          Button("Use " + pending.candidates[candidate], null, () -> {
            host.runSceneEdit("Could not apply the edit",
              () -> scene.resolvePendingReferenceChoice(candidate));
          })));
      }
      rows.push(Keyed("pending-choice-cancel", Button("Keep the previous model", null, () -> {
        scene.cancelPendingReferenceChoice();
      })));
    }
    // References that need a look (TN5): what each lost, with a button per element it could mean now.
    final referenceIssues = scene.selectedReferenceIssues();
    for (issue in referenceIssues) {
      final key = "reference-" + issue.index;
      rows.push(Keyed(key + "-status", Text(issue.message)));
      for (candidate in 0...issue.candidates.length) {
        final referenceIndex = issue.index;
        rows.push(Keyed(key + "-candidate-" + candidate,
          Button("Use " + issue.candidates[candidate], null, () -> {
            host.runSceneEdit("Could not repair reference",
              () -> scene.repairSelectedReference(referenceIndex, candidate));
          })));
      }
      if (issue.pickable) {
        final pickedIndex = issue.index;
        rows.push(Keyed(key + "-picked", Button("Use the selected " + issue.kind, null, () -> {
          host.runSceneEdit("Could not repair reference",
            () -> scene.repairSelectedReferenceWithPick(pickedIndex));
        })));
      }
    }
    final supportStatus = scene.selectedSketchSupportStatus();
    if (supportStatus != null) {
      if (referenceIssues.length == 0) rows.push(Keyed("sketch-support-status", Text(supportStatus)));
      if (scene.canRepairSelectedSketchSupportFace()) {
        rows.push(Keyed("repair-sketch-support",
          sceneAction(host, "scene.repair-sketch-support-face", "Repair support face", IconName.Inspect)));
      }
    }
    final pickedLabel = scene.selectedElementLabel();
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
