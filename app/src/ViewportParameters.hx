package app;

import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;

/** A document tool owns its handles and transaction. The viewport owns
    pointer capture, navigation priority and cancellation. */
interface ViewportParameters {
  public function key():String;
  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void;
  public function begin(camera:PerspectiveCamera, width:Float, height:Float, x:Float, y:Float):Bool;
  public function move(dx:Float, dy:Float):Void;
  public function finish(commit:Bool):Void;
  public function dispose():Void;
}

/** Optional numeric input and snap policy for a captured parameter gesture. */
interface PrecisionDrag {
  public function typeValue(key:haxeon.ui.core.UiKey):Bool;
  public function snapTo(stepMetres:Float, geometry:Bool = false):Void;
  public function canAccept():Bool;
}

/** A pending edit can span several independent pointer gestures. */
interface ViewportDraft {
  public function cancelDraft():Bool;
}
