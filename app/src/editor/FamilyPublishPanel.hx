package app.editor;

import app.FamilyDraft;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Checkbox;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;

/** Collapsible section of the part inspector that publishes a linked part as a family. */
class FamilyPublishPanel {
  static inline final LIST_ROWS = 6;
  static inline final LIST_HEIGHT = 160.0;

  public static function build(draft:FamilyDraft, enabled:Bool, context:BuildContext):View {
    final tokens = context.theme.tokens;
    final wrap = TextStyleOverride.paragraph(TextWrap.Word);
    final style = new LayoutStyle {
      width = LayoutAxis.stretch(),
      padding = new Insets(6, 10, 8, 10),
      childGap = 6,
      background = tokens.surface
    };
    final rows = [new Keyed("disclosure", new Button("Publish family", null,
      () -> draft.expanded = !draft.expanded, null, ButtonVariant.Navigation,
      leadingIcon: draft.expanded ? IconName.ChevronDown : IconName.ChevronRight,
      accessibilityLabel: (draft.expanded ? "Collapse" : "Expand") + " publish family"))];
    if (!draft.expanded) return new Column(rows, style);

    if (draft.published) {
      rows.push(new Keyed("message", new Text(draft.message, null, tokens.success, wrap)));
      return new Column(rows, style);
    }
    final editable = enabled;
    rows.push(new Keyed("scope",
      new Text("Saves the selected inputs and connector in the project file.", null, tokens.textSecondary, wrap)));
    if (draft.inputs.length == 0) rows.push(new Keyed("empty",
      new Text("No named literal lengths to use as parameters.", null, tokens.textSecondary, wrap)));
    else {
      final choices = [for (input in draft.inputs) new Keyed("input-" + input.id,
        new Checkbox(input.name, draft.selected(input.id), _ -> draft.toggle(input.id), enabled: editable))];
      final list = new Column(choices, new LayoutStyle {width = LayoutAxis.stretch(), childGap = 4});
      rows.push(new Keyed("parameters", draft.inputs.length <= LIST_ROWS ? list : new ScrollView(list,
        new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(LIST_HEIGHT)},
        ScrollAxis.Vertical)));
    }
    rows.push(new Keyed("base", new Checkbox("Base face connector at origin", draft.base,
      value -> draft.base = value, enabled: editable)));
    rows.push(new Keyed("publish", new Button("Publish", null,
      () -> draft.publish(), editable, ButtonVariant.Primary)));
    if (draft.message != "") rows.push(new Keyed("message",
      new Text(draft.message, null, tokens.danger, wrap)));
    return new Column(rows, style);
  }
}
