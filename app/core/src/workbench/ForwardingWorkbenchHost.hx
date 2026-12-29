package app.core.workbench;

import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.AppPreferences;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.theme.ThemeTokens;
import std.Observable;

/**
 * A `WorkbenchHost` that is another one: the base of adapters that add a domain's host interface to a shell that
 * does not implement it. Register one adapter per host, under the domain's `ExtensionKey`, so its identity is stable.
 */
class ForwardingWorkbenchHost implements WorkbenchHost implements Observable {
  public final extensions:ExtensionMap;
  public final workspace:DockWorkspaceModel;
  public final commands:CommandRegistry;
  /** Null without a window. */
  @:borrowed public final files:Null<SceneFileDialogs>;

  public function new(final target:WorkbenchHost) {
    extensions = target.extensions;
    workspace = target.workspace;
    commands = target.commands;
    files = target.files;
  }

  public var documentSession:DocumentSessionSurface {
    get return target.documentSession;
  }
  public var sceneSurface:SceneSurface {
    get return target.sceneSurface;
  }
  public var preferences:AppPreferences {
    get return target.preferences;
  }
  public var settingsPanel:Null<SettingsPanelController> {
    get return target.settingsPanel;
  }

  public function themeTokens():ThemeTokens return target.themeTokens();
  public function isDocumentBlocked():Bool return target.isDocumentBlocked();
  public function copyToClipboard(text:String):Void target.copyToClipboard(text);
  public function openExternalUrl(url:String):Bool return target.openExternalUrl(url);
  public function cancelPointer(pointerId:Int, x:Float, y:Float):Void target.cancelPointer(pointerId, x, y);
  public function hasViewport():Bool return target.hasViewport();
  public function lookAtSketch():Bool return target.lookAtSketch();
  public function toggleSketchSlice():Void target.toggleSketchSlice();
  public function isSketchSliced():Bool return target.isSketchSliced();
  public function isSectionActive():Bool return target.isSectionActive();
  public function inspectSection(sceneObjectId:String):Void target.inspectSection(sceneObjectId);
  public function flipSection():Void target.flipSection();
  public function closeSection(fitAll:Bool = false):Void target.closeSection(fitAll);
  public function lastFailureMessage():Null<String> return target.lastFailureMessage();
  public function viewportWidthPx():Float return target.viewportWidthPx();
  public function shortcutHint(commandId:String):String return target.shortcutHint(commandId);
  public function selectedTreeKey():Null<String> return target.selectedTreeKey();
  public function canEditObjects():Bool return target.canEditObjects();
  public function isSimulationActive():Bool return target.isSimulationActive();
  public function isSimulationTransitioning():Bool return target.isSimulationTransitioning();
  public function isSimulationStopping():Bool return target.isSimulationStopping();
  public function canSimulate():Bool return target.canSimulate();
  public function runSceneEdit(label:String, action:() -> Bool):Void target.runSceneEdit(label, action);
  public function documentChanged():Void target.documentChanged();
  public function openSettings():Void target.openSettings();
  public function log(message:String):Void target.log(message);
  public function reportFailure(message:String):Void target.reportFailure(message);
  public function clearFailure():Void target.clearFailure();
  public function invalidateView():Void target.invalidateView();
}
