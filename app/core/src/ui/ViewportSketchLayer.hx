package app.core.ui;

import app.core.workbench.ExtensionSlots.ExtensionMap;
import haxeon.ui.Canvas;

/** A point or direction in scene space. */
typedef SceneVector = {
  var x:Float;
  var y:Float;
  var z:Float;
}

/** The plane of the open sketch and what is drawn on it. */
interface SketchPlaneView {
  public function worldNormal():SceneVector;
  /** The scene point at a position in sketch units. */
  public function toWorld(x:Float, y:Float):SceneVector;
  /** Display polylines of the sketch's curves, each as x, y pairs in sketch units. */
  public function curves(deflection:Float):Array<Array<Float>>;
}

/** The grid a sketch is drawn on. */
class SketchGrid {
  /** The spacing of a sketch grid line for a pixel size: 1, 2 or 5 times a power of ten, about sixty pixels apart. */
  public static function spacing(pixel:Float):Float {
    final target = Math.max(pixel * 60.0, 1e-12);
    final power = Math.pow(10.0, Math.floor(Math.log(target) / Math.log(10.0)));
    for (factor in [1.0, 2.0, 5.0, 10.0]) {
      if (power * factor >= target) return power * factor;
    }
    return power * 10.0;
  }
}

/** What a modeling kit draws over one 3D view and reads of it, mainly while sketching. */
interface ViewportSketchLayer extends std.Disposable {
  /** Registers in one view's input extensions what the kit's viewport tools look up. */
  public function attachInputs(inputs:ExtensionMap):Void;
  public function paint(canvas:Canvas, width:Float, height:Float, gridVisible:Bool, pointerX:Float,
      pointerY:Float):Void;
  /**
   * The normal that the view should turn away from, once, after an edit left the camera looking straight along it.
   * Null when there is none, the camera is moving, or `blocked`.
   */
  public function pendingCameraTilt(cameraAnimating:Bool, blocked:Bool):Null<SceneVector>;
}
