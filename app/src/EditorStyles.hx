package app;

import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.style.StyleClass;
import haxeon.ui.style.StyleProperty;
import haxeon.ui.style.StyleSheet;
import haxeon.ui.style.StyleSheet.StyleSelector;
import haxeon.ui.style.StyleState;
import haxeon.ui.style.StyleValue;
import haxeon.ui.theme.ThemeRules;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.controls.Button;

/** The editor's rules, layered over the theme's; they refer to its tokens, so one sheet serves both color schemes. */
class EditorStyles {
  /**
   * A flat toolbar button, in the file bar, the viewport's and the panels' toolbars: no fill or outline until hovered,
   * pressed or selected, so a row of them reads as one strip and the one primary action stands out.
   */
  public static final ToolbarButton = new StyleClass("toolbar-button");

  /** The toolbar's one filled action (Save): the theme's primary button at a toolbar button's height. */
  public static final ToolbarPrimary = new StyleClass("toolbar-primary");

  /** The console's log: a sunken text area that the panel around it already frames, so it draws no outline. */
  public static final ConsoleLog = new StyleClass("console-log");

  static var built:Null<StyleSheet> = null;

  /** The editor's application sheet, its rules made on first use, in cascade order. */
  public static function styles():StyleSheet {
    var made = built;
    if (made != null) return made;
    var sheet = new StyleSheet("Materia");
    function background(color:KeyPath<ThemeTokens, haxeon.ui.Color>, state:StyleState):Void
      sheet.rule(select(state), [StyleValue.colorToken(StyleProperty.Background, color)]);
    // Button labels are a size below the body text.
    sheet.rule(StyleSelector.widget(Button.Kind), [StyleValue.fontSize(13.0)]);
    sheet.rule(select(), [
      StyleValue.height(LayoutAxis.fixed(28.0)),
      StyleValue.padding(new Insets(7.0, 5.0, 7.0, 5.0)),
      StyleValue.background(ThemeRules.Clear),
      StyleValue.borderWidth(0.0)
    ].concat(StyleValue.radiusAllToken(\ThemeTokens.radiusSmall)));
    background(\ThemeTokens.surfaceHover, StyleState.Hovered);
    background(\ThemeTokens.surfaceRaised, StyleState.Pressed);
    background(\ThemeTokens.selection, StyleState.Selected);
    sheet.rule(select(StyleState.Focused), [
      StyleValue.background(ThemeRules.Clear),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.focusRing),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(select(StyleState.Selected).state(StyleState.Focused),
      [StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.selection)]);
    sheet.rule(select(StyleState.Disabled), [StyleValue.background(ThemeRules.Clear), StyleValue.borderWidth(0.0)]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolbarPrimary), [
      StyleValue.height(LayoutAxis.fixed(28.0)),
      StyleValue.padding(new Insets(10.0, 5.0, 10.0, 5.0))
    ]);
    sheet.rule(ThemeRules.select(haxeon.ui.widgets.text.TextField.Kind, ConsoleLog), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceSunken),
      StyleValue.borderWidth(0.0)
    ]);
    built = sheet;
    return sheet;
  }

  static function select(?state:StyleState):StyleSelector
    return ThemeRules.select(Button.Kind, ToolbarButton, state);
}
