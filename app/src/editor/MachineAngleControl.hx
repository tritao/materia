package app.editor;

import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.ViewRoot;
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
  /** Where the pointer has turned to; the joint may rest elsewhere, at a detent or where an edit was refused. */
  var position:Float;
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
    drag = {active: false, x: 0.0, angle: 0.0, position: value, start: value};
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
  /** The joint's value now, read after each change; without it a change is shown as asked. */
  final accepted:Null<Void->Float>;
  /** Ascending positions the joint clicks into, which keys step between; empty when it turns freely. */
  final detents:Array<Float>;
  public var value:Float;
  public var enabled = true;
  public var style:LayoutStyle;
  /** Where Reset returns the joint, marked on the dial; null marks nothing. */
  public var initial:Null<Float> = null;
  /** Called while a key is held down, before each step it repeats: the caller makes them one edit until `release`. */
  public var hold:Null<UiEvent->Void> = null;
  /** The held key was let go, or the control lost focus. */
  public var release:Null<Void->Void> = null;

  public function new(label:String,
      value:Float,
      dial:Bool,
      change:Float->Void,
      begin:UiEvent->Void,
      finish:Bool->Void,
      ?minimum:Float,
      ?maximum:Float,
      ?accepted:Void->Float,
      ?detents:Array<Float>) {
    this.label = label;
    this.value = value;
    this.dial = dial;
    this.change = change;
    this.begin = begin;
    this.finish = finish;
    this.minimum = minimum;
    this.maximum = maximum;
    this.accepted = accepted;
    this.detents = detents == null ? [] : detents;
    style = new LayoutStyle();
    style.width = dial ? LayoutAxis.fixed(72) : LayoutAxis.grow();
    style.height = LayoutAxis.fixed(dial ? 72 : 36);
  }
  public static function deltaAngle(from:Float, to:Float):Float {
    var delta = (to - from) % 360;
    return delta > 180 ? delta - 360 : delta < -180 ? delta + 360 : delta;
  }
  /** One key step from `from`: `step` degrees, or the next detent that way (`from` itself past the last one). */
  function stepped(from:Float, direction:Int, step:Float):Float {
    if (detents.length == 0) return from + direction * step;
    var next = from;
    for (detent in detents) {
      if (direction < 0 && detent < from - 1e-3) next = detent;
      if (direction > 0 && detent > from + 1e-3) return detent;
    }
    return next;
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
    node.semantics = new Semantics(AccessibilityRole.Slider, label:, value: '$displayed' + " degrees",
      states: enabled ? AccessibilityState.empty() : AccessibilityState.Disabled,
      actions: AccessibilityAction.Increment | AccessibilityAction.Decrement | AccessibilityAction.SetValue,
      numericValue: displayed, numericMinimum: wrapped ? 0 : minimum == null ? control.value - 360 : minimum,
      numericMaximum: wrapped ? 360 : maximum == null ? control.value + 360 : maximum);
    var limited = (next:Float) -> {
      if (minimum != null) next = Math.max(minimum, next);
      if (maximum != null) next = Math.min(maximum, next);
      return Math.fround(next * 10000) / 10000;
    };
    // The needle shows where the joint is, which a detent or a refused edit can keep from where it was asked to go.
    var submit = (next:Float) -> {
      change(next);
      control.value = accepted == null ? next : accepted();
    };
    var emit = (next:Float) -> {
      if (!enabled || !Math.isFinite(next)) return;
      next = limited(next);
      if (next != control.value) submit(next);
    };
    // A drag adds up its own position, so small moves still carry the joint from one detent to the next.
    var turn = (from:Float, next:Float) -> {
      if (!Math.isFinite(next)) return from;
      next = limited(next);
      if (next != from) submit(next);
      return next;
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
      var position = state.position;
      // A centre crossing has no reliable angular direction.
      if (!dial
        || Math.pow(p.x - bounds.width / 2, 2) + Math.pow(p.y - bounds.height / 2, 2) > 16) position = turn(position,
        position + delta * fine);
      control.drag = {active: true, x: p.x, angle: angle, position: position, start: state.start};
    };
    node.on(UiEventKind.PointerDown, event -> {
      if (!enabled || event.button != 0) return;
      begin(event);
      if (event.defaultPrevented) return;
      var bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      var p = point(event),
        angle = Radians.of(Math.atan2(p.x - bounds.width / 2, bounds.height / 2 - p.y)).toDegrees().value,
        start = control.value,
        position = control.value;
      event.capturePointer();
      if (dial && !event.modifiers.contains(UiModifier.Shift)
        && Math.pow(p.x - bounds.width / 2, 2) + Math.pow(p.y - bounds.height / 2,
        2) > 16) position = turn(position, position + deltaAngle(position, angle));
      control.drag = {active: true, x: p.x, angle: angle, position: position, start: start};
      event.preventDefault();
    });
    node.on(UiEventKind.PointerMove, move);
    node.on(UiEventKind.PointerUp, event -> {
      var state:AngleDrag = control.drag;
      if (event.button != 0 || !state.active) return;
      move(event);
      control.drag = {active: false, x: 0.0, angle: 0.0, position: control.value, start: control.value};
      finish(true);
    });
    node.on(UiEventKind.PointerCancel, _ -> {
      var state:AngleDrag = control.drag;
      if (!state.active) return;
      // The caller restores its value; the control shows it again, as no new description would say so.
      control.value = state.start;
      control.drag = {active: false, x: 0.0, angle: 0.0, position: state.start, start: state.start};
      finish(false);
    });
    // The value a key moves to; null for a key that does not turn the joint. Home and End need a limit to go to.
    var target = (event:UiEvent) -> {
      var step = event.modifiers.contains(UiModifier.Shift) ? 0.1 : 1.0;
      var next:Null<Float> = null;
      if (event.key == UiKey.Left || event.key == UiKey.Down) next = stepped(control.value, -1, step);
      else if (event.key == UiKey.Right || event.key == UiKey.Up) next = stepped(control.value, 1, step);
      else if (event.key == UiKey.PageDown) next = stepped(control.value, -1, 15);
      else if (event.key == UiKey.PageUp) next = stepped(control.value, 1, 15);
      else if (event.key == UiKey.Home) next = minimum;
      else if (event.key == UiKey.End) next = maximum;
      return next;
    };
    node.on(UiEventKind.KeyDown, event -> {
      var next = enabled ? target(event) : null;
      if (next == null) return;
      emit(next);
      event.preventDefault();
    });
    node.on(UiEventKind.KeyRepeat, event -> {
      if (!enabled || target(event) == null) return;
      final start = hold;
      if (start != null) start(event);
      // Starting an edit can end another one, which moves the joint: step from where it is now.
      var next = target(event);
      if (next != null) emit(next);
      event.preventDefault();
    });
    var letGo = () -> {
      final end = release;
      if (end != null) end();
    };
    node.on(UiEventKind.KeyUp, event -> if (target(event) != null) letGo());
    node.on(UiEventKind.Blur, _ -> letGo());
    node.on(UiEventKind.FocusLost, _ -> letGo());
    node.on(UiEventKind.AccessibilityIncrement, _ -> emit(stepped(control.value, 1, 1)));
    node.on(UiEventKind.AccessibilityDecrement, _ -> emit(stepped(control.value, -1, 1)));
    node.on(UiEventKind.AccessibilitySetValue, event -> {
      if (event.text != null) {
        try {
          var next = app.MachineControlModel.parsePosition(event.text);
          emit(wrapped ? control.value + deltaAngle(control.value, app.MachineControlModel.wrapDegrees(next)) : next);
        } catch (_:Exception) {
          // Text that is not a position leaves the axis where it is.
        }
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
        // A spoke across the ring at an angle in degrees, from `inner` to `outer` pixels off the ring.
        var spoke = (degrees:Float, inner:Float, outer:Float, color:haxeon.ui.Color, width:Float) -> {
          var at = Degrees.of(degrees % 360).toRadians().value;
          canvas.strokeTransient(new PathBuilder().moveTo(cx + (r + inner) * Math.sin(at),
            cy - (r + inner) * Math.cos(at)).lineTo(cx + (r + outer) * Math.sin(at),
            cy - (r + outer) * Math.cos(at)).build(),
            color,
            width);
        };
        // The part of the circle a limited joint can reach, between its two stops.
        if (minimum != null && maximum != null && maximum > minimum && maximum - minimum < 360) {
          var travel = new PathBuilder(),
            from = Degrees.of(minimum).toRadians().value,
            sweep = Degrees.of(maximum - minimum).toRadians().value;
          for (i in 0...49) {
            var at = from + sweep * i / 48;
            var x = cx + r * Math.sin(at), y = cy - r * Math.cos(at);
            if (i == 0) travel.moveTo(x, y);
            else travel.lineTo(x, y);
          }
          canvas.strokeTransient(travel.build(), ink, 2);
          spoke(minimum, -7, 5, tokens.textPrimary, 2);
          spoke(maximum, -7, 5, tokens.textPrimary, 2);
        }
        // Detents too close together to tell apart would only thicken the ring.
        if (detents.length <= 60) for (detent in detents) spoke(detent, 0, 4, ink, 2);
        final home = initial;
        if (home != null) {
          var at = Degrees.of(home % 360).toRadians().value;
          canvas.fillRoundedRect(new Rect(cx + r * Math.sin(at) - 3, cy - r * Math.cos(at) - 3, 6, 6), 3,
            tokens.textPrimary);
        }
        var a = Degrees.of(control.value % 360).toRadians().value;
        canvas.strokeTransient(new PathBuilder().moveTo(cx, cy).lineTo(cx + (r - 7) * Math.sin(a),
          cy - (r - 7) * Math.cos(a)).build(),
          ink,
          3);
        canvas.fillRoundedRect(new Rect(cx - 3, cy - 3, 6, 6), 3, ink);
      } else {
        canvas.fillRoundedRect(new Rect(0, 0, bounds.width, bounds.height), 5, tokens.surfaceSunken);
        var ticks = new PathBuilder(), offset = ((control.value % 15) + 15) % 15;
        for (i in -1...(bounds.width / 15).toInt() + 2) {
          var x = i * 15 - offset;
          if (x > 0 && x < bounds.width) ticks.moveTo(x, 12).lineTo(x, 24);
        }
        canvas.strokeTransient(ticks.build(), tokens.textSecondary, 1);
        // Past a limit the strip is blocked out, one pixel to the degree as it scrubs.
        if (minimum != null) {
          var stop = Math.min(bounds.width, bounds.width / 2 + minimum - control.value);
          if (stop > 0) canvas.fillRect(new Rect(0, 0, stop, bounds.height), tokens.border);
        }
        if (maximum != null) {
          var stop = Math.max(0.0, bounds.width / 2 + maximum - control.value);
          if (stop < bounds.width) canvas.fillRect(new Rect(stop, 0, bounds.width - stop, bounds.height),
            tokens.border);
        }
        canvas.fillRect(new Rect(bounds.width / 2 - 1, 7, 2, bounds.height - 14), ink);
      }
    });
    return node;
  }
}
