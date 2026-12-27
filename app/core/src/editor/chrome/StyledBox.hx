package app.core.editor.chrome;

import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutPositioning;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;

/** Optional positioning and hit-testing settings for `StyledBox`. */
typedef StyledBoxOptions = {
  ?x:Float,
  ?y:Float,
  ?zIndex:Int,
  ?hitTest:Bool
}

/** An empty box drawn with its own style: a divider, a status dot, a highlight. */
struct StyledBox implements View {
  final style:LayoutStyle;
  final hitTest:Bool;

  /**
   * A `width` by `height` box filled with `background`, its corners rounded by `radius`. With `options.x` and
   * `options.y` it is placed absolutely at that point of its parent, at `options.zIndex`; without `options.hitTest`
   * pointers pass through it. Its parent gives it a slot (`Keyed`).
   */
  public function new(width:LayoutAxis, height:LayoutAxis, background:Color, radius:Float = 0.0,
      ?options:StyledBoxOptions) {
    style = LayoutStyle();
    style.width = width;
    style.height = height;
    style.background = background;
    style.radius = CornerRadii.all(radius);
    final x = options?.x;
    final y = options?.y;
    if (x != null && y != null) {
      style.positioning = LayoutPositioning.Absolute;
      style.positionX = x;
      style.positionY = y;
    }
    final zIndex = options?.zIndex ?? 0;
    if (zIndex != 0) style.zIndex = zIndex;
    hitTest = options?.hitTest ?? true;
  }

  public function build(context:BuildContext):ViewRoot {
    final node = context.createNode(context.rootId("box"), LayoutVisualKind.Box, style);
    node.hitTestSelf = hitTest;
    return node;
  }
}
