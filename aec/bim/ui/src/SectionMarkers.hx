package materia.bim.ui;

import app.core.editor.viewport.DrawingSurface;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.theme.ThemeTokens;
import materia.arch.NamedSection;
import materia.arch.Plan;
import materia.bim.ui.FloorPlanEdit.PlanFrame;

/** Drawing targets and theme tokens for `SectionMarkers.paint`. */
typedef SectionPaintContext = {
  surface:DrawingSurface,
  canvas:Canvas,
  fonts:Null<FontCollection>,
  theme:ThemeTokens
}

private typedef Marker = {cut:NamedSection, at:Float, tag:Rect, lines:Array<String>}

/** Marker hit areas and drawing share the same world-to-screen projection. */
class SectionMarkers {
  static function layout(plan:Plan, frame:PlanFrame, width:Float, height:Float):Array<Marker> {
    final result:Array<Marker> = [];
    if (width < 94 || height < 30) return result;
    for (cut in NamedSection.list(plan)) {
      final at = cut.alongX ? frame.y(cut.offset) : frame.x(cut.offset);
      if (at < 0 || at > (cut.alongX ? height : width)) continue;
      // Keep horizontal tags within the fitted plan's right margin.
      final nameCount = cut.name.codePointCount();
      final split = cut.alongX && height >= 40 && nameCount > 6 ? cut.name.splitOnce(" ") : null;
      final lines = split != null && split.before != "" ? [split.before, split.after] : [cut.name];
      final w = Math.max(34, Math.min(cut.alongX ? 48 : 92, nameCount * 7 + 16));
      final h = lines.length == 2 ? 36 : 22;
      var x = cut.alongX ? width - w - 4 : Math.max(2, Math.min(width - w - 2, at - w / 2));
      var y = cut.alongX ? Math.max(2, Math.min(height - h - 2, at - h / 2)) : height - 26;
      while (result.exists(m -> x < m.tag.x + m.tag.width + 3 && x + w + 3 > m.tag.x
        && y < m.tag.y + m.tag.height + 3 && y + h + 3 > m.tag.y)) {
        if (cut.alongX) x -= w + 4;
        else y -= 26;
      }
      if (x >= 0 && y >= 0) result.push({cut: cut, at: at, tag: Rect(x, y, w, h), lines: lines});
    }
    return result;
  }

  public static function pick(plan:Plan, frame:PlanFrame, width:Float, height:Float, x:Float,
      y:Float):Null<NamedSection> {
    for (m in layout(plan, frame, width, height)) {
      final r = m.tag;
      if (x >= r.x && x <= r.x + r.width && y >= r.y && y <= r.y + r.height) return m.cut;
    }
    return null;
  }

  public static function paint(plan:Plan, frame:PlanFrame, width:Float, height:Float,
      ctx:SectionPaintContext):Void {
    if (plan.binding.value.section.length == 0) return;
    final t = ctx.theme;
    final canvas = ctx.canvas;
    final marks = layout(plan, frame, width, height);
    final ink = Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.62);
    for (m in marks) {
      final path = PathBuilder();
      final extent = m.cut.alongX ? width : height;
      var pos = 0.0;
      while (pos < extent) {
        final end = Math.min(pos + 8, extent);
        if (m.cut.alongX) path.moveTo(pos, m.at).lineTo(end, m.at);
        else path.moveTo(m.at, pos).lineTo(m.at, end);
        pos += 14;
      }
      canvas.strokeTransient(path.build(), ink, 1.3);
    }
    for (m in marks) {
      final r = m.tag;
      canvas.fillRoundedRect(r, 5, t.accent);
      for (i in 0...m.lines.length) {
        ctx.surface.label(canvas, ctx.fonts, m.lines[i], {
          cx: r.x + r.width / 2,
          cy: r.y + 11 + i * 14,
          max: r.width - 6,
          color: t.textOnAccent,
          size: 11
        });
      }
    }
  }
}
