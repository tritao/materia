package app.editor.machine;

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

/**
 * Adds pointer gesture boundaries, and the angle controls' fine and coarse keys, to the shared slider. Each key press is
 * an edit of its own; a key held down is one gesture, from `hold` to `release`.
 */
struct MachineControlSlider implements View {
  final slider:Slider;
  public final enabled:Bool;
  final begin:(UiEvent) -> Void;
  final finish:(Bool) -> Void;
  final change:(Float) -> Void;
  final hold:Null<(UiEvent) -> Void>;
  final release:Null<() -> Void>;
  public function new(label:String,
      value:Float,
      minimum:Float,
      maximum:Float,
      step:Float,
      change:(Float) -> Void,
      begin:(UiEvent) -> Void,
      finish:(Bool) -> Void,
      enabled:Bool = true,
      ?hold:(UiEvent) -> Void,
      ?release:() -> Void) {
    // The panel's width, whatever the dock's: the shared slider is otherwise wider than a narrow one.
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    slider = new Slider(label, value, minimum, maximum, step, change, style, enabled);
    this.enabled = enabled;
    this.begin = begin;
    this.finish = finish;
    this.change = change;
    this.hold = hold;
    this.release = release;
  }

  /** Whether `key` moves the slider, by itself or here. */
  static function moves(key:UiKey):Bool return key == UiKey.Left || key == UiKey.Right || key == UiKey.Up
    || key == UiKey.Down || key == UiKey.Home || key == UiKey.End || key == UiKey.PageUp || key == UiKey.PageDown;

  public function build(context:BuildContext):ViewRoot {
    // Follows keys pressed faster than the control is described again.
    var position = slider.value;
    var step = (event:UiEvent) -> {
      if (!enabled) return;
      var coarse = event.key == UiKey.PageUp || event.key == UiKey.PageDown;
      var fine = event.modifiers.contains(UiModifier.Shift);
      if (!coarse && !fine) return;
      var up = event.key == UiKey.Right || event.key == UiKey.Up || event.key == UiKey.PageUp;
      if (!up && event.key != UiKey.Left && event.key != UiKey.Down && event.key != UiKey.PageDown) return;
      var amount = coarse ? (slider.maximum - slider.minimum) / 20 : slider.step / 10;
      var next = Math.max(slider.minimum, Math.min(slider.maximum, position + (up ? amount : -amount)));
      if (next != position) {
        position = next;
        change(next);
      }
      // The shared slider would move by a whole step of its own.
      event.preventDefault();
      event.stopImmediatePropagation();
    };
    var letGo = () -> {
      final end = release;
      if (end != null) end();
    };
    var gestures = new RootModifier()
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
