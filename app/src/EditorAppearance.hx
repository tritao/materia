package app;

import haxeon.ui.Color;
import haxeon.ui.Length;
import haxeon.ui.theme.Theme;

/** Editor-specific surfaces and control colors shared by both theme variants. */
class EditorAppearance {
  public final theme:Theme;
  public final dark:Bool;
  public final canvas:Color;
  public final toolbar:Color;
  /** Toolbar surface while a simulation is active, so the non-editing state is visible at a glance. */
  public final toolbarSimulating:Color;

  public function new(?source:Theme) {
    theme = source == null ? Theme.light() : source;
    dark = theme.tokens.surface.red < 0.5;
    canvas = dark ? rgb(0.075, 0.09, 0.11) : rgb(0.945, 0.955, 0.97);
    toolbar = theme.tokens.surfaceRaised;
    var accent = theme.tokens.accent;
    toolbarSimulating = Color.rgba(toolbar.red + (accent.red - toolbar.red) * 0.22,
      toolbar.green + (accent.green - toolbar.green) * 0.22,
      toolbar.blue + (accent.blue - toolbar.blue) * 0.22,
      1.0);

    // The palette's own red is too faint for text. These have a contrast of at least 4.5 to 1 (WCAG AA) with every
    // surface token and with the canvas.
    theme.tokens.danger = dark ? rgb(0.96, 0.48, 0.49) : rgb(0.70, 0.10, 0.13);

    // Button labels take their size from the editor's sheet (EditorStyles).
    theme.tokens.bodyFontSize = Length.px(14.0);
    theme.tokens.labelFontSize = Length.px(13.0);
    theme.tokens.captionFontSize = Length.px(12.0);
  }

  static inline function rgb(red:Float, green:Float, blue:Float):Color return Color.rgba(red, green, blue, 1.0);
}
