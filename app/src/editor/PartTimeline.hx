package app.editor;

import app.HxdPartProject;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;

class PartTimeline {
  static function icon(kind:String):IconName return switch kind {
    case "constrained", "sketch": IconName.Grid;
    case "pocket", "hole": IconName.ArrowDown;
    case "pad", "extrude": IconName.ArrowUp;
    case "boolean": IconName.Copy;
    default: IconName.Cube;
  };

  public static function build(part:HxdPartProject, enabled:Bool, changed:Void->Void):View {
    final steps = part.timeline;
    final at = part.shownIndex;
    final last = steps.length - 1;
    function move(index:Int):Void {
      if (index != part.shownIndex) {
        part.showStep(index);
        changed();
      }
    }
    final row = new LayoutStyle();
    row.childGap = 4;
    final buttons:Array<Keyed> = [];
    for (index in 0...steps.length) {
      final step = steps[index];
      final selected = part.focusedStep?.id == step.id;
      final hint = (index + 1) + ". " + step.label + " (" + step.kind + ")" + (step.active ? "" : " • Suppressed");
      final button = new Button("" + (index + 1), null, () -> {
        part.focusStep(selected ? -1 : index);
        changed();
      }, enabled && index <= at, selected ? ButtonVariant.Primary : ButtonVariant.Navigation,
        selected, null, step.active ? icon(step.kind) : IconName.Pause, accessibilityLabel: hint);
      buttons.push(new Keyed("feature-" + step.id, new Tooltip(button, new Text(hint), 0, -32)));
    }
    final caption = new LayoutStyle();
    caption.padding = new Insets(8, 10, 0, 10);
    final current = part.focusedStep ?? steps[at];
    buttons.push(new Keyed("timeline-caption", new Text(current.label + (current.active ? "" : " • Suppressed"), caption)));
    final strip = new LayoutStyle();
    strip.width = LayoutAxis.stretch();
    strip.height = LayoutAxis.fixed(38);
    final children = [new Keyed("steps", new ScrollView(new Row(buttons, row), strip, ScrollAxis.Horizontal))];
    if (last > 0) {
      final marker = new LayoutStyle();
      marker.width = LayoutAxis.grow();
      final navigation = new LayoutStyle();
      navigation.width = LayoutAxis.stretch();
      navigation.childGap = 4;
      final controls = [
        new Keyed("first", new Button("First", null, () -> move(0), enabled && at > 0)),
        new Keyed("previous", new Button("", null, () -> move(at - 1), enabled && at > 0,
          leadingIcon: IconName.ArrowLeft, accessibilityLabel: "Previous feature")),
        new Keyed("position", new Text((at + 1) + " / " + steps.length, caption)),
        new Keyed("marker", new Slider("History position", at, 0, last, 1,
          value -> move(Math.round(value)), marker, enabled)),
        new Keyed("next", new Button("", null, () -> move(at + 1), enabled && at < last,
          leadingIcon: IconName.ArrowRight, accessibilityLabel: "Next feature")),
        new Keyed("end", new Button("End", null, () -> move(last), enabled && at < last))
      ];
      children.push(new Keyed("navigation", new Row(controls, navigation)));
    }
    final style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    style.padding = new Insets(3, 10, 5, 10);
    return new Column(children, style);
  }
}
