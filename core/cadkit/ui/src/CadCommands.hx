package cadkit.ui;

import app.core.project.BackgroundExport;
import app.core.workbench.Workbench.WorkbenchHost;
import cadkit.ui.CadFeatureEditing.CadFeatureSceneSurface;
import cadkit.ui.CadHostService.CadHostServices;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;

/** Commands of the CAD workbench that belong to kits above CadKit. */
typedef CadCommandOptions = {
  /** Creates the document's cutting plan; without it the command stays disabled. */
  ?createCuttingPlan:() -> Void
}

/** The CAD workbench's commands: parts, features on the selected one, sheet metal and STEP files. */
class CadCommands {
  /** The step row selected in the tree (`occurrence#featureId`), or null when something else is. */
  static function selectedStep(host:WorkbenchHost):Null<String> {
    final key = host.selectedTreeKey();
    return key != null && key.startsWith("source:") ? key.removePrefix("source:") : null;
  }

  /** A file name for exporting the selected part: its own name, without what file systems refuse in one. */
  static function exportName(scene:CadFeatureSceneSurface, suffix:String):String {
    final selected = scene.sceneObject(scene.selectedId);
    var name = selected == null ? "" : selected.label;
    for (refused in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]) name = name.replace(refused, "-");
    name = name.trim();
    return (name == "" ? "CAD part" : name) + suffix;
  }

  public static function register(commands:CommandRegistry, host:WorkbenchHost, ?options:CadCommandOptions):Void {
    final scene = host.sceneSurface as? CadFeatureSceneSurface;
    if (scene == null) return;
    registerOnScene(commands, host, scene, options);
  }

  static function registerOnScene(commands:CommandRegistry, host:WorkbenchHost, scene:CadFeatureSceneSurface,
      options:Null<CadCommandOptions>):Void {
    final createCuttingPlan = options?.createCuttingPlan;

    function canExportAssembly():Bool
      return host.extensions.get(CadHostServices.HOST)?.canExportAssemblyStep() == true;

    commands.register(Command("scene.create-part", "Add empty CAD part", () -> {
      host.runSceneEdit("Could not add CAD part", () -> scene.createCadPart());
    }, null, () -> host.canEditObjects() && scene.canCreate()));
    commands.register(Command("scene.create-plate", "Add mounting plate", () -> {
      host.runSceneEdit("Could not add mounting plate", () -> scene.createMountingPlate());
    }, null, () -> host.canEditObjects() && scene.canCreate()));
    commands.register(Command("scene.create-bracket", "Add L bracket", () -> {
      host.runSceneEdit("Could not add L bracket", () -> scene.createBracket());
    }, null, () -> host.canEditObjects() && scene.canCreate()));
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
          _ = scene.importStep(path);
          host.clearFailure();
          host.log("Imported STEP part: " + path);
        } catch (failure:Exception) {
          host.reportFailure("STEP import failed: " + '$failure');
        }
      });
    }, null, () -> host.canEditObjects() && host.files != null && scene.canCreate()));
    commands.register(Command("scene.export-step", "Export STEP", () -> {
      if (canExportAssembly()) {
        host.extensions.get(CadHostServices.HOST)?.exportAssemblyStep();
        return;
      }
      final chooser = host.files;
      if (chooser == null) return;
      chooser.chooseExport("Export selected CAD part", exportName(scene, ".step"), (path, error) -> {
        if (error != null) {
          host.reportFailure(error);
          return;
        }
        if (path == null) return;
        try {
          scene.exportSelectedCad(path);
          host.clearFailure();
          host.log("Exported STEP: " + path);
        } catch (failure:Exception) {
          host.reportFailure("STEP export failed: " + '$failure');
        }
      });
    }, null, () -> {
      if (host.isDocumentBlocked() || host.files == null) return false;
      if (canExportAssembly()) return true;
      final selected = scene.sceneObject(scene.selectedId);
      return selected != null && scene.isCadPart(selected.id);
    }));
    commands.register(Command("scene.create-extrusion", "Extrude selected sketch", () -> {
      host.runSceneEdit("Could not create extrusion", () -> scene.createExtrusion());
    }, null, () -> host.canEditObjects() && scene.canCreateExtrusion()));
    commands.register(Command("scene.add-face-hole", "Add hole on selected face", () -> {
      host.runSceneEdit("Could not add hole", () -> scene.addHoleOnSelectedFace());
    }, null, () -> host.canEditObjects() && scene.canAddHoleOnSelectedFace()));
    commands.register(Command("scene.create-pocket", "Pocket selected face sketch", () -> {
      host.runSceneEdit("Could not create pocket", () -> scene.createPocket());
    }, null, () -> host.canEditObjects() && scene.canCreatePocket()));
    commands.register(Command("scene.create-vertical-fillet", "Fillet vertical edges", () -> {
      host.runSceneEdit("Could not fillet vertical edges", () -> scene.createVerticalFillet());
    }, null, () -> host.canEditObjects() && scene.canCreateVerticalFillet()));
    commands.register(Command("scene.create-sheet-base", "Create sheet base", () -> {
      final materials = host.extensions.get(CadHostServices.HOST)?.customMaterials();
      host.runSceneEdit("Could not create sheet base",
        () -> CadFeatureEditing.createSheetBase(scene, scene.sheetAuthoring.stock(materials)));
    }, null, () -> host.canEditObjects() && CadFeatureEditing.canCreateSheetBase(scene)));
    commands.register(Command("scene.create-sheet-flange", "Create edge flange", () -> {
      final input = scene.sheetAuthoring;
      host.runSceneEdit("Could not create sheet flange",
        () -> CadFeatureEditing.createSheetFlange(scene, input.flangeLength(), input.flangeAngle(),
        input.flangeRadius()));
    }, null, () -> host.canEditObjects() && CadFeatureEditing.canCreateSheetFlange(scene)));
    final flatExports = BackgroundExport();
    for (format in ["dxf", "svg"]) {
      final extension = format;
      commands.register(Command("scene.export-sheet-" + extension,
        "Export flat " + extension.toUpperCase(), () -> {
          final chooser = host.files;
          if (chooser == null) return;
          chooser.chooseExport("Export flat pattern", exportName(scene, " flat pattern." + extension),
            (path, error) -> {
              if (error != null) {
                host.reportFailure(error);
                return;
              }
              if (path == null || flatExports.running) return;
              try {
                // The pattern comes from the live part, so it is read here. The worker gets a drawing of its own.
                final drawing = CadFeatureEditing.selectedSheetDrawing(scene);
                flatExports.run(chooser.host.events, "Exporting flat " + extension.toUpperCase() + "…",
                  () -> CadFeatureEditing.saveDrawing(drawing, path, extension == "svg"), result -> switch result {
                    case Ok():
                      host.clearFailure();
                      host.log("Exported flat " + extension.toUpperCase() + ": " + path);
                    case Err(reason):
                      host.reportFailure("Flat export failed: " + reason);
                  });
              } catch (failure:Exception) {
                host.reportFailure("Flat export failed: " + '$failure');
              }
            });
        }, null,
          () -> host.files != null && !flatExports.running
          && CadFeatureEditing.selectedSheetFeature(scene) != null));
    }
    commands.register(Command("sheet.create-plan", "Create cutting plan", () -> {
      if (createCuttingPlan != null) createCuttingPlan();
    }, null, () -> createCuttingPlan != null && !host.isDocumentBlocked()));
    commands.register(Command("scene.roll-back-to-feature", "Roll back to selected feature", () -> {
      final step = selectedStep(host);
      host.runSceneEdit("Could not roll back", () -> {
        final currentStep = step;
        return (currentStep != null && scene.canRollBackToStep(currentStep)) ? scene.rollBackToStep(currentStep)
          : scene.rollBackToSelectedFeature();
      });
    }, null, () -> {
      final step = selectedStep(host);
      return (step != null && scene.canRollBackToStep(step)) || scene.canRollBackToSelectedFeature();
    }));
    commands.register(Command("scene.roll-forward", "Roll forward to the end", () -> {
      host.runSceneEdit("Could not roll forward", () -> scene.isHistoryRolledBack(scene.selectedId)
        ? scene.rollHistoryForward(scene.selectedId) : scene.rollForward());
    }, null, () -> scene.isHistoryRolledBack(scene.selectedId) || scene.canRollForward()));
  }
}
