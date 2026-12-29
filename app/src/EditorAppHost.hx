package app;

import app.core.ui.EditorMode;
import app.core.ui.SimulationPlaybackHost;
import app.core.workbench.EditorPluginBundle;
import app.persistence.ExampleCatalogData;
import app.viewport.InspectionCameraPanel;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import haxeon.ui.core.UiContext;
import haxeon.ui.host.UiHostContext;

/**
 * Narrow app-shell host surface implemented by `EditorApp` so feature modules (such as `viewport`,
 * `chrome/ExampleCatalog`, and `workbench/InspectionCameraExtension`) can collaborate with the host without
 * depending on the concrete `EditorApp` class.
 */
interface EditorAppHost extends EditorWorkbenchHost {
  public final ui:UiContext;
  public final plugins:EditorPluginBundle;
  public var playback:SimulationPlaybackHost {
    get;
  }
  public private(set) var mode:EditorMode;
  public private(set) var antialiasing:Int;

  public function hostUiContext():Null<UiHostContext>;

  public function lightingPresetIndex():Int;

  @:borrowed public function inspectionCameraPanel():InspectionCameraPanel;

  public function openInspectionCamera():Void;

  public function enableWorkerDemo(advanceTicks:Int = 0, realtime:Bool = false,
      document:String = ExampleCatalogData.WORKER_RACK_TO_TABLE):Void;

  public function enterSimulationMode():Void;
}
