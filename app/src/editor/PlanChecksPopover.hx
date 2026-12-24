package app.editor;

import app.ArchitectureSession.BuildingWarning;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;

/**
 * The warnings of every level, each with a way to the element. A room without a way out also leads to the Door tool, and
 * a door whose leaf is in the way can be made to open to the other side.
 */
class PlanChecksPopover {
  /** The card is narrower in a pane that is, so its buttons are never cut off. */
  static inline final WIDTH = 288.0;
  static inline final MAX_LIST_HEIGHT = 300.0;

  /** Whether a door on the warned room would resolve `reason`. */
  static function needsDoor(reason:String):Bool
    return reason == "No clear entrance" || reason == "No route to exterior";

  /** Whether opening to the other side of its wall may clear the leaf of the warned door. */
  static function needsFlip(reason:String):Bool
    return reason.startsWith("Door swing hits ") || reason.startsWith("Swing conflicts with ");

  /** Shows the door before turning it, so that the change is seen and its hinge can be flipped next. */
  static function flipSwing(state:ArchitectureSession, warning:BuildingWarning):Void {
    state.showWarning(warning);
    state.create(archkit.Authoring.flipDoor(state.plan, warning.elementId, false));
  }

  public static function count(warnings:Int):String return warnings + (warnings == 1 ? " warning" : " warnings");

  public static function build(state:ArchitectureSession, warnings:Array<BuildingWarning>, tokens:ThemeTokens):View {
    final small = TextStyleOverride.text(Length.px(12.0));
    final wrapped = TextStyleOverride.combine(small, TextStyleOverride.paragraph(TextWrap.Word));
    final grow = new LayoutStyle();
    grow.width = LayoutAxis.grow();
    final rows:Array<Keyed> = [];
    final named = new Map<String, Bool>();
    var level = "";
    for (warning in warnings) {
      if (warning.levelId != level) {
        level = warning.levelId;
        rows.push(new Keyed("level-" + level, new Text(warning.levelLabel, grow, tokens.textSecondary, small)));
      }
      // Two elements may have the same name on the same level, or on levels of the same name.
      var name = warning.elementLabel + " on " + warning.levelLabel;
      if (named.exists(name)) name += " #" + warning.elementId;
      named.set(name, true);
      rows.push(new Keyed("warning-" + level + "-" + warning.elementId, row(state, warning, name, wrapped, tokens)));
    }
    final list = new LayoutStyle();
    list.width = LayoutAxis.grow();
    list.childGap = 8.0;
    final viewport = new LayoutStyle();
    viewport.width = LayoutAxis.grow();
    viewport.height = LayoutAxis.fit(0.0, MAX_LIST_HEIGHT);
    final heading = TextStyleOverride.text(Length.px(11.0), Length.px(0.8));
    // Unlike the display options, this text is read closely, so the drawing must not show through it.
    final card = ViewportOverlayCard.card([
      new Keyed("title", new Text("BUILDING CHECKS", null, tokens.textSecondary, heading)),
      new Keyed("list", new ScrollView(new Column(rows, list), viewport, label: "Building warnings",
        containScroll: true))
    ], tokens, LayoutAxis.grow(0.0, WIDTH, 1.0, 0.0), new Insets(10.0, 8.0, 10.0, 10.0), 8.0, 1.0);
    return ViewportOverlayCard.cornerLayer("plan-checks-popover", card, LayoutAlignmentX.End,
      LayoutDistribution.Start);
  }

  static function row(state:ArchitectureSession, warning:BuildingWarning, name:String, wrapped:Null<TextStyleOverride>,
      tokens:ThemeTokens):View {
    final button = new LayoutStyle();
    button.width = LayoutAxis.grow();
    button.padding = new Insets(6.0, 4.0, 6.0, 4.0);
    final reason = new LayoutStyle();
    reason.width = LayoutAxis.grow();
    reason.padding = new Insets(6.0, 0.0, 6.0, 0.0);
    final text = new LayoutStyle();
    // From a zero basis, a long name is shortened instead of pushing the fix out of the card.
    text.width = LayoutAxis.grow(0.0, 0.0, 1.0, 0.0);
    text.childGap = 2.0;
    final cells = [new Keyed("about", new Column([
      new Keyed("go", new Button(warning.elementLabel, button, () -> state.showWarning(warning), null,
        ButtonVariant.Navigation, ellipsizeLabel: true,
        accessibilityLabel: "Go to " + name + ": " + warning.reason)),
      new Keyed("reason", new Text(warning.reason, reason, tokens.textSecondary, wrapped))
    ], text))];
    if (needsDoor(warning.reason)) cells.push(new Keyed("door", new Button("Add door", null,
      () -> state.addDoorFor(warning), null, ButtonVariant.Secondary, accessibilityLabel: "Add door to " + name)));
    else if (needsFlip(warning.reason)) cells.push(new Keyed("flip", new Button("Flip swing", null,
      () -> flipSwing(state, warning), null, ButtonVariant.Secondary, accessibilityLabel: "Flip swing of " + name)));
    final style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.direction = LayoutDirection.LeftToRight;
    style.childAlignY = LayoutAlignmentY.Center;
    style.childGap = 6.0;
    return new Row(cells, style);
  }
}
