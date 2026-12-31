package app.core.ui;

import app.core.project.ScriptedDocument;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.platform.event.EventPump;
import materia.project.LiveDisplay.LiveInputs;
import materia.project.LiveDisplay.LiveJog;

/** The app shell's hooks that the runtime's host services call back into. */
interface SimulationShellBridge {
  public function mission():ShellMission;
  public function isPartDocument():Bool;
  public function isDemoDocument():Bool;
  public function isSimulationPending():Bool;
  public function prepareSimulation(?after:() -> Void):Void;
  public function enterSimulationMode():Void;
  public function stopSimulation():Void;
  public function openGeometryPreview():Void;
  public function closeGeometryPreview(?reason:String):Void;
  public function scriptedDocument():Null<ScriptedDocument>;
  public function reloadScript():Void;
  public function refreshScriptMaterialization(message:String):Void;
  public function eventPump():Null<EventPump>;
  public function leaveSimulationMode():Void;
  public function requestFrame():Void;
  public function takeLiveDisplayNotices():Array<String>;
  public function hasLiveDisplays():Bool;
  public function advanceLiveDisplays(controls:LiveInputs):Bool;
  public function takeLiveJogs():Array<LiveJog>;
  public function applyLiveJogs(jogs:Array<LiveJog>):Void;
}

/** Slot of `WorkbenchHost.extensions` holding the host's `SimulationShellBridge`. */
class SimulationShellBridgeSlot {
  public static final KEY = ExtensionKey<SimulationShellBridge>("simulation.shell-bridge",
    raw -> raw as? SimulationShellBridge);

  public static function of(host:WorkbenchHost):Null<SimulationShellBridge> return host.extensions.get(KEY);
}
