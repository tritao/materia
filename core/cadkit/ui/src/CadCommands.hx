package cadkit.ui;

import app.core.project.BackgroundExport;
import app.core.project.SceneFileDialogs;
import app.core.workbench.Workbench.WorkbenchHost;
import cadkit.ui.CadFeatureEditing.CadFeatureSceneSurface;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import materialkit.MaterialDef;

/** Optional host hooks decoupling `CadCommands` from upper-layer workbenches and application state. */
typedef CadCommandOptions = {
  ?canExportExternalStep:() -> Bool,
  ?exportExternalStep:() -> Void,
  ?createCuttingPlan:() -> Void,
  ?customMaterials:() -> Null<Array<MaterialDef>>,
  ?isBlocked:() -> Bool,
  ?canEditObjects:() -> Bool,
  ?runSceneEdit:(String, () -> Bool) -> Void,
  ?files:() -> Null<SceneFileDialogs>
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
    final isBlocked = options?.isBlocked ?? host.isDocumentBlocked;
    final canEditObjects = options?.canEditObjects ?? host.canEditObjects;
    final runSceneEdit = options?.runSceneEdit ?? host.runSceneEdit;
    final filesFn = options?.files;
    final customMaterialsFn = options?.customMaterials;
    final canExportExternalStep = options?.canExportExternalStep;
    final exportExternalStep = options?.exportExternalStep;
    final createCuttingPlan = options?.createCuttingPlan;

    function resolveFiles():Null<SceneFileDialogs>
      return filesFn != null ? filesFn() : host.files;

    commands.register(Command("scene.create-part", "Add empty CAD part", () -> {
      runSceneEdit("Could not add CAD part", () -> scene.createCadPart());
    }, null, () -> canEditObjects() && scene.canCreate()));
    commands.register(Command("scene.create-plate", "Add mounting plate", () -> {
      runSceneEdit("Could not add mounting plate", () -> scene.createMountingPlate());
    }, null, () -> canEditObjects() && scene.canCreate()));
    commands.register(Command("scene.create-bracket", "Add L bracket", () -> {
      runSceneEdit("Could not add L bracket", () -> scene.createBracket());
    }, null, () -> canEditObjects() && scene.canCreate()));
    commands.register(Command("scene.import-step", "Import STEP part", () -> {
      final chooser = resolveFiles();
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
    }, null, () -> canEditObjects() && resolveFiles() != null && scene.canCreate()));
    commands.register(Command("scene.export-step", "Export STEP", () -> {
      if (canExportExternalStep != null && canExportExternalStep()) {
        if (exportExternalStep != null) exportExternalStep();
        return;
      }
      final chooser = resolveFiles();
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
      if (isBlocked() || resolveFiles() == null) return false;
      if (canExportExternalStep != null && canExportExternalStep()) return true;
      final selected = scene.sceneObject(scene.selectedId);
      return selected != null && scene.isCadPart(selected.id);
    }));
    commands.register(Command("scene.create-extrusion", "Extrude selected sketch", () -> {
      runSceneEdit("Could not create extrusion", () -> scene.createExtrusion());
    }, null, () -> canEditObjects() && scene.canCreateExtrusion()));
    commands.register(Command("scene.add-face-hole", "Add hole on selected face", () -> {
      runSceneEdit("Could not add hole", () -> scene.addHoleOnSelectedFace());
    }, null, () -> canEditObjects() && scene.canAddHoleOnSelectedFace()));
    commands.register(Command("scene.create-pocket", "Pocket selected face sketch", () -> {
      runSceneEdit("Could not create pocket", () -> scene.createPocket());
    }, null, () -> canEditObjects() && scene.canCreatePocket()));
    commands.register(Command("scene.create-vertical-fillet", "Fillet vertical edges", () -> {
      runSceneEdit("Could not fillet vertical edges", () -> scene.createVerticalFillet());
    }, null, () -> canEditObjects() && scene.canCreateVerticalFillet()));
    commands.register(Command("scene.create-sheet-base", "Create sheet base", () -> {
      final materials = customMaterialsFn == null ? null : customMaterialsFn();
      runSceneEdit("Could not create sheet base",
        () -> CadFeatureEditing.createSheetBase(scene, scene.sheetAuthoring.stock(materials)));
    }, null, () -> canEditObjects() && CadFeatureEditing.canCreateSheetBase(scene)));
    commands.register(Command("scene.create-sheet-flange", "Create edge flange", () -> {
      final input = scene.sheetAuthoring;
      runSceneEdit("Could not create sheet flange",
        () -> CadFeatureEditing.createSheetFlange(scene, input.flangeLength(), input.flangeAngle(),
        input.flangeRadius()));
    }, null, () -> canEditObjects() && CadFeatureEditing.canCreateSheetFlange(scene)));
    final flatExports = BackgroundExport();
    for (format in ["dxf", "svg"]) {
      final extension = format;
      commands.register(Command("scene.export-sheet-" + extension,
        "Export flat " + extension.toUpperCase(), () -> {
          final chooser = resolveFiles();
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
          () -> resolveFiles() != null && !flatExports.running
          && CadFeatureEditing.selectedSheetFeature(scene) != null));
    }
    commands.register(Command("sheet.create-plan", "Create cutting plan", () -> {
      if (createCuttingPlan != null) createCuttingPlan();
    }, null, () -> createCuttingPlan != null && !isBlocked()));
    commands.register(Command("scene.roll-back-to-feature", "Roll back to selected feature", () -> {
      final step = selectedStep(host);
      runSceneEdit("Could not roll back", () -> {
        final currentStep = step;
        return (currentStep != null && scene.canRollBackToStep(currentStep)) ? scene.rollBackToStep(currentStep)
          : scene.rollBackToSelectedFeature();
      });
    }, null, () -> {
      final step = selectedStep(host);
      return (step != null && scene.canRollBackToStep(step)) || scene.canRollBackToSelectedFeature();
    }));
    commands.register(Command("scene.roll-forward", "Roll forward to the end", () -> {
      runSceneEdit("Could not roll forward", () -> scene.isHistoryRolledBack(scene.selectedId)
        ? scene.rollHistoryForward(scene.selectedId) : scene.rollForward());
    }, null, () -> scene.isHistoryRolledBack(scene.selectedId) || scene.canRollForward()));
  }
}
