package app.editor;

import app.ProjectVariantController;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Spinner;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;

/** Project scene selection; this view has no mission progress or playback controls. */
class ProjectVariantView {
  /** `previewing` is set while a geometry preview is open, which locks the selection like a simulation does. */
  public static function build(controller:ProjectVariantController, tokens:ThemeTokens, previewing:Bool = false):View {
    var state = controller.snapshot(), rows:Array<Keyed> = [];
    for (group in ["configuration", "study"]) {
      var variants = state.variants.filter(v -> v.kind == group);
      if (variants.length == 0) continue;
      var label = switch (group) {
        case "configuration":
          "Configuration";
        default:
          "Study";
      };
      var active = variants.filter(v -> v.id == state.selected).length == 1;
      var options:Array<SelectOption<String>> = [];
      // Only while nothing here is installed: it is then the current value, so choosing it changes nothing.
      if (!active) options.push(new SelectOption<String>("choose", "Choose " + label.toLowerCase() + "…", ""));
      for (variant in variants) options.push(new SelectOption<String>("variant-" + variant.id,
        variant.label,
        variant.id));
      var style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      var selectedValue = active && state.selected != null ? state.selected : "";
      var select = new Select<String>(options, selectedValue, id -> {
        if (id != "") controller.select(id);
      }, style, enabled: state.switchAllowed, accessibilityLabel: label);
      rows.push(new Keyed(group + "-label", new Text(label, null, tokens.textSecondary)));
      // A select keeps the user's choice, so each attempt mounts a new one that names the installed variant.
      rows.push(new Keyed(group + "-" + state.attempt, select));
    }
    if (state.summary != "") rows.push(new Keyed("summary",
      new Text(state.summary, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    if (state.simulationActive) rows.push(new Keyed("locked",
      new Text("Stop simulation to change the project selection.", null, tokens.textSecondary)));
    else if (previewing && state.variants.length > 0) rows.push(new Keyed("locked",
      new Text("Stop preview to switch variants.", null, tokens.textSecondary)));
    if (state.loading) {
      var progressStyle = new LayoutStyle();
      progressStyle.width = LayoutAxis.grow();
      progressStyle.childAlignY = LayoutAlignmentY.Center;
      progressStyle.childGap = 8;
      rows.push(new Keyed("progress",
        new Row([
          new Keyed("spinner", new Spinner("Loading project selection")),
          new Keyed("status",
            new Text(state.status, null, tokens.accent, TextStyleOverride.paragraph(TextWrap.WordCharacter)))
        ],
        progressStyle)));
      rows.push(new Keyed("cancel", new Button("Cancel", null, controller.cancel)));
    }
    if (state.error != null) {
      rows.push(new Keyed("error",
        new Text(state.error, null, tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      rows.push(new Keyed("retry", new Button("Try again", null, controller.retry, enabled: state.switchAllowed)));
    }
    if (state.variants.length == 0 && state.error == null) rows.push(new Keyed("empty",
      new Text("This scene has no source project variants.")));
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.childGap = 6;
    return new Column(rows, style);
  }

  /** Everything the view shows of a state; its variants are listed by id, label and kind. */
  static function stateKey(state:app.ProjectVariantController.ProjectVariantState):String {
    return [for (variant in state.variants) variant.id + "\t" + variant.label + "\t" + variant.kind].join("\n") + "|"
      + state.selected
      + "|" + state.summary + "|" + state.switchAllowed + "|" + state.simulationActive + "|" + state.loading + "|"
      + state.status
      + "|" + state.error + "|" + state.attempt;
  }
}
