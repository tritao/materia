package app.editor.cad;

import app.cad.HxonPartProject;
import app.editor.sketch.SketchViewportInput;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.ResolvedLayoutItem;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiEventPhase;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.icons.IconName;
import haxeon.ui.style.StyleType;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;

class PartTimeline {
  public static function build(part:HxonPartProject, enabled:Bool, changed:() -> Void):View {
    final steps = part.timeline;
    final at = part.shownIndex;
    final last = steps.length - 1;
    function move(index:Int):Void {
      if (index != part.shownIndex) {
        part.showStep(index);
        changed();
      }
    }
    final caption = new LayoutStyle();
    caption.padding = new Insets(8, 10, 0, 10);
    final strip = new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(38)};
    final children = [new Keyed("steps",
      new ScrollView(new FeatureStrip(part, enabled, changed), strip, ScrollAxis.Horizontal))];
    if (last > 0 && !part.editingFeature) {
      final marker = new LayoutStyle();
      marker.width = LayoutAxis.grow();
      final navigation = new LayoutStyle {width = LayoutAxis.stretch(), childGap = 4};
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
    final style = new LayoutStyle {width = LayoutAxis.stretch(), padding = new Insets(3, 10, 5, 10)};
    return new Column(children, style);
  }
}

private class StripDrag implements Observable {
  @:unobservable public var lastClick:Float = -1;
  @:unobservable public var lastId:String = "";
  @:unobservable public var pointer:Int = -1;
  @:unobservable public var from:Int = -1;
  @:unobservable public var startX:Float = 0;
  @:unobservable public var startY:Float = 0;
  @:unobservable public var revision:Int = -1;
  @:unobservable public var project:Null<HxonPartProject>;
  @:unobservable public var targets:Array<Null<String>> = [];
  public var hover:Int = -2; // -2 idle, -1 outside the strip

  public function new() {}

  public function reset():Void {
    pointer = -1;
    project = null;
    targets = [];
    hover = -2;
  }
}

/** Measure actual button bounds so dragging also works in a scrolled strip. */
private struct FeatureStrip implements Stateful<StripDrag> {
  public static final Kind = new StyleType("part-feature-strip");
  final part:HxonPartProject;
  final enabled:Bool;
  final changed:() -> Void;

  public function new(part:HxonPartProject, enabled:Bool, changed:() -> Void) {
    this.part = part;
    this.enabled = enabled;
    this.changed = changed;
  }

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):StripDrag return new StripDrag();

  public function updateState(state:StripDrag):Void {
    if (state.pointer >= 0 && (!enabled || part.rolledBack || state.project != part || state.revision != part.revision))
      state.reset();
  }

  static function icon(kind:String):IconName return switch kind {
    case "constrained", "sketch", "datumPlane", "datumAxis": IconName.Grid;
    case "pocket", "hole": IconName.ArrowDown;
    case "pad", "extrude": IconName.ArrowUp;
    case "boolean", "mirror": IconName.Copy;
    case "linearPattern", "circularPattern": IconName.Grid;
    case "sheetBase", "sheetFlange", "sheetHem", "sheetRip", "sheetCorner": IconName.Copy;
    default: IconName.Cube;
  };

  public function body(context:BuildContext, state:StripDrag):ViewRoot {
    final steps = part.timeline;
    final row = new LayoutStyle();
    row.childGap = 4;
    final bounds = new Map<Int, ResolvedLayoutItem>();
    function hit(event:UiEvent):Int {
      for (index => box in bounds) {
        if (box.hitTest(event.globalX, event.globalY)) return index;
      }
      return -1;
    }
    function select(index:Int):Void {
      final now = std.time.Clock.unixTime();
      final step = steps[index];
      final twice = state.lastId == step.id && (part.rolledBack || part.focusedStep?.id == step.id)
        && now - state.lastClick <= SketchViewportInput.DOUBLE_CLICK_SECONDS;
      state.lastClick = twice ? -1 : now;
      state.lastId = step.id;
      // A second click on a step that cannot be edited now says why, and keeps the step selected.
      if (twice) {
        part.focusStep(index);
        part.beginFeature(index);
      } else {
        if (part.failedStep == null) part.report("");
        part.focusStep(part.focusedStep?.id == step.id ? -1 : index);
      }
      changed();
    }
    final dragging = state.hover != -2;
    final buttons:Array<Keyed> = [];
    for (index in 0...steps.length) {
      final step = steps[index];
      final selected = dragging ? index == state.hover : part.focusedStep?.id == step.id;
      final failure = part.stepFailure(step.id);
      final name = (index + 1) + ". " + step.label + " (" + step.kind + ")" + (step.active ? "" : " • Suppressed");
      var glyph = step.active ? icon(step.kind) : IconName.Pause;
      if (dragging && index != state.from) glyph = state.targets[index] == null ? IconName.Check : IconName.ErrorCircle;
      final style = new LayoutStyle();
      var status = "";
      if (failure != null) {
        status = "Failed: " + failure;
        style.background = context.theme.tokens.danger;
        glyph = IconName.ErrorCircle;
      } else if (part.affected.contains(step.id)) {
        status = "Depends on the failed feature";
        glyph = IconName.AlertTriangle;
      }
      final button = new Button("" + (index + 1), style, () -> select(index),
        enabled && index <= part.shownIndex, selected ? ButtonVariant.Primary : ButtonVariant.Navigation,
        selected, null, glyph,
        accessibilityLabel: status == "" ? name : name + " • " + status);
      final measure = new RootModifier().onResolved(box -> bounds.set(index, box));
      buttons.push(new Keyed("feature-" + step.id, measure.modify(new Tooltip(button,
        new Text(status == "" ? name : name + "\n" + status), placement: TooltipPlacement.Above, delaySeconds: 0.0))));
    }
    final caption = new LayoutStyle();
    caption.padding = new Insets(8, 10, 0, 10);
    final current = part.focusedStep ?? steps[part.shownIndex];
    var message = current.label + (current.active ? "" : " • Suppressed");
    if (part.rolledBack) message = "Viewing " + message + " • read only";
    if (part.historyStep != null) message = "Editing " + current.label;
    if (part.failedStep != null && part.sketchMessage != "") message = part.sketchMessage;
    if (dragging) {
      final to = state.hover;
      message = to < 0 || to == state.from ? "Release to cancel" : state.targets[to]
        ?? ("Move " + steps[state.from].label + (to < state.from ? " before " : " after ") + steps[to].label);
    }
    buttons.push(new Keyed("timeline-caption", new Text(message, caption)));
    final events = new RootModifier();
    if (enabled && !part.rolledBack && steps.length > 1) {
      events.on(UiEventKind.PointerDown, event -> {
        if (event.button != 0 || state.pointer >= 0) return;
        final index = hit(event);
        if (index < 0) return;
        state.project = part;
        state.revision = part.revision;
        state.pointer = event.pointerId;
        state.from = index;
        state.startX = event.globalX;
        state.startY = event.globalY;
        event.capturePointer();
        event.preventDefault();
        event.stopPropagation();
      }, UiEventPhase.Capture);
      events.on(UiEventKind.PointerMove, event -> {
        if (state.pointer != event.pointerId) return;
        if (state.hover == -2) {
          if (Math.abs(event.globalX - state.startX) < 5 && Math.abs(event.globalY - state.startY) < 5) return;
          final doc = part.current.partDocument;
          if (doc == null) return;
          state.lastClick = -1;
          state.targets = doc.moveTargets(steps[state.from].id);
        }
        state.hover = hit(event);
      });
      events.on(UiEventKind.PointerCancel, event -> if (state.pointer == event.pointerId) state.reset());
      events.on(UiEventKind.PointerUp, event -> {
        if (state.pointer != event.pointerId) return;
        final from = state.from, to = hit(event), expected = state.revision;
        final moved = state.hover != -2;
        state.reset();
        event.releasePointer();
        event.preventDefault();
        if (to < 0 || expected != part.revision) return;
        if (!moved && to == from) select(from);
        if (!moved || to == from) return;
        switch part.moveStepTo(steps[from].id, to, expected) {
          case Ok(_): part.report("");
          case Err(reason): part.report(reason);
        }
        changed();
      });
    }
    return events.modify(new Row(buttons, row)).build(context);
  }
}
