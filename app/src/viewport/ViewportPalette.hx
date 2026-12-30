package app.viewport;

import haxeon.editor.ViewportLook;
import haxeon.ui.Color;
import haxeon.ui.theme.ThemeTokens;
import std.collections.ReadonlyArray;

/**
 * Immutable visual palette for 3D perspective viewports (backdrop gradient, workplane grid polarity,
 * and ViewCube chrome), derived declaratively from `ThemeTokens`.
 */
class ViewportPalette {
  public final isDark:Bool;
  public final backdropTop:Color;
  public final backdropBottom:Color;
  public final gridLightLines:Bool;

  public final cubeRingFill:Color;
  public final cubeFaceRgb:ReadonlyArray<Float>;
  public final cubeFaceAlpha:Float;
  public final cubeFaceHover:Color;
  public final cubeEdge:Color;
  public final cubeLabel:Color;
  public final cubeLabelHover:Color;
  public final isoFill:Color;
  public final isoHoverFill:Color;
  public final isoLabel:Color;

  function new(isDark:Bool, backdropTop:Color, backdropBottom:Color, gridLightLines:Bool,
      cubeRingFill:Color, cubeFaceRgb:ReadonlyArray<Float>, cubeFaceAlpha:Float, cubeFaceHover:Color,
      cubeEdge:Color, cubeLabel:Color, cubeLabelHover:Color, isoFill:Color, isoHoverFill:Color, isoLabel:Color) {
    this.isDark = isDark;
    this.backdropTop = backdropTop;
    this.backdropBottom = backdropBottom;
    this.gridLightLines = gridLightLines;
    this.cubeRingFill = cubeRingFill;
    this.cubeFaceRgb = cubeFaceRgb;
    this.cubeFaceAlpha = cubeFaceAlpha;
    this.cubeFaceHover = cubeFaceHover;
    this.cubeEdge = cubeEdge;
    this.cubeLabel = cubeLabel;
    this.cubeLabelHover = cubeLabelHover;
    this.isoFill = isoFill;
    this.isoHoverFill = isoHoverFill;
    this.isoLabel = isoLabel;
  }

  public static function fromTokens(tokens:ThemeTokens):ViewportPalette
    return tokens.isDark ? dark() : light();

  public static function light():ViewportPalette {
    final top = ViewportLook.backgroundTop();
    final bottom = ViewportLook.backgroundBottom();
    return ViewportPalette(false,
      Color.rgba(top[0], top[1], top[2], 1.0),
      Color.rgba(bottom[0], bottom[1], bottom[2], 1.0),
      false,
      Color.rgba(0.11, 0.13, 0.16, 0.42),
      [0.86, 0.89, 0.93],
      0.92,
      Color.rgba(0.27, 0.54, 0.95, 0.96),
      Color.rgba(0.18, 0.22, 0.28, 0.85),
      Color.rgba(0.13, 0.16, 0.21, 0.95),
      Color.rgba(1.0, 1.0, 1.0, 1.0),
      Color.rgba(0.14, 0.17, 0.22, 0.78),
      Color.rgba(0.27, 0.54, 0.95, 0.96),
      Color.rgba(0.95, 0.97, 1.0, 0.95));
  }

  public static function dark():ViewportPalette {
    return ViewportPalette(true,
      Color.rgba(0.14, 0.16, 0.20, 1.0),
      Color.rgba(0.10, 0.12, 0.16, 1.0),
      true,
      Color.rgba(0.06, 0.08, 0.11, 0.58),
      [0.27, 0.31, 0.38],
      0.94,
      Color.rgba(0.27, 0.54, 0.95, 0.96),
      Color.rgba(0.55, 0.62, 0.72, 0.55),
      Color.rgba(0.90, 0.93, 0.98, 0.95),
      Color.rgba(1.0, 1.0, 1.0, 1.0),
      Color.rgba(0.20, 0.24, 0.31, 0.92),
      Color.rgba(0.27, 0.54, 0.95, 0.96),
      Color.rgba(0.95, 0.97, 1.0, 0.95));
  }
}
