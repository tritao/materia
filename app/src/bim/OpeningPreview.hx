package app.bim;

import archkit.OpeningFields;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.style.StyleType;

private class PreviewState implements std.Observable {
  public function new() {}
}

/** Schematic elevation of the opening above the finished floor. */
struct OpeningPreview implements Stateful<PreviewState> {
  public static final Kind = new StyleType("opening-preview");
  final o:bimkit.core.Opening;
  final axon:Bool;

  public function new(o:bimkit.core.Opening, axon:Bool) {
    this.o = o;
    this.axon = axon;
  }

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):PreviewState return new PreviewState();

  public function body(context:BuildContext, state:PreviewState):ViewRoot {
    final style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(158)};
    final node = context.createNode(context.rootId("preview"), LayoutVisualKind.Custom, style);
    final t = context.theme.tokens;
    node.onPaint((canvas, bounds) -> {
      final w = bounds.width, h = bounds.height;
      if (w < 80 || h < 40) return;
      final door = o.kind == "door";
      final wall = Math.max(240, o.frameDepth + o.setback + 90.0);
      final dx = axon ? 0.52 : 0.0, dy = axon ? 0.34 : 0.0;
      final extra = Math.max(o.bearing(), o.trim?.overhang(o) ?? 0.0);
      final projection = Math.max(o.shadeProjection, o.sillProjection);
      final depth = wall + projection + (o.trim?.depth ?? 0) * 2;
      final high = o.sill + o.height + Math.max(o.shadeHeight(), Math.max(o.lintelHeight, extra));
      final scale = Math.min((w - 32) / (o.width + 2 * extra + dx * depth), (h - 28) / (high + dy * depth));
      final left = (w - (o.width + dx * (wall - projection)) * scale) / 2, floor = h - 12;
      canvas.fillRect(new Rect(0, 0, w, h), t.surfaceSunken);
      function x(a:Float, b:Float):Float return left + (a + b * dx) * scale;
      function y(b:Float, c:Float):Float return floor - (c + b * dy) * scale;
      function line(a:Float, b:Float, c:Float, d:Float):Void {
        final path = new PathBuilder();
        path.moveTo(a, b).lineTo(c, d);
        canvas.strokeTransient(path.build(), t.textSecondary, 1);
      }
      line(12, floor, w - 12, floor);
      function box(a:Float, b:Float, c:Float, width:Float, thickness:Float, height:Float, rgb:Int):Void {
        if (height <= 0 || width <= 0) return;
        final l = x(a, b), r = x(a + width, b), u = y(b, c + height), v = y(b, c);
        final run = thickness * dx * scale, rise = thickness * dy * scale;
        function face(p:PathBuilder, f:Float):Void {
          final shape = p.close().build();
          canvas.fillTransient(shape,
            haxeon.ui.Color.rgba((rgb >> 16 & 255) * f / 255, (rgb >> 8 & 255) * f / 255, (rgb & 255) * f / 255, 1));
          canvas.strokeTransient(shape, haxeon.ui.Color.rgba(0.1, 0.16, 0.2, 0.6), 0.5);
        }
        if (axon) {
          face(new PathBuilder().moveTo(l, u).lineTo(l + run, u - rise).lineTo(r + run, u - rise).lineTo(r, u), 1);
          face(new PathBuilder().moveTo(r, u).lineTo(r + run, u - rise).lineTo(r + run, v - rise).lineTo(r, v), 0.62);
        }
        face(new PathBuilder().moveTo(l, u).lineTo(r, u).lineTo(r, v).lineTo(l, v), 0.92);
      }
      final f = o.frame(), d = o.depthIn(wall), start = o.frameStart(wall);
      final z = o.sill, top = z + o.height, width = o.width;
      final frame = OpeningFields.finish(o.materials?.frame, o.frameFinish);
      final panel = OpeningFields.tint(o.materials?.panel, door ? 0xb06c39 : 0x93c6dc);
      final trim = OpeningFields.tint(o.materials?.trim, 0xaaa79f);
      final base = z + (door ? o.thresholdRise() : f);
      final span = top - f - base;
      box(-o.bearing(), 0, top, width + 2 * o.bearing(), wall, o.lintelHeight, trim);
      box(0, -o.sillProjection, z - o.sillThickness, width, wall + o.sillProjection, o.sillThickness, trim);
      final thickness = o.panelDepth(d);
      if (o.sliding()) {
        for (i in 0...2) {
          box(o.trackStart(i), start + d * (i == 0 ? 0.25 : 0.75) - thickness / 2,
            base, o.clearWidth() / 2, thickness, span, panel);
        }
      } else {
        box(f, start + (d - thickness) / 2, base, o.clearWidth(), thickness, span, panel);
      }
      box(0, start, z, f, d, o.height - f, frame);
      box(width - f, start, z, f, d, o.height - f, frame);
      box(0, start, top - f, width, d, f, frame);
      if (!door) box(f, start, z, o.clearWidth(), d, f, frame);
      final split = o.operation == "double" || o.sliding();
      if (split) box(width / 2 - f / 4, start, base, f / 2, d, span, frame);
      final leaves = split ? 2 : 1;
      final leaf = o.clearWidth() / leaves;
      for (i in 0...leaves) {
        final offset = f + i * leaf;
        for (j in 0...o.mullions)
          box(offset + leaf * (j + 1) / (o.mullions + 1) - f / 2, start, base, f, d, span, frame);
        if (door && o.handleStyle() != "none") {
          final pull = o.handleStyle() == "pull";
          box(offset + (i == 0 ? leaf - 135 : 65), start - 35, base + span * 0.46, pull ? 36 : 105, 45, pull ? 300 : 35,
            0xd7d8d9);
        }
      }
      for (j in 0...o.transoms)
        box(f, start, base + span * (j + 1) / (o.transoms + 1) - f / 2, o.clearWidth(), d, f, frame);
      if (o.hinged()) {
        line(x(f, start), y(start, base), x(width - f, start), y(start, base + span / 2));
        line(x(f, start), y(start, top - f), x(width - f, start), y(start, base + span / 2));
      }
      box(0, -o.shadeProjection, top, width, o.shadeProjection, o.shadeHeight(), frame);
      final joinery = o.trim;
      if (joinery != null) {
        if (joinery.threshold != "none") {
          final strip = joinery.strip(o, wall);
          box(strip.x, strip.y, strip.z, strip.width, strip.depth, strip.height,
            OpeningFields.finish(o.materials?.threshold, joinery.thresholdFinish));
        }
        for (item in joinery.casing(o, wall)) {
          box(item.x, item.y, item.z, item.width, item.depth, item.height,
            OpeningFields.finish(o.materials?.casing, joinery.finish));
        }
      }
    });
    return node;
  }
}
