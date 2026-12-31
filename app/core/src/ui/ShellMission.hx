package app.core.ui;

import haxeon.ui.Canvas;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;

/** The status line of a running mission, short (`label`) and in full (`detail`). */
typedef ShellMissionReport = {
  final label:String;
  final detail:String;
  final failure:Null<String>;
}

/** What a document tab's runtime is doing, as the editor shell shows it. */
interface ShellMission {
  public function hasWork():Bool;
  /** The running mission's status, or null when none runs. */
  public function report():Null<ShellMissionReport>;
  /** The running mission's progress as a plain record for diagnostics, or null. */
  public function diagnosticProgress():Null<Any>;
  public function statusView(tokens:ThemeTokens, showSteps:Null<() -> Void>):View;
  /** Takes what to draw over the viewport floor from the mission; `active` false draws nothing. */
  public function syncOverlay(active:Bool):Void;
  public function paintOverlay(canvas:Canvas, camera:PerspectiveCamera, width:Float, height:Float):Void;
}
