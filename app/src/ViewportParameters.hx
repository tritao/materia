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
