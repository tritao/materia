package materia.machine.extrusion.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import materia.machine.extrusion.ExtrusionAccessory;
import materia.machine.extrusion.ui.ExtrusionLibraryPanel.ExtrusionPanelHost;
import materia.machine.extrusion.ui.ExtrusionLibraryPanel.ExtrusionPanelHosts;

/** Extrusion library, mounting, frame-editing, and Motedis catalog commands owned by `materia.machine.extrusion.ui`. */
class ExtrusionCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    final panel = ExtrusionPanelHosts.of(host);
    if (panel != null) registerOnHost(commands, panel);
  }

  static function showCatalog(host:ExtrusionPanelHost, source:String):Void {
    _ = host.catalogBrowser.select(source);
    host.workspace.open("extrusions", "hierarchy");
    host.workspace.activate("extrusions");
    host.invalidateView();
  }

  static function registerOnHost(commands:CommandRegistry, host:ExtrusionPanelHost):Void {
    commands.register(Command("extrusion.mount-selected", "Mount selected extrusion accessory…", () -> {
      final browser = host.extrusionBrowser;
      try {
        browser.useExisting(host.extrusionScene, host.extrusionScene.selectedId);
        browser.scheduleEnabled = false;
        browser.frameEnabled = false;
        showCatalog(host, "extrusions");
      } catch (failure:Exception) {
        host.reportFailure("Could not mount accessory: " + '$failure');
      }
    }, null, () -> {
      if (!host.canEditObjects()) return false;
      final scene = host.extrusionScene;
      final model = scene.extrusionPlacementRef().model(scene.selectedId);
      return model != null && (model.component() is ExtrusionAccessory);
    }));
    commands.register(Command("extrusion.frame-edit", "Edit current extrusion frame…", () -> {
      final frame = host.extrusionFrameSession.extrusionFrameSettings();
      if (frame == null) return;
      final browser = host.extrusionBrowser;
      browser.loadFrame(frame);
      browser.frameEnabled = true;
      browser.scheduleEnabled = false;
      browser.mountEnabled = false;
      showCatalog(host, "extrusions");
    }, null, () -> host.canEditObjects() && host.extrusionFrameSession.extrusionFrameSettings() != null));
    commands.register(Command("motedis.browse", "Motedis product catalog…", () -> showCatalog(host, "motedis")));
    commands.register(Command("extrusion.detach", "Detach from slot", () -> {
      final scene = host.extrusionScene;
      host.runSceneEdit("Could not detach accessory", () -> scene.detachExtrusion(scene.selectedId));
    }, null, () -> {
      final scene = host.extrusionScene;
      return host.canEditObjects() && scene.extrusionPlacementRef().isMounted(scene.selectedId);
    }));
    commands.register(Command("extrusion.browse", "Extrusion library…", () -> showCatalog(host, "extrusions")));
  }
}
