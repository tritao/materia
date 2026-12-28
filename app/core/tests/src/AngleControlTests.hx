import app.core.ui.AngleControl;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.widgets.controls.AngleDial.AngleDialOptions;
import haxeon.ui.widgets.controls.SliderGestures.SliderGestureHandlers;

/** The scrub strip beside an angle dial: what drags, keys and a cancelled drag ask the caller for. */
class AngleControlTests {
  public static function run(check:(Bool, String) -> Void):Void {
    final fonts = FontCollection.create();
    final ui = UiContext(null, fonts);
    defer {
      ui.dispose();
      fonts.dispose();
    }
    final frame = LayoutFrame(256, 100);
    var angle = 0.0;
    var begun = 0;
    final finished:Array<Bool> = [];
    final gestures:SliderGestureHandlers = {onBegin: _ -> begun++, onFinish: committed -> finished.push(committed)};
    var options:AngleDialOptions = {gestures: gestures};
    var enabled = true;
    function show():Void {
      _ = ui.submit(AngleControl("Rotation", angle, next -> angle = next, options, enabled), frame);
    }
    function is(expected:Float, message:String):Void
      check(Math.abs(angle - expected) < 1e-7, '$message: expected $expected, got $angle');
    function press(key:UiKey, ?modifiers:UiModifier):Void {
      final root = ui.root;
      if (root == null) throw "The strip is not mounted";
      ui.focusWidget(root.id);
      ui.key(UiEventKind.KeyDown, key, modifiers ?? UiModifier.empty());
      ui.key(UiEventKind.KeyUp, key, modifiers ?? UiModifier.empty());
      show();
    }
    show();
    final bounds = ui.root?.globalBounds();
    if (bounds == null) throw "The strip has no bounds";
    final x = bounds.x + 30;
    final y = bounds.y + bounds.height / 2;

    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 40, y);
    is(40, "a drag turns a degree for each pixel");
    ui.pointerUp(x + 60, y, 0);
    show();
    is(60, "the release turns to where the pointer ends");
    check(begun == 1 && finished.length == 1 && finished[0], "a drag begins and commits one gesture");

    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 100, y, UiModifier.Shift);
    ui.pointerUp(x + 100, y, 0, UiModifier.Shift);
    show();
    is(70, "Shift drags ten times finer");

    press(UiKey.Right);
    is(71, "an arrow key turns one degree");
    press(UiKey.Left, UiModifier.Shift);
    is(70.9, "Shift makes a key step a tenth of a degree");
    press(UiKey.PageUp);
    is(85.9, "Page Up turns fifteen degrees");
    press(UiKey.Home);
    is(85.9, "Home needs a limit to go to");

    options = {minimum: -10.0, maximum: 90.0, gestures: gestures};
    show();
    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 200, y);
    ui.pointerUp(x + 200, y, 0);
    show();
    is(90, "a drag stops at the limit");
    press(UiKey.Home);
    is(-10, "Home turns to the lower limit");

    options = {detents: [0.0, 45.0, 90.0], gestures: gestures};
    show();
    press(UiKey.Right);
    is(0, "a key goes to the next detent");
    press(UiKey.Right);
    is(45, "a key goes from detent to detent");

    enabled = false;
    show();
    final before = begun;
    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 40, y);
    ui.pointerUp(x + 40, y, 0);
    is(45, "a disabled strip does not turn");
    check(begun == before, "a disabled strip begins no gesture");
  }
}
