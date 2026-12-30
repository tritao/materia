package app.viewport;

import haxeon.editor.ViewportLook;
import haxeon.ui.Color;

/** Neutral viewport gradient shared by the editor's 2D and 3D views (haxeon.editor.ViewportLook). */
class ViewportBackground {
  public static function top(dark:Bool = false):Color
    return dark ? Color.rgba(0.14, 0.16, 0.20, 1.0) : color(ViewportLook.backgroundTop());

  public static function bottom(dark:Bool = false):Color
    return dark ? Color.rgba(0.10, 0.12, 0.16, 1.0) : color(ViewportLook.backgroundBottom());

  static function color(rgb:Array<Float>):Color return Color.rgba(rgb[0], rgb[1], rgb[2], 1.0);
}
