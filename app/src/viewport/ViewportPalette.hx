package app.viewport;

import haxeon.editor.ViewportLook;
import haxeon.ui.Color;
import haxeon.ui.theme.ThemeTokens;
import std.collections.ReadonlyArray;

private typedef ViewportPaletteSpec = {
  final isDark:Bool;
  final backdropTop:Color;
  final backdropBottom:Color;
  final gridLightLines:Bool;
  final cubeRingFill:Color;
  final cubeFaceRgb:ReadonlyArray<Float>;
  final cubeFaceAlpha:Float;
  final cubeFaceHover:Color;
  final cubeEdge:Color;
  final cubeLabel:Color;
  final cubeLabelHover:Color;
  final isoFill:Color;
  final isoHoverFill:Color;
  final isoLabel:Color;
}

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

  function new(spec:ViewportPaletteSpec) {
    isDark = spec.isDark;
    backdropTop = spec.backdropTop;
    backdropBottom = spec.backdropBottom;
    gridLightLines = spec.gridLightLines;
    cubeRingFill = spec.cubeRingFill;
    cubeFaceRgb = spec.cubeFaceRgb;
    cubeFaceAlpha = spec.cubeFaceAlpha;
    cubeFaceHover = spec.cubeFaceHover;
    cubeEdge = spec.cubeEdge;
    cubeLabel = spec.cubeLabel;
    cubeLabelHover = spec.cubeLabelHover;
    isoFill = spec.isoFill;
    isoHoverFill = spec.isoHoverFill;
    isoLabel = spec.isoLabel;
  }

  public static function fromTokens(tokens:ThemeTokens):ViewportPalette
    return tokens.isDark ? dark() : light();

  public static function light():ViewportPalette {
    final top = ViewportLook.backgroundTop();
    final bottom = ViewportLook.backgroundBottom();
    return ViewportPalette({
      isDark: false,
      backdropTop: Color.rgba(top[0], top[1], top[2], 1.0),
      backdropBottom: Color.rgba(bottom[0], bottom[1], bottom[2], 1.0),
      gridLightLines: false,
      cubeRingFill: Color.rgba(0.11, 0.13, 0.16, 0.42),
      cubeFaceRgb: [0.86, 0.89, 0.93],
      cubeFaceAlpha: 0.92,
      cubeFaceHover: Color.rgba(0.27, 0.54, 0.95, 0.96),
      cubeEdge: Color.rgba(0.18, 0.22, 0.28, 0.85),
      cubeLabel: Color.rgba(0.13, 0.16, 0.21, 0.95),
      cubeLabelHover: Color.rgba(1.0, 1.0, 1.0, 1.0),
      isoFill: Color.rgba(0.14, 0.17, 0.22, 0.78),
      isoHoverFill: Color.rgba(0.27, 0.54, 0.95, 0.96),
      isoLabel: Color.rgba(0.95, 0.97, 1.0, 0.95)
    });
  }

  public static function dark():ViewportPalette {
    return ViewportPalette({
      isDark: true,
      backdropTop: Color.rgba(0.14, 0.16, 0.20, 1.0),
      backdropBottom: Color.rgba(0.10, 0.12, 0.16, 1.0),
      gridLightLines: true,
      cubeRingFill: Color.rgba(0.06, 0.08, 0.11, 0.58),
      cubeFaceRgb: [0.27, 0.31, 0.38],
      cubeFaceAlpha: 0.94,
      cubeFaceHover: Color.rgba(0.27, 0.54, 0.95, 0.96),
      cubeEdge: Color.rgba(0.55, 0.62, 0.72, 0.55),
      cubeLabel: Color.rgba(0.90, 0.93, 0.98, 0.95),
      cubeLabelHover: Color.rgba(1.0, 1.0, 1.0, 1.0),
      isoFill: Color.rgba(0.20, 0.24, 0.31, 0.92),
      isoHoverFill: Color.rgba(0.27, 0.54, 0.95, 0.96),
      isoLabel: Color.rgba(0.95, 0.97, 1.0, 0.95)
    });
  }
}
