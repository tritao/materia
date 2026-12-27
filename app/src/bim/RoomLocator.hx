package app.bim;

import bimkit.core.Storey;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Rect;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.style.StyleType;

private class LocatorState implements std.Observable {
  public function new() {}
}

/** A storey key plan for rooms that may be occluded in the 3D view. */
struct RoomLocator implements Stateful<LocatorState> {
  public static final Kind = new StyleType("room-locator");
  final level:Storey;
  final id:String;

  public function new(level:Storey, id:String) {
    this.level = level;
    this.id = id;
  }

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):LocatorState return new LocatorState();

  public function body(context:BuildContext, state:LocatorState):ViewRoot {
    final style = new LayoutStyle {width = LayoutAxis.fixed(390), height = LayoutAxis.fixed(120)};
    final node = context.createNode(context.rootId("locator"), LayoutVisualKind.Custom, style);
    final t = context.theme.tokens;
    final b = archkit.PlanDrawing.bounds([level], []);
    final w = b.east - b.west, h = b.north - b.south;
    node.onPaint((canvas, bounds) -> {
      if (w <= 0 || h <= 0) return;
      final scale = Math.min((bounds.width - 8) / w, (bounds.height - 8) / h);
      final x = (bounds.width - w * scale) / 2, y = (bounds.height - h * scale) / 2;
      for (room in level.spaces) {
        for (part in room.parts) {
          final r = new Rect(x + (part.x - b.west) * scale, y + (b.north - part.north()) * scale, part.width * scale,
            part.depth * scale);
          canvas.fillRect(r, room.id == id ? t.accent : t.surfaceSunken);
          canvas.drawRectBorder(r, 1, t.textSecondary);
        }
      }
    });
    return node;
  }
}
