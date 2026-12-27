package machinekit.ui;

import app.core.ui.CatalogBrowser;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import machinekit.extrusion.ExtrusionAccessory;
import machinekit.extrusion.ExtrusionFrameBuilder;
import machinekit.ui.ExtrusionPlacement.ExtrusionSceneSurface;

/** Host callbacks decoupling `ExtrusionCommands` from concrete editor application types. */
typedef ExtrusionCommandOptions = {
  final catalogBrowser:() -> CatalogBrowser;
  final extrusionBrowser:() -> Null<ExtrusionBrowser>;
  final extrusionScene:() -> Null<ExtrusionSceneSurface>;
  final frameSettings:() -> Null<ExtrusionFrameBuilder>;
  final detachExtrusion:(String) -> Bool;
  final canEditObjects:() -> Bool;
  final runSceneEdit:(String, () -> Bool) -> Void;
}

/** Extrusion library, mounting, frame-editing, and Motedis catalog commands owned by `machinekit.ui`. */
class ExtrusionCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost,
      options:ExtrusionCommandOptions):Void {
    commands.register(Command("extrusion.mount-selected", "Mount selected extrusion accessory…", () -> {
      final browser = options.extrusionBrowser();
      final scene = options.extrusionScene();
      if (browser == null || scene == null) return;
      try {
        browser.useExisting(scene, scene.selectedId);
        _ = options.catalogBrowser().select("extrusions");
        browser.scheduleEnabled = false;
        browser.frameEnabled = false;
        host.workspace.open("extrusions", "hierarchy");
        host.workspace.activate("extrusions");
        host.invalidateView();
      } catch (failure:Exception) {
        host.reportFailure("Could not mount accessory: " + '$failure');
      }
    }, null, () -> {
      final browser = options.extrusionBrowser();
      final scene = options.extrusionScene();
      if (browser == null || scene == null || !options.canEditObjects()) return false;
      final model = scene.extrusionPlacementRef().model(scene.selectedId);
      return model != null && (model.component() is ExtrusionAccessory);
    }));
    commands.register(Command("extrusion.frame-edit", "Edit current extrusion frame…", () -> {
      final browser = options.extrusionBrowser();
      if (browser == null) return;
      final frame = options.frameSettings();
      if (frame == null) return;
      browser.loadFrame(frame);
      browser.frameEnabled = true;
      _ = options.catalogBrowser().select("extrusions");
      browser.scheduleEnabled = false;
      browser.mountEnabled = false;
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }, null, () -> options.extrusionBrowser() != null && options.canEditObjects()
      && options.frameSettings() != null));
    commands.register(Command("motedis.browse", "Motedis product catalog…", () -> {
      if (options.extrusionBrowser() == null) return;
      _ = options.catalogBrowser().select("motedis");
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }));
    commands.register(Command("extrusion.detach", "Detach from slot", () -> {
      final scene = options.extrusionScene();
      if (scene == null) return;
      options.runSceneEdit("Could not detach accessory", () -> options.detachExtrusion(scene.selectedId));
    }, null, () -> {
      final scene = options.extrusionScene();
      return scene != null && options.canEditObjects() && scene.extrusionPlacementRef().isMounted(scene.selectedId);
    }));
    commands.register(Command("extrusion.browse", "Extrusion library…", () -> {
      _ = options.catalogBrowser().select("extrusions");
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }));
  }
}
