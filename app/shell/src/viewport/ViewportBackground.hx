package app.viewport;

import haxeon.ui.Color;

/** Neutral viewport gradient shared by the editor's 2D and 3D views (delegates to `ViewportPalette`). */
class ViewportBackground {
  public static function top(dark:Bool = false):Color
    return (dark ? ViewportPalette.dark() : ViewportPalette.light()).backdropTop;

  public static function bottom(dark:Bool = false):Color
    return (dark ? ViewportPalette.dark() : ViewportPalette.light()).backdropBottom;
}
