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

/** A host with commands, panels, and slots, but without a document or window. */
class StubWorkbenchHost implements WorkbenchHost {
  public var documentSession:DocumentSessionSurface {
    get throw Exception("The stub host has no document");
  }
  public var sceneSurface:SceneSurface {
    get throw Exception("The stub host has no scene");
  }
  public final extensions = ExtensionMap();
  public final workspace = DockWorkspaceModel();
  public final commands = CommandRegistry();
  /** The defaults, as there is no such file. */
  public var preferences:AppPreferences {
    get return preferencesValue;
  }
  var preferencesValue:AppPreferences = AppPreferences("build/stub-workbench-host/settings.json");
  @:borrowed public final files:Null<SceneFileDialogs> = null;
  public var settingsPanel:Null<SettingsPanelController> {
    get return settingsPanelValue;
  }
  var settingsPanelValue:Null<SettingsPanelController> = null;

  public function new() {}

  public function themeTokens():ThemeTokens throw Exception("The stub host has no theme");
  public function isDocumentBlocked():Bool return false;
  public function copyToClipboard(_text:String):Void {}
  public function openExternalUrl(_url:String):Bool return false;
  public function cancelPointer(_pointerId:Int, _x:Float, _y:Float):Void {}
  public function hasViewport():Bool return false;
  public function lookAtSketch():Bool return false;
  public function toggleSketchSlice():Void {}
  public function isSketchSliced():Bool return false;
  public function isSectionActive():Bool return false;
  public function inspectSection(_sceneObjectId:String):Void {}
  public function flipSection():Void {}
  public function closeSection(_fitAll:Bool = false):Void {}
  public function lastFailureMessage():Null<String> return null;
  public function viewportWidthPx():Float return 0.0;
  public function shortcutHint(_commandId:String):String return "";
  public function selectedTreeKey():Null<String> return null;
  public function canEditObjects():Bool return false;
  public function isSimulationActive():Bool return false;
  public function isSimulationTransitioning():Bool return false;
  public function isSimulationStopping():Bool return false;
  public function canSimulate():Bool return false;
  public function runSceneEdit(_label:String, _action:() -> Bool):Void {}
  public function documentChanged():Void {}
  public function openSettings():Void {}
  public function log(_message:String):Void {}
  public function reportFailure(_message:String):Void {}
  public function clearFailure():Void {}
  public function invalidateView():Void {}
}
