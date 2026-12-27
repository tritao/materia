package app.editor.machine;

import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;

/** Compact scenario selection, independent of the simulation and document lifecycle. */
class HobberScenarioSelector {
  static final choices:Array<{id:String, label:String}> = [
    {id: "idle", label: "Idle / doors"},
    {id: "cutting", label: "Cutting"},
    {id: "loading", label: "Load / cut / unload"}
  ];
  static inline final hint:String = "Select a scenario, then press Play.";

  /** `notice` says why the scenario cannot change now, or what changing it would lose. */
  public static function build(tokens:ThemeTokens, selected:String, enabled:Bool, select:(String) -> Void,
      width:Float, status:Null<String>, ?notice:String):View {
    var explanation = (notice ?? hint) + (status == null ? "" : "\n" + status);
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(32),
      childAlignY = LayoutAlignmentY.Center,
      childGap = 8,
      padding = new Insets(8, 2, 8, 2)
    };
    var cells:Array<Keyed> = [new Keyed("label",
      help(new Text("Scenario", null, tokens.textSecondary, TextStyleOverride.text(Length.px(12))), explanation))];
    var change:(String) -> Void = id -> {
      if (id != selected) select(id);
    };
    if (width < 440) {
      var selectStyle = new LayoutStyle {
        width = LayoutAxis.grow(0, 280),
        height = LayoutAxis.fixed(28),
        padding = new Insets(8, 0, 8, 0)
      };
      var control = new Select<String>([for (choice in choices)
        new SelectOption<String>(choice.id, choice.label, choice.id)], selected, change, selectStyle, enabled:,
        accessibilityLabel: "Scenario");
      cells.push(new Keyed("selector", help(control, explanation, true)));
    } else {
      var segments:Array<Keyed> = [];
      for (choice in choices) {
        var id = choice.id;
        var buttonStyle = new LayoutStyle {height = LayoutAxis.fixed(24), padding = new Insets(8, 0, 8, 0)};
        if (selected == id) buttonStyle.background = tokens.selection;
        buttonStyle.radius = CornerRadii.all(4);
        var button = new Button(choice.label, buttonStyle, () -> change(id), enabled, ButtonVariant.Navigation,
          selected == id, [app.ui.EditorStyles.ToolbarButton], null, null, null, null,
          new Text(choice.label, null, enabled && selected == id ? tokens.textPrimary : tokens.textSecondary,
          TextStyleOverride.combine(TextStyleOverride.text(Length.px(13)), TextStyleOverride.paragraph(TextWrap.None))),
          null,
          null, "Scenario: " + choice.label);
        segments.push(new Keyed(id, help(button, explanation)));
      }
      var groupStyle = new LayoutStyle {childGap = 2, padding = new Insets(1, 1, 1, 1)};
      cells.push(new Keyed("selector", new Row(segments, groupStyle)));
    }
    var state = notice == null ? status : status == null ? notice : notice + " · " + status;
    if (state != null && width >= 560) {
      cells.push(new Keyed("state",
        new MiddleEllipsisText(state, false,
        TextStyleOverride.combine(TextStyleOverride.text(Length.px(12)),
        TextStyleOverride.foreground(tokens.textSecondary)))));
    }
    return new Row(cells, style);
  }

  static function help(anchor:View, explanation:String, fillAnchor:Bool = false):Tooltip
    return new Tooltip(anchor, new Text(explanation), placement: TooltipPlacement.Right, fillAnchor:);
}
