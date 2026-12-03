package app.editor;

import haxeon.ui.Color;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutNode.LayoutVisualKind;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutPositioning;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Key;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;

/** An empty box drawn with its own style: a divider, a status dot, a highlight. */
class StyledBox implements View {
  final key:Key;
  final style:LayoutStyle;
  final hitTest:Bool;

  /**
   * A `width` by `height` box filled with `background`, its corners rounded by `radius`. With `x` and `y` it is placed
   * absolutely at that point of its parent, at `zIndex`; without `hitTest` pointers pass through it.
   */
  public function new(key:String, width:LayoutAxis, height:LayoutAxis, background:Color, radius:Float = 0.0, ?x:Float,
      ?y:Float, zIndex:Int = 0, hitTest:Bool = true) {
    this.key = new Key(key);
    style = new LayoutStyle();
    style.width = width;
    style.height = height;
    style.background = background;
    style.radiusTopLeft = style.radiusTopRight = style.radiusBottomLeft = style.radiusBottomRight = radius;
    if (x != null && y != null) {
      style.positioning = LayoutPositioning.Absolute;
      style.positionX = x;
      style.positionY = y;
    }
    if (zIndex != 0) style.zIndex = zIndex;
    this.hitTest = hitTest;
  }

  public function body(context:BuildContext):ViewRoot return context.withScope(key, () -> {
    var node = context.createNode(context.rootId("box"), LayoutVisualKind.Box, style);
    node.hitTestSelf = hitTest;
    return node;
  });
}
