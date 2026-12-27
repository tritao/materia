package app.editor.sketch;

import app.ui.PerspectiveCamera;
import cadkit.modeling.Vector;
import cadkit.sketch.edit.SketchSpace;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;

/** Where a viewport point is on the sketch plane, and how big a screen pixel is there (both in sketch units). */
class SketchViewportPoint {
  public final x:Float;
  public final y:Float;
  public final pixel:Float;

  public function new(x:Float, y:Float, pixel:Float) {
    this.x = x;
    this.y = y;
    this.pixel = pixel;
  }
}

/** Turning viewport events into what the sketch editor takes: sketch coordinates and key names. */
class SketchViewportInput {
  /** Two presses this close in time (seconds) and place (pixels) make a double click. */
  public static inline final DOUBLE_CLICK_SECONDS:Float = 0.4;
  public static inline final DOUBLE_CLICK_PIXELS:Float = 5.0;

  /**
   * The sketch-plane point under a viewport point, through the sketch's own space (so its unit and the part's placement count), with the size of
   * a pixel there; null when the view ray misses the plane (parallel or pointing away).
   */
  public static function toSketch(space:SketchSpace, camera:PerspectiveCamera, localX:Float, localY:Float, width:Float,
      height:Float):Null<SketchViewportPoint> {
    var here = hit(space, camera, localX, localY, width, height);
    if (here == null) return null;
    var aside = hit(space, camera, localX + 1.0, localY, width, height);
    var below = hit(space, camera, localX, localY + 1.0, width, height);
    var size = 0.0;
    if (aside != null) {
      size = Math.max(size,
        Math.sqrt((aside.x - here.x) * (aside.x - here.x) + (aside.y - here.y) * (aside.y - here.y)));
    }
    if (below != null) {
      size = Math.max(size,
        Math.sqrt((below.x - here.x) * (below.x - here.x) + (below.y - here.y) * (below.y - here.y)));
    }
    if (!(size > 0) || !Math.isFinite(size)) return null;
    return new SketchViewportPoint(here.x, here.y, size);
  }

  static function hit(space:SketchSpace, camera:PerspectiveCamera, localX:Float, localY:Float, width:Float,
      height:Float):Null<{
        x:Float,
        y:Float
      }> {
    var ray = camera.screenRay(localX, localY, Math.max(1.0, width), Math.max(1.0, height));
    return space.rayToLocal(new Vector(ray.originX, ray.originY, ray.originZ),
      new Vector(ray.directionX, ray.directionY, ray.directionZ));
  }

  /**
   * The sketch scope's name for a key ("l", "Escape", "ctrl+z", ...), or null for one it does not use. Keypad keys have the names of their
   * main-row counterparts, and a comma is a decimal point.
   */
  public static function keyName(key:UiKey, modifiers:UiModifier):Null<String> {
    var code = key.rawValue;
    final keypad = UiKey.Kp0.rawValue;
    var name:Null<String> = null;
    if (code >= 65 && code <= 90) name = String.fromCharCode(code + 32);
    else if (code >= 48 && code <= 57) name = String.fromCharCode(code);
    else if (code >= keypad && code <= keypad + 9) name = String.fromCharCode(48 + code - keypad);
    else if (key == UiKey.Period || key == UiKey.Comma || key == UiKey.KpDecimal) name = ".";
    else if (key == UiKey.Minus || key == UiKey.KpSubtract) name = "-";
    else if (key == UiKey.Escape) name = "Escape";
    else if (key == UiKey.Enter || key == UiKey.KpEnter) name = "Enter";
    else if (key == UiKey.Delete) name = "Delete";
    else if (key == UiKey.Backspace) name = "Backspace";
    else if (key == UiKey.Tab) name = "Tab";
    if (name == null) return null;
    var control = modifiers.contains(UiModifier.Control) || modifiers.contains(UiModifier.Super);
    var shift = modifiers.contains(UiModifier.Shift);
    if (control) return "ctrl+" + (shift ? "shift+" : "") + name;
    if (shift && name.codePointCount() == 1 && code >= 65 && code <= 90) return name.toUpperCase();
    return name;
  }
}
