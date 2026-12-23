package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** Object and CAD editing command registrations. */
@:access(app.Main.ReferenceEditorApp) class SceneObjectCommands {
  /** The step row selected in the tree (`occurrence#featureId`), or null when something else is. */
  static function selectedStep(app:ReferenceEditorApp):Null<String> {
    var key = app.treeModel == null ? null : app.treeModel.selectionKey();
    return key != null && key.startsWith("source:") ? key.substr("source:".length) : null;
  }

  /** Whether Delete applies to a building element. ArchitectureSession decides, and explains a refusal. */
  static function canDeleteBuildingElement(app:ReferenceEditorApp):Bool {
    final editing = app.session.architecture, viewport = app.perspectiveViewport;
    if (editing == null || app.documents.blocked() || (viewport != null && viewport.dragging())) return false;
    final key = app.scene.treeSelectionKey();
    return key.startsWith("hxd:") || key.startsWith("arch:space:") || editing.code.localRoom != "";
  }

  /** Deletes the selected building element, as the Inspector's Delete button does. */
  static function deleteBuildingElement(app:ReferenceEditorApp, editing:ArchitectureSession):Bool {
    final before = editing.plan;
    if (editing.tool != "Select") editing.setTool("Select");
    editing.deleteSelected();
    if (editing.plan != before) return true;
    // The plan that shows the refusal may be closed.
    if (editing.status != "") app.reportFailure(editing.status);
    return false;
  }

  public static function install(app:ReferenceEditorApp):Void {
    app.commands.register(new Command("scene.create", "Add rectangle", () -> {
      app.scene.createRectangle();

    }, null, () -> app.canEditObjects() && app.scene.canCreate()));
    app.commands.register(new Command("scene.create-part", "Add empty CAD part", () -> {
      app.runSceneEdit("Could not add CAD part", () -> app.scene.createCadPart());
    }, null, () -> app.canEditObjects() && app.scene.canCreate()));
    app.commands.register(new Command("scene.create-sketch", "Create constrained sketch", () -> {
      app.runSceneEdit("Could not create sketch", () -> app.scene.createSketch());
    }, null, () -> app.canEditObjects() && app.scene.canCreateSketch()));
    app.commands.register(new Command("scene.create-extrusion", "Extrude selected sketch", () -> {
      app.runSceneEdit("Could not create extrusion", () -> app.scene.createExtrusion());
    }, null, () -> app.canEditObjects() && app.scene.canCreateExtrusion()));
    app.commands.register(new Command("scene.create-sheet-base", "Create sheet base", () -> {
      app.runSceneEdit("Could not create sheet base",
        () -> app.scene.createSheetBase(app.scene.sheetAuthoring.stock(app.session.customMaterials)));
    }, null, () -> app.canEditObjects() && app.scene.canCreateExtrusion()));
    app.commands.register(new Command("scene.create-sheet-flange", "Create edge flange", () -> {
      var input = app.scene.sheetAuthoring;
      app.runSceneEdit("Could not create sheet flange",
        () -> app.scene.createSheetFlange(input.flangeLength(), input.flangeAngle(), input.flangeRadius()));
    }, null, () -> app.canEditObjects() && app.scene.canCreateSheetFlange()));
    for (format in ["dxf", "svg"]) {
      var extension = format;
      app.commands.register(new Command("scene.export-sheet-" + extension,
        "Export flat " + extension.toUpperCase(), () -> {
          var chooser = app.files;
          if (chooser == null) return;
          chooser.chooseExport("Export flat pattern", "Flat pattern." + extension, (path, error) -> {
            if (error != null) {
              app.reportFailure(error);
              return;
            }
            if (path == null) return;
            try {
              app.scene.exportSelectedSheet(path, extension == "svg");
              app.lastFailure = null;
            } catch (failure:Exception) app.reportFailure("Flat export failed: " + '$failure');
          });
        }, null, () -> app.files != null && app.scene.selectedSheetFeature() != null));
    }
    app.commands.register(new Command("scene.roll-back-to-feature", "Roll back to selected feature", () -> {
      final step = selectedStep(app);
      app.runSceneEdit("Could not roll back", () -> {
        var currentStep = step;
        return currentStep != null
          && app.scene.canRollBackToStep(currentStep) ? app.scene.rollBackToStep(currentStep)
          : app.scene.rollBackToSelectedFeature();
      });
    }, null, () -> {
      var step = selectedStep(app);
      return (step != null && app.scene.canRollBackToStep(step)) || app.scene.canRollBackToSelectedFeature();
    }));
    app.commands.register(new Command("scene.roll-forward", "Roll forward to the end", () -> {
      app.runSceneEdit("Could not roll forward", () -> app.scene.isHistoryRolledBack(app.scene.selectedId)
        ? app.scene.rollHistoryForward(app.scene.selectedId) : app.scene.rollForward());
    }, null, () -> app.scene.isHistoryRolledBack(app.scene.selectedId) || app.scene.canRollForward()));
    app.commands.register(new Command("scene.create-face-sketch", "Sketch on selected face", () -> {
      app.runSceneEdit("Could not create face sketch", () -> app.scene.createFaceSketch());
    }, null, () -> app.canEditObjects() && app.scene.canCreateFaceSketch()));
    app.commands.register(new Command("scene.create-pocket", "Pocket selected face sketch", () -> {
      app.runSceneEdit("Could not create pocket", () -> app.scene.createPocket());
    }, null, () -> app.canEditObjects() && app.scene.canCreatePocket()));
    app.commands.register(new Command("scene.create-vertical-fillet", "Fillet vertical edges", () -> {
      app.runSceneEdit("Could not fillet vertical edges", () -> app.scene.createVerticalFillet());
    }, null, () -> app.canEditObjects() && app.scene.canCreateVerticalFillet()));
    app.commands.register(new Command("scene.create-plate", "Add mounting plate", () -> {
      app.runSceneEdit("Could not add mounting plate", () -> app.scene.createMountingPlate());
    }, null, () -> app.canEditObjects() && app.scene.canCreate()));
    app.commands.register(new Command("scene.create-stock-simulation", "Add stock simulation", () -> {
      app.runSceneEdit("Could not add stock simulation", () -> app.scene.createStockSimulation());
    }, null, () -> app.canEditObjects() && app.scene.canCreate()));
    app.commands.register(new Command("scene.create-worker", "Add worker", () -> {
      app.runSceneEdit("Could not add worker", () -> app.scene.createWorker());
    }, null, () -> app.canEditObjects() && app.scene.canCreate()));
    for (command in [
      "scene.worker-add-step",
      "scene.worker-remove-step",
      "scene.worker-step-up",
      "scene.worker-step-down"
    ]) {
      var selected = command;
      app.commands.register(new Command(selected, switch selected {
        case "scene.worker-add-step":
          "Add job step";
        case "scene.worker-remove-step":
          "Remove job step";
        case "scene.worker-step-up":
          "Move job step up";
        default:
          "Move job step down";
      }, () -> app.runSceneEdit("Could not edit worker job",
        () -> HumanWorkerKind.command(app.scene, selected)), null, () -> {
          var selectedObject = app.scene.object(app.scene.selectedId);
          return app.canEditObjects() && selectedObject != null && selectedObject.kind == HumanWorkerKind.KIND;
        }));
    }
    app.commands.register(new Command("scene.create-bracket", "Add L bracket", () -> {
      app.runSceneEdit("Could not add L bracket", () -> app.scene.createBracket());
    }, null, () -> app.canEditObjects() && app.scene.canCreate()));
    app.commands.register(new Command("scene.edit-sketch", "Edit selected sketch", () -> {
      app.runSceneEdit("Could not edit sketch", () -> app.scene.beginSelectedSketchEdit());
    }, null, () -> app.canEditObjects() && app.scene.canBeginSelectedSketchEdit()));
    app.commands.register(new Command("scene.repair-sketch-support-face",
      "Repair selected sketch support face", () -> {
        app.runSceneEdit("Could not repair sketch support face",
          () -> app.scene.repairSelectedSketchSupportFace());

      }, null, () -> app.canEditObjects() && app.scene.canRepairSelectedSketchSupportFace()));
    app.commands.register(new Command("scene.apply-sketch", "Apply sketch draft", () -> {
      app.runSceneEdit("Could not apply sketch draft", () -> app.scene.applySelectedSketchEdit());

    }, null,
      () -> (app.scene.part == null ? app.canEditObjects() : !app.documents.blocked() && !app.simulation.isActive())
      && app.scene.canApplySelectedSketchEdit()));
    app.commands.register(new Command("scene.cancel-sketch", "Cancel sketch draft", () -> {
      app.scene.cancelSelectedSketchEdit();

    }, null, () -> app.scene.hasActiveSketchEdit() || app.scene.part?.editingSketch == true));
    app.commands.register(new Command("scene.add-sketch-rectangle", "Add starter rectangle to sketch", () -> {
      app.runSceneEdit("Could not add sketch rectangle", () -> app.scene.addSketchDraftRectangle());

    }, null, () -> app.canEditObjects() && app.scene.canAddSketchDraftRectangle()));
    app.commands.register(new Command("scene.clear-sketch-draft", "Clear sketch geometry", () -> {
      app.runSceneEdit("Could not clear sketch", () -> app.scene.clearSketchDraft());

    }, null, () -> app.canEditObjects() && app.scene.canClearSketchDraft()));
    app.commands.register(new Command("scene.import-step", "Import STEP part", () -> {
      var chooser = app.files;
      if (chooser == null) return;
      chooser.chooseImport("Import STEP part", (path, error) -> {
        if (error != null) {
          app.reportFailure(error);
          return;
        }
        if (path == null) return;
        try {
          app.scene.importStep(path);
          app.lastFailure = null;
          app.log("Imported STEP part: " + path);
        } catch (failure:Exception) app.reportFailure("STEP import failed: " + '$failure');

      });
    }, null, () -> app.canEditObjects() && app.files != null && app.scene.canCreate()));
    app.commands.register(new Command("scene.add-face-hole", "Add hole on selected face", () -> {
      app.runSceneEdit("Could not add hole", () -> app.scene.addHoleOnSelectedFace());
    }, null, () -> app.canEditObjects() && app.scene.canAddHoleOnSelectedFace()));
    app.commands.register(new Command("scene.export-step", "Export STEP", () -> {
      var chooser = app.files;
      if (chooser == null) return;
      chooser.chooseExport("Export selected CAD part", "CAD part.step", (path, error) -> {
        if (error != null) {
          app.reportFailure(error);
          return;
        }
        if (path == null) return;
        try {
          app.scene.exportSelectedCad(path);
          app.lastFailure = null;
          app.log("Exported STEP: " + path);
        } catch (failure:Exception) app.reportFailure("STEP export failed: " + '$failure');

      });
    }, null, () -> {
      var selected = app.scene.object(app.scene.selectedId);
      return !app.documents.blocked() && app.files != null && selected != null && app.scene.isCadPart(selected.id);
    }));
    app.commands.register(new Command("scene.duplicate", "Duplicate", () -> {
      app.runSceneEdit("Could not duplicate object", () -> app.scene.duplicateSelected());
    }, new Shortcut(UiKey.D, UiModifier.Control), () -> app.canEditObjects()
      && app.scene.canCreate() && app.scene.object(app.scene.selectedId) != null));
    // Off while a sketch is edited: Delete with nothing selected in the sketch would otherwise reach the whole object.
    app.commands.register(new Command("scene.delete", "Delete", () -> {
      app.runSceneEdit("Could not delete object", () -> {
        final editing = app.session.architecture;
        return editing != null ? deleteBuildingElement(app, editing) : app.scene.deleteSelected();
      });
    }, new Shortcut(UiKey.Delete), () -> canDeleteBuildingElement(app) || (app.canEditObjects()
      && !app.scene.hasActiveSketchEdit() && app.scene.object(app.scene.selectedId) != null)));
  }
}
