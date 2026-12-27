package app.core.ui;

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

/** Optional click-to-type inline numeric editor active on a viewport handle pill without holding mouse drag. */
interface InlineNumericEdit {
  public function isEditingInline():Bool;
  public function typeInlineKey(key:haxeon.ui.core.UiKey):Bool;
  public function commitInline():Bool;
  public function cancelInline():Void;
}

/** A pending edit can span several independent pointer gestures. */
interface ViewportDraft {
  /** True while a deferred preview needs another owner frame. */
  public function preparePreview():Bool;
  public function previewKey():String;
  public function applyPreview(view:nativekit.scene.SceneView):Void;
  /** World bounds in scene metres for camera clipping. */
  public function previewBounds():Null<Array<Float>>;
  public function cancelDraft():Bool;
}
