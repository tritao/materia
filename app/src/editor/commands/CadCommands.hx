package app.editor.commands;

import app.Main.ReferenceEditorApp;
import app.bim.SheetSettings.BackgroundExport;
import app.editor.cad.SheetWorkflowPanel;
import app.model.SceneCadFeatures;
import app.workbench.Workbench.WorkbenchHost;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;

/** The CAD workbench's commands: parts, features on the selected one, sheet metal and STEP files. */
class CadCommands {
  /** The step row selected in the tree (`occurrence#featureId`), or null when something else is. */
  static function selectedStep(host:WorkbenchHost):Null<String> {
    final key = host.selectedTreeKey();
    return key != null && key.startsWith("source:") ? key.removePrefix("source:") : null;
  }

  /** A file name for exporting the selected part: its own name, without what file systems refuse in one. */
  static function exportName(host:EditorWorkbenchHost, suffix:String):String {
    final selected = host.scene.object(host.scene.selectedId);
    var name = selected == null ? "" : selected.label;
    for (refused in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]) name = name.replace(refused, "-");
    name = name.trim();
    return (name == "" ? "CAD part" : name) + suffix;
  }

  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    if (!(host is EditorWorkbenchHost)) return;
    registerEditor(commands, host);
  }

  static function registerEditor(commands:CommandRegistry, host:EditorWorkbenchHost):Void {
    commands.register(Command("scene.create-part", "Add empty CAD part", () -> {
      host.runSceneEdit("Could not add CAD part", () -> host.scene.createCadPart());
    }, null, () -> host.canEditObjects() && host.scene.canCreate()));
    commands.register(Command("scene.create-plate", "Add mounting plate", () -> {
      host.runSceneEdit("Could not add mounting plate", () -> host.scene.createMountingPlate());
    }, null, () -> host.canEditObjects() && host.scene.canCreate()));
    commands.register(Command("scene.create-bracket", "Add L bracket", () -> {
      host.runSceneEdit("Could not add L bracket", () -> host.scene.createBracket());
    }, null, () -> host.canEditObjects() && host.scene.canCreate()));
    commands.register(Command("scene.import-step", "Import STEP part", () -> {
      final chooser = host.files;
      if (chooser == null) return;
      chooser.chooseImport("Import STEP part", (path, error) -> {
        if (error != null) {
          host.reportFailure(error);
          return;
        }
        if (path == null) return;
        try {
          host.scene.importStep(path);
          host.clearFailure();
          host.log("Imported STEP part: " + path);
        } catch (failure:Exception) host.reportFailure("STEP import failed: " + '$failure');

      });
    }, null, () -> host.canEditObjects() && host.files != null && host.scene.canCreate()));
    commands.register(Command("scene.export-step", "Export STEP", () -> {
      final bp = host.session.blueprintAssembly;
      if (bp != null && !bp.closed && bp.assembly != null) {
        AssemblyCommands.exportBlueprint(host, Step);
        return;
      }
      final chooser = host.files;
      if (chooser == null) return;
      chooser.chooseExport("Export selected CAD part", exportName(host, ".step"), (path, error) -> {
        if (error != null) {
          host.reportFailure(error);
          return;
        }
        if (path == null) return;
        try {
          host.scene.exportSelectedCad(path);
          host.clearFailure();
          host.log("Exported STEP: " + path);
        } catch (failure:Exception) host.reportFailure("STEP export failed: " + '$failure');

      });
    }, null, () -> {
      if (host.documents.blocked() || host.files == null) return false;
      final bp = host.session.blueprintAssembly;
      if (bp != null && !bp.closed && bp.assembly != null) return true;
      final selected = host.scene.object(host.scene.selectedId);
      return selected != null && host.scene.isCadPart(selected.id);
    }));
    commands.register(Command("scene.create-extrusion", "Extrude selected sketch", () -> {
      host.runSceneEdit("Could not create extrusion", () -> host.scene.createExtrusion());
    }, null, () -> host.canEditObjects() && host.scene.canCreateExtrusion()));
    commands.register(Command("scene.add-face-hole", "Add hole on selected face", () -> {
      host.runSceneEdit("Could not add hole", () -> host.scene.addHoleOnSelectedFace());
    }, null, () -> host.canEditObjects() && host.scene.canAddHoleOnSelectedFace()));
    commands.register(Command("scene.create-pocket", "Pocket selected face sketch", () -> {
      host.runSceneEdit("Could not create pocket", () -> host.scene.createPocket());
    }, null, () -> host.canEditObjects() && host.scene.canCreatePocket()));
    commands.register(Command("scene.create-vertical-fillet", "Fillet vertical edges", () -> {
      host.runSceneEdit("Could not fillet vertical edges", () -> host.scene.createVerticalFillet());
    }, null, () -> host.canEditObjects() && host.scene.canCreateVerticalFillet()));
    commands.register(Command("scene.create-sheet-base", "Create sheet base", () -> {
      host.runSceneEdit("Could not create sheet base",
        () -> SceneCadFeatures.createSheetBase(host.scene,
        host.scene.sheetAuthoring.stock(host.session.customMaterials)));
    }, null, () -> host.canEditObjects() && SceneCadFeatures.canCreateSheetBase(host.scene)));
    commands.register(Command("scene.create-sheet-flange", "Create edge flange", () -> {
      final input = host.scene.sheetAuthoring;
      host.runSceneEdit("Could not create sheet flange",
        () -> SceneCadFeatures.createSheetFlange(host.scene, input.flangeLength(), input.flangeAngle(),
        input.flangeRadius()));
    }, null, () -> host.canEditObjects() && SceneCadFeatures.canCreateSheetFlange(host.scene)));
    final flatExports = BackgroundExport();
    for (format in ["dxf", "svg"]) {
      final extension = format;
      commands.register(Command("scene.export-sheet-" + extension,
        "Export flat " + extension.toUpperCase(), () -> {
          final chooser = host.files;
          if (chooser == null) return;
          chooser.chooseExport("Export flat pattern", exportName(host, " flat pattern." + extension), (path, error) -> {
            if (error != null) {
              host.reportFailure(error);
              return;
            }
            if (path == null || flatExports.running) return;
            try {
              // The pattern comes from the live part, so it is read here. The worker gets a drawing of its own.
              final drawing = SceneCadFeatures.selectedSheetDrawing(host.scene);
              flatExports.run(chooser.host.events, "Exporting flat " + extension.toUpperCase() + "…",
                () -> SceneCadFeatures.saveDrawing(drawing, path, extension == "svg"), result -> switch result {
                  case Ok():
                    host.clearFailure();
                    host.log("Exported flat " + extension.toUpperCase() + ": " + path);
                  case Err(reason): host.reportFailure("Flat export failed: " + reason);
                });
            } catch (failure:Exception) host.reportFailure("Flat export failed: " + '$failure');
          });
        }, null,
          () -> host.files != null && !flatExports.running
          && SceneCadFeatures.selectedSheetFeature(host.scene) != null));
    }
    commands.register(Command("sheet.create-plan", "Create cutting plan", () -> {
      if (host is ReferenceEditorApp) SheetWorkflowPanel.createPlan(host);
    }, null, () -> !host.documents.blocked()));
    commands.register(Command("scene.roll-back-to-feature", "Roll back to selected feature", () -> {
      final step = selectedStep(host);
      host.runSceneEdit("Could not roll back", () -> {
        final currentStep = step;
        return (currentStep != null
          && host.scene.canRollBackToStep(currentStep)) ? host.scene.rollBackToStep(currentStep)
          : host.scene.rollBackToSelectedFeature();
      });
    }, null, () -> {
      final step = selectedStep(host);
      return (step != null && host.scene.canRollBackToStep(step)) || host.scene.canRollBackToSelectedFeature();
    }));
    commands.register(Command("scene.roll-forward", "Roll forward to the end", () -> {
      host.runSceneEdit("Could not roll forward", () -> host.scene.isHistoryRolledBack(host.scene.selectedId)
        ? host.scene.rollHistoryForward(host.scene.selectedId) : host.scene.rollForward());
    }, null, () -> host.scene.isHistoryRolledBack(host.scene.selectedId) || host.scene.canRollForward()));
  }
}
