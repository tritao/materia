package app.editor;

import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.Stateful;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityAction;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.semantics.Semantics.AccessibilityState;
import haxeon.ui.style.StyleType;
import spatialkit.Degrees;
import spatialkit.Radians;

private typedef AngleDrag = {
  var active:Bool;
  var x:Float;
  var angle:Float;
  /** The value before the gesture, which a cancelled one restores. */
  var start:Float;
}

/** What a mounted angle control remembers: the value it shows and the gesture in progress. */
class AngleControlState implements Observable {
  /** The value shown: the caller's, until a gesture, key or accessibility action changes it. */
  public var value:Float;
  /** The value the control's description last gave. */
  @:unobservable public var given:Float;
  /** The pointer gesture in progress; only its handlers read it. */
  @:unobservable public var drag:AngleDrag;

  public function new(value:Float) {
    this.value = value;
    given = value;
    drag = {active: false, x: 0.0, angle: 0.0, start: value};
  }
}

/** A dial and an endless scrub strip share accumulated degrees and gesture transactions. */
class MachineAngleControl implements Stateful<AngleControlState> {
  /** The kind of every angle control; two side by side need slots of their own (`Keyed`). */
  public static final Kind = new StyleType("machine-angle-control");

  final label:String;
  final dial:Bool;
  final change:Float->Void;
  final begin:UiEvent->Void;
  final finish:Bool->Void;
  final minimum:Null<Float>;
  final maximum:Null<Float>;
  public var value:Float;
  public var enabled = true;
  public var style:LayoutStyle;

  public function new(label:String,
      value:Float,
      dial:Bool,
      change:Float->Void,
      begin:UiEvent->Void,
      finish:Bool->Void,
      ?minimum:Float,
      ?maximum:Float) {
    this.label = label;
    this.value = value;
    this.dial = dial;
    this.change = change;
    this.begin = begin;
    this.finish = finish;
    this.minimum = minimum;
    this.maximum = maximum;
    style = new LayoutStyle();
    style.width = dial ? LayoutAxis.fixed(72) : LayoutAxis.grow();
    style.height = LayoutAxis.fixed(dial ? 72 : 36);
  }
  public static function deltaAngle(from:Float, to:Float):Float {
    var delta = (to - from) % 360;
    return delta > 180 ? delta - 360 : delta < -180 ? delta + 360 : delta;
  }
  public function kind():StyleType
    return Kind;

  public function createState(context:BuildContext):AngleControlState
    return new AngleControlState(value);

  /** Takes the caller's value when it gives a new one; a gesture's own value stays until then. */
  public function updateState(control:AngleControlState):Void {
    if (control.given == value) return;
    control.given = value;
    control.value = value;
  }

  public function body(context:BuildContext, control:AngleControlState):ViewRoot
    return buildControl(context, control, context.rootId("angle"));

  function buildControl(context:BuildContext, control:AngleControlState, nodeId:haxeon.ui.core.NodeId):RenderNode {
    var node = context.createNode(nodeId,
      LayoutVisualKind.Custom,
      style);
    node.focusable = enabled;
    node.enabled = enabled;
    var wrapped = minimum == null && maximum == null;
    var displayed = wrapped ? app.MachineControlModel.wrapDegrees(control.value) : control.value;
    node.semantics = new Semantics(AccessibilityRole.Slider, label:, value: Std.string(displayed) + " degrees",
      states: enabled ? AccessibilityState.empty() : AccessibilityState.Disabled,
      actions: AccessibilityAction.Increment | AccessibilityAction.Decrement | AccessibilityAction.SetValue,
      numericValue: displayed, numericMinimum: wrapped ? 0 : minimum == null ? control.value - 360 : minimum,
      numericMaximum: wrapped ? 360 : maximum == null ? control.value + 360 : maximum);
    var emit = (next:Float) -> {
      if (!enabled || !Math.isFinite(next)) return;
      if (minimum != null) next = Math.max(minimum, next);
      if (maximum != null) next = Math.min(maximum, next);
      next = Math.fround(next * 10000) / 10000;
      if (next == control.value) return;
      control.value = next;
      change(next);
    };
    var point = function(event:UiEvent):{x:Float, y:Float} {
      var bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return {x: 0.0, y: 0.0};
      var p = bounds.viewportToLayout(event.x, event.y);
      return {x: p.x - bounds.x, y: p.y - bounds.y};
    };
    var move = (event:UiEvent) -> {
      var state:AngleDrag = control.drag, bounds = RenderNode.latest(node).resolved;
      if (!state.active || bounds == null || !enabled) return;
      var p = point(event), fine = event.modifiers.contains(UiModifier.Shift) ? 0.1 : 1.0;
      var angle = Radians.of(Math.atan2(p.x - bounds.width / 2, bounds.height / 2 - p.y)).toDegrees().value;
      var delta = dial ? deltaAngle(state.angle, angle) : p.x - state.x;
      var next = control.value + delta * fine;
      // A centre crossing has no reliable angular direction.
      if (!dial || Math.pow(p.x - bounds.width / 2, 2) + Math.pow(p.y - bounds.height / 2, 2) > 16) emit(next);
      control.drag = {active: true, x: p.x, angle: angle, start: state.start};
    };
    node.on(UiEventKind.PointerDown, event -> {
      if (!enabled || event.button != 0) return;
      begin(event);
      if (event.defaultPrevented) return;
      var bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      var p = point(event),
        angle = Radians.of(Math.atan2(p.x - bounds.width / 2, bounds.height / 2 - p.y)).toDegrees().value,
        start = control.value;
      event.capturePointer();
      if (dial && !event.modifiers.contains(UiModifier.Shift)
        && Math.pow(p.x - bounds.width / 2, 2) + Math.pow(p.y - bounds.height / 2,
        2) > 16) emit(control.value + deltaAngle(control.value,
        angle));
      control.drag = {active: true, x: p.x, angle: angle, start: start};
      event.preventDefault();
    });
    node.on(UiEventKind.PointerMove, move);
    node.on(UiEventKind.PointerUp, event -> {
      var state:AngleDrag = control.drag;
      if (event.button != 0 || !state.active) return;
      move(event);
      control.drag = {active: false, x: 0.0, angle: 0.0, start: control.value};
      finish(true);
    });
    node.on(UiEventKind.PointerCancel, _ -> {
      var state:AngleDrag = control.drag;
      if (!state.active) return;
      // The caller restores its value; the control shows it again, as no new description would say so.
      control.value = state.start;
      control.drag = {active: false, x: 0.0, angle: 0.0, start: state.start};
      finish(false);
    });
    node.on(UiEventKind.KeyDown, event -> {
      if (!enabled) return;
      var step = event.modifiers.contains(UiModifier.Shift) ? 0.1 : 1.0;
      if (event.key == UiKey.Left || event.key == UiKey.Down) emit(control.value - step);
      else if (event.key == UiKey.Right || event.key == UiKey.Up) emit(control.value + step);
      else return;
      event.preventDefault();
    });
    node.on(UiEventKind.AccessibilityIncrement, _ -> emit(control.value + 1));
    node.on(UiEventKind.AccessibilityDecrement, _ -> emit(control.value - 1));
    node.on(UiEventKind.AccessibilitySetValue, event -> {
      if (event.text != null) {
        try {
          var next = app.MachineControlModel.parsePosition(event.text);
          emit(wrapped ? control.value + deltaAngle(control.value, app.MachineControlModel.wrapDegrees(next)) : next);
        } catch (_:Dynamic) {}
      }
    });
    var tokens = context.theme.tokens;
    node.onPaint((canvas, bounds) -> {
      var ink = enabled ? tokens.accent : tokens.textDisabled;
      if (dial) {
        var cx = bounds.width / 2, cy = bounds.height / 2, r = Math.min(cx, cy) - 6;
        var ring = new PathBuilder();
        for (i in 0...49) {
          var a = i * Math.PI * 2 / 48;
          var x = cx + r * Math.sin(a), y = cy - r * Math.cos(a);
          if (i == 0) ring.moveTo(x, y);
          else ring.lineTo(x, y);
        }
        canvas.strokeTransient(ring.build(), tokens.borderStrong, 2);
        var marks = new PathBuilder();
        for (i in 0...12) {
          var a = i * Math.PI / 6;
          marks.moveTo(cx + (r - 4) * Math.sin(a), cy - (r - 4) * Math.cos(a)).lineTo(cx + r * Math.sin(a),
            cy - r * Math.cos(a));
        }
        canvas.strokeTransient(marks.build(), tokens.textSecondary, 1);
        var a = Degrees.of(control.value % 360).toRadians().value;
        canvas.strokeTransient(new PathBuilder().moveTo(cx, cy).lineTo(cx + (r - 7) * Math.sin(a),
          cy - (r - 7) * Math.cos(a)).build(),
          ink,
          3);
        canvas.fillRoundedRect(new Rect(cx - 3, cy - 3, 6, 6), 3, ink);
      } else {
        canvas.fillRoundedRect(new Rect(0, 0, bounds.width, bounds.height), 5, tokens.surfaceSunken);
        var ticks = new PathBuilder(), offset = ((control.value % 15) + 15) % 15;
        for (i in -1...Std.int(bounds.width / 15) + 2) {
          var x = i * 15 - offset;
          if (x > 0 && x < bounds.width) ticks.moveTo(x, 12).lineTo(x, 24);
        }
        canvas.strokeTransient(ticks.build(), tokens.textSecondary, 1);
        canvas.fillRect(new Rect(bounds.width / 2 - 1, 7, 2, bounds.height - 14), ink);
      }
    });
    return node;
  }
}
