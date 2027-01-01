package app.core.ui;

import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.LengthUnit;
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

  /** Uniform-grid studio tool tile inside CAD/Sketch dock panels. */
  public static final ToolTile = StyleClass("tool-tile");

  /** Subtle destructive studio tool tile (e.g. Delete). */
  public static final ToolTileDanger = StyleClass("tool-tile-danger");

  /** Compact toggle/action button inside floating viewport strips and panel headers. */
  public static final ToolTileCompact = StyleClass("tool-tile-compact");

  /** Full-width selectable entity list row (e.g. sketch constraints). */
  public static final EntityRow = StyleClass("entity-row");

  /** Collapsible studio section header bar matching `PropertyInspector.SectionHeaderClass`. */
  public static final SectionHeader = StyleClass("studio-section-header");

  /** Compact action/toggle button inside floating viewport context bars (preserves Primary/Secondary fills). */
  public static final ContextBarButton = StyleClass("context-bar-button");

  /** Composable 1 px bordered studio card class for `Column` containers. */
  public static final StudioCard = StyleClass("studio-card");

  /** Modifier class layered on `StudioCard` for accent-selected studio cards. */
  public static final StudioCardSelected = StyleClass("studio-card-selected");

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

    // Studio panel collapsible section headers (tinted bar with chevron, matching PropertyInspector).
    sheet.rule(ThemeRules.select(Button.Kind, SectionHeader), [
      StyleValue.height(LayoutAxis.fixed(26.0)),
      StyleValue.padding(Insets(6.0, 0.0, 6.0, 0.0)),
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceSunken),
      StyleValue.borderWidth(0.0),
      StyleValue.radiusToken(\ThemeTokens.radiusSmall),
      StyleValue.fontSize(11.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, SectionHeader, StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceHover)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, SectionHeader, StyleState.Pressed), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceRaised)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, SectionHeader, StyleState.FocusVisible), [
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.focusRing),
      StyleValue.borderWidth(1.0)
    ]);

    // Studio uniform-grid tool tiles (Sketch & CAD Part Tools).
    sheet.rule(ThemeRules.select(Button.Kind, ToolTile), [
      StyleValue.height(LayoutAxis.fixed(28.0)),
      StyleValue.padding(Insets(5.0, 0.0, 5.0, 0.0)),
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceRaised),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.border),
      StyleValue.borderWidth(1.0),
      StyleValue.radiusToken(\ThemeTokens.radiusSmall),
      StyleValue.fontSize(12.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTile, StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceHover),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.borderStrong)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTile, StyleState.Pressed), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceSunken)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTile, StyleState.Selected), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.selection),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.accent),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTile, StyleState.Selected).state(StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.selection),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.accent),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTile, StyleState.FocusVisible), [
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.focusRing),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTile, StyleState.Disabled), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceSunken),
      StyleValue.borderWidth(0.0)
    ]);

    // Subtle destructive tool tile (e.g. Delete).
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileDanger), [
      StyleValue.height(LayoutAxis.fixed(28.0)),
      StyleValue.padding(Insets(6.0, 0.0, 6.0, 0.0)),
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceRaised),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.border),
      StyleValue.colorToken(StyleProperty.TextColor, \ThemeTokens.danger),
      StyleValue.borderWidth(1.0),
      StyleValue.radiusToken(\ThemeTokens.radiusSmall),
      StyleValue.fontSize(12.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileDanger, StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.dangerSurface),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.danger)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileDanger, StyleState.Pressed), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.dangerSurface)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileDanger, StyleState.FocusVisible), [
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.focusRing),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileDanger, StyleState.Disabled), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceSunken),
      StyleValue.borderWidth(0.0)
    ]);

    // Compact toggle/action button for floating strips and header quick-actions.
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileCompact), [
      StyleValue.height(LayoutAxis.fixed(24.0)),
      StyleValue.padding(Insets(6.0, 0.0, 6.0, 0.0)),
      StyleValue.background(ThemeRules.Clear),
      StyleValue.borderWidth(0.0),
      StyleValue.radiusToken(\ThemeTokens.radiusSmall),
      StyleValue.fontSize(11.5)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileCompact, StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceHover)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileCompact, StyleState.Pressed), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceSunken)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileCompact, StyleState.Selected), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.selection),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.accent),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileCompact, StyleState.Selected).state(StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.selection),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.accent),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileCompact, StyleState.FocusVisible), [
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.focusRing),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, ToolTileCompact, StyleState.Disabled), [
      StyleValue.background(ThemeRules.Clear),
      StyleValue.borderWidth(0.0)
    ]);

    // Full-width selectable entity list row (e.g. sketch constraints).
    sheet.rule(ThemeRules.select(Button.Kind, EntityRow), [
      StyleValue.height(LayoutAxis.fixed(26.0)),
      StyleValue.padding(Insets(4.0, 0.0, 4.0, 0.0)),
      StyleValue.background(ThemeRules.Clear),
      StyleValue.borderWidth(0.0),
      StyleValue.radiusToken(\ThemeTokens.radiusSmall),
      StyleValue.fontSize(12.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, EntityRow, StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceHover)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, EntityRow, StyleState.Pressed), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceSunken)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, EntityRow, StyleState.Selected), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.selection),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.accent),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, EntityRow, StyleState.Selected).state(StyleState.Hovered), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.selection),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.accent),
      StyleValue.borderWidth(1.0)
    ]);
    sheet.rule(ThemeRules.select(Button.Kind, EntityRow, StyleState.FocusVisible), [
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.focusRing),
      StyleValue.borderWidth(1.0)
    ]);

    // Compact action/toggle button for floating viewport context bars; leaves fill/border to Primary/Secondary rules.
    sheet.rule(ThemeRules.select(Button.Kind, ContextBarButton), [
      StyleValue.height(LayoutAxis.fixed(26.0)),
      StyleValue.padding(Insets(6.0, 0.0, 6.0, 0.0)),
      StyleValue.length(StyleProperty.ChildGap, 4.0, LengthUnit.Px)
    ]);

    // Composable 1 px bordered studio cards for dock inspectors, machine axes, and mission details.
    sheet.rule(StyleSelector.widget(Column.Kind).className(StudioCard), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.surfaceRaised),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.border),
      StyleValue.borderWidth(1.0),
      StyleValue.radiusToken(\ThemeTokens.radiusMedium)
    ]);
    sheet.rule(StyleSelector.widget(Column.Kind).className(StudioCard).className(StudioCardSelected), [
      StyleValue.colorToken(StyleProperty.Background, \ThemeTokens.selection),
      StyleValue.colorToken(StyleProperty.BorderColor, \ThemeTokens.accent)
    ]);
    built = sheet;
    return sheet;
  }

  static function select(?state:StyleState):StyleSelector
    return ThemeRules.select(Button.Kind, ToolbarButton, state);
}
