package app.workbench;

import app.EditorAppHost;
import app.core.ui.EditorMode;
import app.core.ui.EditorStyles;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import app.core.workbench.WorkbenchContribution.WorkbenchPanel;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.core.RootModifier;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.layout.Stack.StackChild;

/** The editor's inspection camera in the simulation workbench: dock panel, HUD overlay, and frames. */
class InspectionCameraExtension implements EditorExtension {
  static inline final PANEL = "inspection-camera";

  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("app.inspection-camera", displayName: "Inspection camera",
      dependsOn: ["materia.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("simulation", () -> WorkbenchContribution(panels: [
      WorkbenchPanel(DockPanelDescriptor(PANEL, "Inspection camera", true, true, IconName.Inspect), panelContent)
    ],
      viewportHudLayers: hudLayers,
      onFrameUpdate: update,
      onPresentationTick: present,
      onDispose: dispose));

  static function panelContent(host:WorkbenchHost):Null<DockPanelContent> {
    if (!(host is EditorAppHost)) return null;
    final app:EditorAppHost = host;
    return DockPanelContent.observing(PANEL, _ -> app.inspectionCameraPanel().build(app));
  }

  static function hudLayers(host:WorkbenchHost, availableWidth:Float):Array<StackChild> {
    if (!(host is EditorAppHost) || host.mode != EditorMode.Simulate || !host.inspectionCameraPanel().overlay)
      return [];
    final cameraWidth = Math.min(480.0, Math.max(260.0, availableWidth > 0 ? availableWidth * 0.4 : 360));
    final layer = EditorStyles.fillStyle();
    layer.padding = Insets(0, 54, 0, 10);
    final passThrough = RootModifier();
    passThrough.hitTestSelf = false;
    final view = passThrough.modify(Column([
      Keyed("camera",
        SizedBox(host.inspectionCameraPanel().build(host, true), LayoutAxis.grow(), LayoutAxis.grow(0, 320)))
    ], layer));
    return [StackChild("inspection-camera-overlay", view,
      Math.max(10, (availableWidth > 0 ? availableWidth : 400) - cameraWidth - 10), 0, 3,
      LayoutAxis.fixed(cameraWidth), LayoutAxis.grow())];
  }

  static function shown(app:EditorAppHost):Bool
    return app.workspace.isOpen(PANEL) || app.inspectionCameraPanel().overlay;

  static function update(host:WorkbenchHost):Void {
    if (host is EditorAppHost && shown(host)) host.inspectionCameraPanel().update(host);
  }

  static function present(host:WorkbenchHost, deltaSeconds:Float):Void {
    if (!(host is EditorAppHost) || !shown(host)) return;
    final camera = host.inspectionCameraPanel();
    if (camera.advancePresentation(deltaSeconds)) host.invalidateView();
    camera.preparePresentationFrame();
    if (!camera.requestPaintPatch()) host.invalidateView();
  }

  static function dispose(host:WorkbenchHost):Void {
    if (host is EditorAppHost) host.inspectionCameraPanel().dispose();
  }
}
