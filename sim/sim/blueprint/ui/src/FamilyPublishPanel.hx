package materia.sim.blueprint.ui;

import app.core.ui.EditorStyles;
import app.core.ui.StudioPanel;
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

/** Minimal observable draft contract rendered by `FamilyPublishPanel`. */
interface FamilyPublishDraft {
  public final inputs:Array<{id:String, name:String}>;
  public var expanded:Bool;
  public var base:Bool;
  public private(set) var message:String;
  public private(set) var failed:Bool;
  public private(set) var published:Bool;
  public function selected(key:String):Bool;
  public function toggle(key:String):Void;
  public function publish():Void;
}

/** Collapsible section of the part inspector that publishes a linked part as a family. */
class FamilyPublishPanel {
  static inline final LIST_ROWS = 6;
  static inline final LIST_HEIGHT = 160.0;

  public static function build(draft:FamilyPublishDraft, enabled:Bool, context:BuildContext):View {
    final tokens = context.theme.tokens;
    final wrap = TextStyleOverride.paragraph(TextWrap.Word);
    final style = LayoutStyle {
      width = LayoutAxis.stretch(),
      padding = Insets(6, 10, 8, 10),
      childGap = 6,
      background = tokens.surface
    };
    final rows = [Keyed("disclosure", Button("Publish family", null,
      () -> draft.expanded = !draft.expanded, null, ButtonVariant.Navigation,
      classes: [EditorStyles.SectionHeader], leadingIcon: draft.expanded ? IconName.ChevronDown : IconName.ChevronRight,
      accessibilityLabel: (draft.expanded ? "Collapse" : "Expand") + " publish family"))];
    if (!draft.expanded) return Column(rows, style);

    final editable = enabled;
    final body:Array<Keyed> = [];
    body.push(Keyed("scope",
      Text("Saves the selected inputs and base connector in this .part.hxon file.", null, tokens.textSecondary,
      wrap)));
    if (draft.inputs.length == 0) {
      body.push(Keyed("empty",
        Text("No named literal lengths to use as parameters.", null, tokens.textSecondary, wrap)));
    }
    else {
      final choices = [for (input in draft.inputs) Keyed("input-" + input.id,
        Checkbox(input.name, draft.selected(input.id), _ -> draft.toggle(input.id), enabled: editable))];
      final list = Column(choices, LayoutStyle {width = LayoutAxis.stretch(), childGap = 4});
      body.push(Keyed("parameters", draft.inputs.length <= LIST_ROWS ? list : ScrollView(list,
        LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(LIST_HEIGHT)},
        ScrollAxis.Vertical)));
    }
    body.push(Keyed("base", Checkbox("Base face connector at origin", draft.base,
      value -> draft.base = value, enabled: editable)));
    body.push(Keyed("publish", Button(draft.published ? "Update interface" : "Publish", null,
      () -> draft.publish(), editable, ButtonVariant.Primary)));
    if (draft.message != "") {
      body.push(Keyed("message",
        Text(draft.message, null, draft.failed ? tokens.danger : tokens.success, wrap)));
    }
    rows.push(Keyed("body", StudioPanel.card(body)));
    return Column(rows, style);
  }
}
