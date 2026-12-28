package app.workbench;

import app.EditorAppHost;
import app.core.ui.EditorMode;
import app.core.ui.EditorStyles;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.core.RootModifier;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.layout.Stack.StackChild;

/** The editor's inspection camera as contributions to the simulation workbench: dock panel, HUD overlay, and frames. */
class InspectionCameraHooks {
  static inline final PANEL = "inspection-camera";

  public static function descriptor():DockPanelDescriptor
    return DockPanelDescriptor(PANEL, "Inspection camera", true, true, IconName.Inspect);

  public static function registerPanel(_workspace:DockWorkspaceModel, contents:Array<DockPanelContent>,
      host:WorkbenchHost):Void {
    if (!(host is EditorAppHost)) return;
    final app:EditorAppHost = host;
    contents.push(DockPanelContent.observing(PANEL, _ -> app.inspectionCameraPanel().build(app)));
  }

  public static function hudLayers(host:WorkbenchHost, availableWidth:Float):Array<StackChild> {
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

  public static function update(host:WorkbenchHost):Void {
    if (host is EditorAppHost && shown(host)) host.inspectionCameraPanel().update(host);
  }

  public static function present(host:WorkbenchHost, deltaSeconds:Float):Void {
    if (!(host is EditorAppHost) || !shown(host)) return;
    final camera = host.inspectionCameraPanel();
    if (camera.advancePresentation(deltaSeconds)) host.invalidateView();
    camera.preparePresentationFrame();
    if (!camera.requestPaintPatch()) host.invalidateView();
  }

  public static function dispose(host:WorkbenchHost):Void {
    if (host is EditorAppHost) host.inspectionCameraPanel().dispose();
  }
}
