package app.editor;

import haxeon.ui.core.UiEvent.UiEventPhase;

import haxeon.ui.core.BuildContext;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.core.View;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.widgets.controls.Slider;

/** Adds pointer gesture boundaries to the shared slider without changing keyboard edits. */
class MachineControlSlider implements View {
  final slider:Slider;
  public final enabled:Bool;
  final begin:UiEvent -> Void;
  final finish:Bool -> Void;
  public function new(
    key:String,
    label:String,
    value:Float,
    minimum:Float,
    maximum:Float,
    step:Float,
    change:Float -> Void,
    begin:UiEvent -> Void,
    finish:Bool -> Void,
    enabled:Bool = true
  ) {
    slider = new Slider(key, label, value, minimum, maximum, step, change, enabled: enabled);
    this.enabled = enabled;
    this.begin = begin;
    this.finish = finish;
  }
  public function body(context:BuildContext):ViewRoot {
    var gestures = new RootModifier()
      .on(UiEventKind.PointerDown, event -> if (enabled && event.button == 0) begin(event), UiEventPhase.Target)
      .on(UiEventKind.PointerUp, event -> if (event.button == 0) finish(true))
      .on(UiEventKind.PointerCancel, _ -> finish(false));
    return gestures.modify(slider).build(context);
  }
}
