package app.editor.chrome;

import app.project.ProjectVariantController;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.controls.Spinner;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;

/** Project scene selection; this view has no mission progress or playback controls. */
class ProjectVariantView {
  /**
   * `previewing` is set while a geometry preview is open, which locks the selection like a simulation does. `stop` ends
   * either; it is offered beside the reason for the lock.
   */
  public static function build(controller:ProjectVariantController, tokens:ThemeTokens, previewing:Bool = false,
      ?stop:() -> Void):View {
    final state = controller.snapshot();
    final rows:Array<Keyed> = [];
    function paragraph(text:String):Text
      return Text(text, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter));
    for (group in ["configuration", "study"]) {
      final variants = state.variants.filter(v -> v.kind == group);
      if (variants.length == 0) continue;
      final label = switch (group) {
        case "configuration":
          "Configuration";
        default:
          "Study";
      };
      final active = variants.count(v -> v.id == state.selected) == 1;
      final options:Array<SelectOption<String>> = [];
      // Only while nothing here is installed: it is then the current value, so choosing it changes nothing.
      if (!active) options.push(SelectOption<String>("choose", "Choose " + label.toLowerCase() + "…", ""));
      for (variant in variants) {
        options.push(SelectOption<String>("variant-" + variant.id,
          variant.label,
          variant.id));
      }
      final style = LayoutStyle();
      style.width = LayoutAxis.grow();
      final selectedValue = active && state.selected != null ? state.selected : "";
      final select = Select<String>(options, selectedValue, id -> {
        if (id != "") controller.select(id);
      }, style, enabled: state.switchAllowed, accessibilityLabel: label);
      rows.push(Keyed(group + "-label", Text(label, null, tokens.textSecondary)));
      // A select keeps the user's choice, so each attempt mounts a new one that names the installed variant.
      rows.push(Keyed(group + "-" + state.attempt, select));
    }
    final studies = state.variants.count(v -> v.kind == "study");
    if (studies > 0 && studies < state.variants.length)
      rows.push(Keyed("exclusive", paragraph("A study replaces the configuration. Only one is open at a time.")));
    if (state.activeLabel != null) {
      rows.push(Keyed("active",
        Text("Active: " + state.activeLabel, null, tokens.accent,
        TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    if (state.summary != "") rows.push(Keyed("summary", paragraph(state.summary)));
    final others = state.variants.filter(v -> v.id != state.selected && v.summary != "");
    if (others.length > 0) {
      rows.push(Keyed("compare",
        Button(controller.comparing ? "Hide other variants" : "Describe other variants", null,
        () -> controller.comparing = !controller.comparing)));
      if (controller.comparing) {
        for (variant in others)
          rows.push(Keyed("other-" + variant.id, paragraph(variant.label + ": " + variant.summary)));
      }
    }
    if (state.variants.length > 0) {
      if (state.simulationActive || previewing) {
        rows.push(Keyed("locked", paragraph(state.simulationActive
          ? "Variants are locked during a simulation. Stop it to switch."
          : "Variants are locked during a geometry preview. Stop it to switch.")));
        if (stop != null) {
          rows.push(Keyed("stop",
            Button("Stop", null, stop, leadingIcon: IconName.Stop, accessibilityLabel: "Stop to switch variants")));
        }
      } else if (!state.switchAllowed && !state.loading) {
        rows.push(Keyed("locked",
          paragraph("Variants are locked until the open dialog or file operation finishes.")));
      }
    }
    if (state.loading) {
      final progressStyle = LayoutStyle {
        width = LayoutAxis.grow(),
        childAlignY = LayoutAlignmentY.Center,
        childGap = 8
      };
      rows.push(Keyed("progress",
        Row([
          Keyed("spinner", Spinner("Loading project selection")),
          Keyed("status",
            Text(state.status, null, tokens.accent, TextStyleOverride.paragraph(TextWrap.WordCharacter)))
        ],
        progressStyle)));
      rows.push(Keyed("cancel", Button("Cancel", null, controller.cancel)));
    }
    if (state.error != null) {
      rows.push(Keyed("error",
        Text(state.error, null, tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      rows.push(Keyed("retry", Button("Try again", null, controller.retry, enabled: state.switchAllowed)));
    }
    if (state.variants.length == 0 && state.error == null) {
      rows.push(Keyed("empty",
        Text("This scene has no source project variants.")));
    }
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 6};
    return Column(rows, style);
  }
}
