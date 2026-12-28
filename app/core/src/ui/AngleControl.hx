package app.core.ui;

import haxeon.ui.Canvas;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.ResolvedLayoutItem;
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
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.controls.AngleDial;
import haxeon.ui.widgets.controls.AngleDial.AngleDialOptions;

/** What a mounted scrub strip remembers: the angle it shows and the gesture in progress. */
class AngleControlState implements Observable {
  /** The angle shown: the caller's, until a gesture, key or accessibility action changes it. */
  public var value:Float;
  /** The angle the strip's description last gave. */
  @:unobservable var given:Float;
  @:unobservable public var dragging:Bool = false;
  /** Where the pointer was last, from the strip's left edge. */
  @:unobservable public var pointerX:Float = 0.0;
  /** Where the drag has turned to; the joint may rest elsewhere, at a detent or where an edit was refused. */
  @:unobservable public var position:Float;
  /** The angle before the drag, which a cancelled one restores. */
  @:unobservable public var start:Float;
  /** Whether a key that turns the strip is down. */
  @:unobservable public var keyDown:Bool = false;

  public function new(value:Float) {
    this.value = value;
    given = value;
    position = value;
    start = value;
  }

  /** Takes the caller's `next` when it is a new one; a gesture's own value stays until then. */
  public function adopt(next:Float):Void {
    if (next == given) return;
    given = next;
    value = next;
  }
}

/**
 * An endless strip that turns an angle by a degree for each pixel dragged, the companion of an `AngleDial`: it takes the
 * dial's options and has its keys. `snap` and `initial` are the dial's alone; Shift always makes a drag ten times finer.
 */
struct AngleControl implements Stateful<AngleControlState> {
  /** The kind of every scrub strip; two side by side need slots of their own (`Keyed`). */
  public static final Kind = StyleType("angle-control");

  public function new(final label:String, final value:Float, final change:(Float) -> Void,
      final options:AngleDialOptions, final enabled:Bool = true) {}

  public function kind():StyleType
    return Kind;

  public function createState(context:BuildContext):AngleControlState
    return AngleControlState(value);

  public function updateState(state:AngleControlState):Void
    state.adopt(value);

  public function body(context:BuildContext, state:AngleControlState):ViewRoot {
    final node = context.createNode(context.rootId("angle"), LayoutVisualKind.Custom,
      LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(36)});
    node.focusable = enabled;
    node.enabled = enabled;
    node.semantics = semantics(state.value);
    listenToPointer(node, state);
    listenToKeys(node, state);
    node.on(UiEventKind.AccessibilityIncrement, _ -> turnTo(state, stepped(state.value, 1, 1)));
    node.on(UiEventKind.AccessibilityDecrement, _ -> turnTo(state, stepped(state.value, -1, 1)));
    node.on(UiEventKind.AccessibilitySetValue, event -> {
      final next = Float.parse((event.text ?? "").trim()).unwrapOr(Math.NaN);
      turnTo(state, turnsFreely() ? state.value + AngleDial.deltaAngle(state.value, next) : next);
    });
    final tokens = context.theme.tokens;
    node.onPaint((canvas, bounds) -> paint(canvas, bounds, tokens, state.value));
    return node;
  }

  function turnsFreely():Bool
    return options.minimum == null && options.maximum == null;

  function semantics(angle:Float):Semantics {
    final free = turnsFreely();
    final shown = free ? ((angle % 360) + 360) % 360 : angle;
    return Semantics(AccessibilityRole.Slider, label:, value: '$shown degrees',
      states: enabled ? AccessibilityState.empty() : AccessibilityState.Disabled,
      actions: AccessibilityAction.Increment | AccessibilityAction.Decrement | AccessibilityAction.SetValue,
      numericValue: shown, numericMinimum: free ? 0 : options.minimum ?? angle - 360,
      numericMaximum: free ? 360 : options.maximum ?? angle + 360);
  }

  /** `angle` inside the limits, without the noise that adding up small turns leaves. */
  function bounded(angle:Float):Float
    return Math.min(options.maximum ?? angle, Math.max(options.minimum ?? angle, angle)).roundTo(4);

  /** Asks for `angle`, and shows where the joint is then: a detent or a refused edit can keep it elsewhere. */
  function report(state:AngleControlState, angle:Float):Void {
    change(angle);
    final accepted = options.accepted;
    state.value = accepted == null ? angle : accepted();
  }

  function turnTo(state:AngleControlState, angle:Float):Void {
    if (!enabled || !Math.isFinite(angle)) return;
    final next = bounded(angle);
    if (next != state.value) report(state, next);
  }

  /** One key step from `from`: `degrees`, or the next detent that way (`from` itself past the last one). */
  function stepped(from:Float, direction:Int, degrees:Float):Float {
    final detents = options.detents ?? [];
    if (detents.length == 0) return from + direction * degrees;
    if (direction > 0) return detents.find(detent -> detent > from + 1e-3) ?? from;
    final below = detents.filter(detent -> detent < from - 1e-3);
    return below.length == 0 ? from : below[below.length - 1];
  }

  /** The angle a key moves to; null for a key that does not turn the joint. Home and End need a limit to go to. */
  function keyTarget(event:UiEvent, from:Float):Null<Float> {
    final step = event.modifiers.contains(UiModifier.Shift) ? 0.1 : 1.0;
    return switch event.key {
      case UiKey.Left, UiKey.Down: stepped(from, -1, step);
      case UiKey.Right, UiKey.Up: stepped(from, 1, step);
      case UiKey.PageDown: stepped(from, -1, 15);
      case UiKey.PageUp: stepped(from, 1, 15);
      case UiKey.Home: options.minimum;
      case UiKey.End: options.maximum;
      default: null;
    };
  }

  function listenToPointer(node:RenderNode, state:AngleControlState):Void {
    final gestures = options.gestures;
    node.on(UiEventKind.PointerDown, event -> {
      final x = pointerX(node, event);
      if (!enabled || event.button != 0 || x == null) return;
      final begin = gestures?.onBegin;
      if (begin != null) begin(event);
      if (event.defaultPrevented) return;
      event.capturePointer();
      state.dragging = true;
      state.pointerX = x;
      state.position = state.value;
      state.start = state.value;
      event.preventDefault();
    });
    final follow = (event:UiEvent) -> {
      final x = pointerX(node, event);
      if (!state.dragging || !enabled || x == null) return;
      final fine = event.modifiers.contains(UiModifier.Shift) ? 0.1 : 1.0;
      // The drag adds up its own position, so small moves still carry the joint from one detent to the next.
      final next = bounded(state.position + (x - state.pointerX) * fine);
      state.pointerX = x;
      if (next == state.position) return;
      state.position = next;
      report(state, next);
    };
    function finish(committed:Bool):Void {
      state.dragging = false;
      final end = gestures?.onFinish;
      if (end != null) end(committed);
    }
    node.on(UiEventKind.PointerMove, follow);
    // The release of any button ends the pointer's capture, and with it the drag.
    node.on(UiEventKind.PointerUp, event -> {
      if (!state.dragging) return;
      follow(event);
      finish(true);
    });
    node.on(UiEventKind.PointerCancel, _ -> {
      if (!state.dragging) return;
      finish(false);
      // The caller restores its value; the strip shows it again, as no new description would say so.
      state.value = state.start;
    });
  }

  function listenToKeys(node:RenderNode, state:AngleControlState):Void {
    final gestures = options.gestures;
    final press = (event:UiEvent, held:Bool) -> {
      if (!enabled || keyTarget(event, state.value) == null) return;
      state.keyDown = true;
      final hold = held ? gestures?.onHold : null;
      if (hold != null) hold(event);
      // Starting an edit can end another one, which moves the joint: step from where it is now.
      final next = event.defaultPrevented ? null : keyTarget(event, state.value);
      if (next != null) turnTo(state, next);
      event.preventDefault();
    };
    final letGo = () -> {
      if (!state.keyDown) return;
      state.keyDown = false;
      final release = gestures?.onRelease;
      if (release != null) release();
    };
    node.on(UiEventKind.KeyDown, event -> press(event, false));
    node.on(UiEventKind.KeyRepeat, event -> press(event, true));
    node.on(UiEventKind.KeyUp, event -> if (keyTarget(event, state.value) != null) letGo());
    node.on(UiEventKind.Blur, _ -> letGo());
    node.on(UiEventKind.FocusLost, _ -> letGo());
  }

  /** The pointer's distance from the strip's left edge, or null before layout. */
  static function pointerX(node:RenderNode, event:UiEvent):Null<Float> {
    final bounds = RenderNode.latest(node).resolved;
    return bounds == null ? null : bounds.viewportToLayout(event.x, event.y).x - bounds.x;
  }

  function paint(canvas:Canvas, bounds:ResolvedLayoutItem, tokens:ThemeTokens, angle:Float):Void {
    canvas.fillRoundedRect(Rect(0, 0, bounds.width, bounds.height), 5, tokens.surfaceSunken);
    final ticks = PathBuilder();
    final offset = ((angle % 15) + 15) % 15;
    for (i in -1...(bounds.width / 15).toInt() + 2) {
      final x = i * 15 - offset;
      if (x > 0 && x < bounds.width) ticks.moveTo(x, 12).lineTo(x, 24);
    }
    canvas.strokeTransient(ticks.build(), tokens.textSecondary, 1);
    // Past a limit the strip is blocked out, one pixel to the degree as it scrubs.
    final centre = bounds.width / 2;
    final from = Math.min(bounds.width, centre + (options.minimum ?? Math.NEGATIVE_INFINITY) - angle);
    if (from > 0) canvas.fillRect(Rect(0, 0, from, bounds.height), tokens.border);
    final to = Math.max(0.0, centre + (options.maximum ?? Math.POSITIVE_INFINITY) - angle);
    if (to < bounds.width) canvas.fillRect(Rect(to, 0, bounds.width - to, bounds.height), tokens.border);
    canvas.fillRect(Rect(centre - 1, 7, 2, bounds.height - 14), enabled ? tokens.accent : tokens.textDisabled);
  }
}
