package app.core.ui;

import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.style.StyleClass;
import haxeon.ui.style.StyleProperty;
import haxeon.ui.style.StyleSheet;
import haxeon.ui.style.StyleSheet.StyleSelector;
import haxeon.ui.style.StyleState;
import haxeon.ui.style.StyleValue;
import haxeon.ui.theme.ThemeRules;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;

/** The editor's rules, layered over the theme's; they refer to its tokens, so one sheet serves both color schemes. */
class EditorStyles {
  /**
   * A flat toolbar button, in the file bar, the viewport's and the panels' toolbars: no fill or outline until hovered,
   * pressed or selected, so a row of them reads as one strip and the one primary action stands out.
   */
  public static final ToolbarButton = StyleClass("toolbar-button");

  /** A toolbar's filled action (Play, or Save with unsaved changes): the theme's primary button at a toolbar button's height. */
  public static final ToolbarPrimary = StyleClass("toolbar-primary");

  /** The console's log: a sunken text area that the panel around it already frames, so it draws no outline. */
  public static final ConsoleLog = StyleClass("console-log");

  public static final HxonSource = StyleClass("hxon-source");

  /** Borderless label button inside a document tab container. */
  public static final DocTabLabel = StyleClass("doc-tab-label");

  /** Compact close button inside a document tab container. */
  public static final DocTabClose = StyleClass("doc-tab-close");

  /** Standard growing fill container layout used by editor dock panels. */
  public static function fillStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return style;
  }

  /** Standard wrapping action button row layout shared by panels and inspectors. */
  public static function actionRowStyle():LayoutStyle {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap,
      rowGap = 4.0
    };
    return style;
  }

  /** Standard vertical action button column layout shared by panels and menus. */
  public static function actionColumnStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 4.0};
    return style;
  }

  /** Padded surface of a full-panel inspector, to pass to `scrollingRows`. */
  public static function inspectorStyle(tokens:ThemeTokens):LayoutStyle {
    final style = fillStyle();
    style.padding = Insets(10.0, 10.0, 10.0, 10.0);
    style.background = tokens.surface;
    return style;
  }

  /** Metadata and property editors share one scroll document, so wrapping can grow naturally. */
  public static function scrollingRows(rows:Array<Keyed>, style:LayoutStyle, ?controller:ScrollController):View {
    final contentStyle = style;
    contentStyle.height = LayoutAxis.fit();
    final viewportStyle = style;
    viewportStyle.padding = Insets(0, 0, 0, 0);
    viewportStyle.childGap = 0;
    return ScrollView(Column(rows, contentStyle), viewportStyle, ScrollAxis.Vertical, controller);
  }

  /** Vertical stack of plain text lines, keyed by index. */
  public static function textLines(lines:Array<String>):View
    return Column([for (index in 0...lines.length) Keyed("line:" + index, Text(lines[index]))]);

  /** Standard uppercase/secondary panel section heading. */
  public static function sectionHeading(label:String, tokens:ThemeTokens, ?style:LayoutStyle):Text
    return Text(label, style, tokens.textSecondary, TextStyleOverride.text(Length.px(11.0), Length.px(0.8)));

  /** Lock notice shown by editor panels when a running/paused simulation prevents scene edits. */
  public static inline final SIMULATION_LOCK_HINT:String = "Simulation active. Press Stop to edit.";

  /** The lock hint with the Stop button beside it, shared across panels locked by active simulation. */
  public static function simulationLockHint(commands:CommandRegistry, tokens:ThemeTokens,
      context:BuildContext):View {
    final rowStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      childGap = 8.0,
      childAlignY = LayoutAlignmentY.Center
    };
    final textStyle = LayoutStyle {width = LayoutAxis.grow()};
    final stop = Button("Stop", null, () -> _ = commands.execute("sim.stop"),
      (context.commandFlags(commands, "sim.stop") & 1) != 0, leadingIcon: IconName.Stop,
      accessibilityLabel: "Stop simulation");
    return Row([
      Keyed("hint", Text(SIMULATION_LOCK_HINT, textStyle, tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))),
      Keyed("stop", stop)
    ], rowStyle);
  }

  @:processWide("the one application sheet, made on the editor's thread and never changed after")
  static var built:Null<StyleSheet> = null;

  /** The editor's application sheet, its rules made on first use, in cascade order. */
  public static function styles():StyleSheet {
    final made = built;
    if (made != null) return made;
    final sheet = StyleSheet("Materia");
    function background(color:KeyPath<ThemeTokens, haxeon.ui.Color>, state:StyleState):Void
      sheet.rule(select(state), [StyleValue.colorToken(StyleProperty.Background, color)]);
    // Button labels are a size below the body text.
    sheet.rule(StyleSelector.widget(Button.Kind), [StyleValue.fontSize(13.0)]);
    sheet.rule(select(), [
      StyleValue.height(LayoutAxis.fixed(28.0)),
      StyleValue.padding(Insets(7.0, 5.0, 7.0, 5.0)),
      StyleValue.background(ThemeRules.Clear),
      StyleValue.borderWidth(0.0),
      StyleValue.radiusToken(\ThemeTokens.radiusSmall)
    ]);
    background(\ThemeTokens.surfaceHover, StyleState.Hovered);
    background(\ThemeTokens.surfaceRaised, StyleState.Pressed);
    background(\ThemeTokens.selection, StyleState.Selected);
    sheet.rule(select(StyleState.FocusVisible), [
      StyleValue.background(ThemeRules.Clear),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.focusRing),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(select(StyleState.Selected).state(StyleState.FocusVisible),
      [StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.selection)]);
    sheet.rule(select(StyleState.Disabled), [StyleValue.background(ThemeRules.Clear), StyleValue.borderWidth(0.0)]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolbarPrimary), [
      StyleValue.height(LayoutAxis.fixed(28.0)),
      StyleValue.padding(Insets(10.0, 5.0, 10.0, 5.0))
    ]);
    sheet.rule(ThemeRules.select(haxeon.ui.widgets.text.TextField.Kind, ConsoleLog), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceSunken),
      StyleValue.borderWidth(0.0)
    ]);
    sheet.rule(ThemeRules.select(haxeon.ui.widgets.text.TextField.Kind, HxonSource), [
      StyleValue.borderWidth(0.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, DocTabLabel), [
      StyleValue.height(LayoutAxis.fixed(26.0)),
      StyleValue.padding(Insets(7.0, 0.0, 4.0, 0.0)),
      StyleValue.background(ThemeRules.Clear),
      StyleValue.borderWidth(0.0)
    ].concat([StyleValue.radiusToken(\ThemeTokens.radiusSmall)]));
    sheet.rule(ThemeRules.select(Button.Kind, DocTabLabel, StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceHover),
      StyleValue.borderWidth(0.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, DocTabLabel, StyleState.Pressed), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceRaised),
      StyleValue.borderWidth(0.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, DocTabLabel, StyleState.FocusVisible), [
      StyleValue.background(ThemeRules.Clear),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.focusRing),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, DocTabLabel, StyleState.Selected), [
      StyleValue.background(ThemeRules.Clear),
      StyleValue.borderWidth(0.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, DocTabLabel, StyleState.Selected).state(StyleState.Hovered), [
      StyleValue.background(ThemeRules.Clear),
      StyleValue.borderWidth(0.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, DocTabClose), [
      StyleValue.width(LayoutAxis.fixed(18.0)),
      StyleValue.height(LayoutAxis.fixed(18.0)),
      StyleValue.padding(Insets(2.0, 2.0, 2.0, 2.0)),
      StyleValue.background(ThemeRules.Clear),
      StyleValue.borderWidth(0.0)
    ].concat([StyleValue.radiusToken(\ThemeTokens.radiusSmall)]));
    sheet.rule(ThemeRules.select(Button.Kind, DocTabClose, StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceHover),
      StyleValue.borderWidth(0.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, DocTabClose, StyleState.FocusVisible), [
      StyleValue.background(ThemeRules.Clear),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.focusRing),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(haxeon.ui.style.StyleType("tree-view-row")),
      [StyleValue.radiusToken(\ThemeTokens.radiusSmall)]);
    built = sheet;
    return sheet;
  }

  static function select(?state:StyleState):StyleSelector
    return ThemeRules.select(Button.Kind, ToolbarButton, state);
}
