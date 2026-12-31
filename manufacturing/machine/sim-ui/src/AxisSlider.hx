package materia.machine.sim.ui;

import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiEventPhase;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.controls.SliderGestures.SliderGestureHandlers;

/** The travel of an axis and the step its arrow keys move by. */
typedef AxisSliderRange = {
  final minimum:Float;
  final maximum:Float;
  final step:Float;
}

/**
 * The slider of a linear axis. Page Up and Page Down move by a twentieth of the travel from where the axis is. The shared
 * slider would also round to its arrow-key step, losing a position set with Shift or typed to more places.
 */
struct AxisSlider implements View {
  public function new(final label:String, final value:Float, final range:AxisSliderRange,
      final change:(Float) -> Void, final gestures:SliderGestureHandlers, final enabled:Bool) {}

  public function build(context:BuildContext):ViewRoot {
    // Follows keys pressed faster than the control is described again.
    var position = value;
    var held = false;
    function page(event:UiEvent, repeat:Bool):Void {
      if (!enabled || (event.key != UiKey.PageUp && event.key != UiKey.PageDown)) return;
      // The shared slider must not take the key as well.
      event.stopImmediatePropagation();
      final hold = gestures.onHold;
      if (repeat && hold != null) {
        hold(event);
        if (event.defaultPrevented) return;
      }
      held = true;
      final amount = Math.max(range.step, (range.maximum - range.minimum) / 20.0);
      final next = (position + (event.key == UiKey.PageUp ? amount : -amount)).clamp(range.minimum, range.maximum);
      event.preventDefault();
      if (next == position) return;
      position = next;
      change(next);
    }
    function release():Void {
      if (!held) return;
      held = false;
      final end = gestures.onRelease;
      if (end != null) end();
    }
    final keys = RootModifier()
      .on(UiEventKind.KeyDown, event -> page(event, false), UiEventPhase.Target)
      .on(UiEventKind.KeyRepeat, event -> page(event, true), UiEventPhase.Target)
      .on(UiEventKind.KeyUp, event -> if (event.key == UiKey.PageUp || event.key == UiKey.PageDown) release())
      .on(UiEventKind.Blur, _ -> release())
      .on(UiEventKind.FocusLost, _ -> release());
    return keys.modify(Slider(label, value, range.minimum, range.maximum, range.step, change,
      LayoutStyle {width = LayoutAxis.grow()},
      enabled:, gestures:)).build(context);
  }
}
