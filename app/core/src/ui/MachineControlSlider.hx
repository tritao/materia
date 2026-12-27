package app.core.ui;

import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.UiEvent.UiEventPhase;

import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.widgets.controls.Slider;

/** Range limits and step size for `MachineControlSlider`. */
typedef MachineSliderRange = {
  final minimum:Float;
  final maximum:Float;
  final step:Float;
}

/** Gesture callbacks and enabled state for `MachineControlSlider`. */
typedef MachineSliderHandlers = {
  final change:(Float) -> Void;
  final begin:(UiEvent) -> Void;
  final finish:(Bool) -> Void;
  ?enabled:Bool,
  ?hold:(UiEvent) -> Void,
  ?release:() -> Void
}

/**
 * Adds pointer gesture boundaries, and the angle controls' fine and coarse keys, to the shared slider. Each key press is
 * an edit of its own; a key held down is one gesture, from `hold` to `release`.
 */
struct MachineControlSlider implements View {
  final slider:Slider;
  final change:(Float) -> Void;
  final begin:(UiEvent) -> Void;
  final finish:(Bool) -> Void;
  public final enabled:Bool;
  final hold:Null<(UiEvent) -> Void>;
  final release:Null<() -> Void>;
  public function new(label:String,
      value:Float,
      range:MachineSliderRange,
      handlers:MachineSliderHandlers) {
    // The panel's width, whatever the dock's: the shared slider is otherwise wider than a narrow one.
    final style = LayoutStyle();
    style.width = LayoutAxis.grow();
    change = handlers.change;
    begin = handlers.begin;
    finish = handlers.finish;
    enabled = handlers.enabled ?? true;
    slider = Slider(label, value, range.minimum, range.maximum, range.step, change, style, enabled);
    hold = handlers.hold;
    release = handlers.release;
  }

  /** Whether `key` moves the slider, by itself or here. */
  static function moves(key:UiKey):Bool return key == UiKey.Left || key == UiKey.Right || key == UiKey.Up
    || key == UiKey.Down || key == UiKey.Home || key == UiKey.End || key == UiKey.PageUp || key == UiKey.PageDown;

  public function build(context:BuildContext):ViewRoot {
    // Follows keys pressed faster than the control is described again.
    var position = slider.value;
    final step = (event:UiEvent) -> {
      if (!enabled) return;
      final coarse = event.key == UiKey.PageUp || event.key == UiKey.PageDown;
      final fine = event.modifiers.contains(UiModifier.Shift);
      if (!coarse && !fine) return;
      final up = event.key == UiKey.Right || event.key == UiKey.Up || event.key == UiKey.PageUp;
      if (!up && event.key != UiKey.Left && event.key != UiKey.Down && event.key != UiKey.PageDown) return;
      final amount = coarse ? (slider.maximum - slider.minimum) / 20 : slider.step / 10;
      final next = Math.max(slider.minimum, Math.min(slider.maximum, position + (up ? amount : -amount)));
      if (next != position) {
        position = next;
        change(next);
      }
      // The shared slider would move by a whole step of its own.
      event.preventDefault();
      event.stopImmediatePropagation();
    };
    final letGo = () -> {
      final end = release;
      if (end != null) end();
    };
    final gestures = RootModifier()
      .on(UiEventKind.KeyDown, step, UiEventPhase.Target)
      .on(UiEventKind.KeyRepeat, event -> {
        final start = hold;
        if (enabled && start != null && moves(event.key)) start(event);
        step(event);
      }, UiEventPhase.Target)
        .on(UiEventKind.KeyUp, event -> if (moves(event.key)) letGo())
        .on(UiEventKind.Blur, _ -> letGo())
        .on(UiEventKind.FocusLost, _ -> letGo())
        .on(UiEventKind.PointerDown, event -> if (enabled && event.button == 0) begin(event), UiEventPhase.Target)
        .on(UiEventKind.PointerUp, event -> if (event.button == 0) finish(true))
        .on(UiEventKind.PointerCancel, _ -> finish(false));
    return gestures.modify(slider).build(context);
  }
}
