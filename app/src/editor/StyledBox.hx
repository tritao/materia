package app.editor;

import haxeon.ui.Color;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutNode.LayoutVisualKind;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Key;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;

/** An empty box drawn with its own style: a divider, a status dot, a highlight. */
class StyledBox implements View {
  final key:Key;
  final style:LayoutStyle;

  /** A `width` by `height` box filled with `background`, its corners rounded by `radius`. */
  public function new(key:String, width:LayoutAxis, height:LayoutAxis, background:Color, radius:Float = 0.0) {
    this.key = new Key(key);
    style = new LayoutStyle();
    style.width = width;
    style.height = height;
    style.background = background;
    style.radiusTopLeft = style.radiusTopRight = style.radiusBottomLeft = style.radiusBottomRight = radius;
  }

  public function body(context:BuildContext):ViewRoot return context.withScope(key, () -> {
    return context.createNode(context.rootId("box"), LayoutVisualKind.Box, style);
  });
}
