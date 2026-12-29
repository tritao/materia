package materia.arch;

import materia.bim.core.Storey;

/** Upright annotations in output coordinates (pixels or paper millimetres). */
struct OpeningTag {
  public final id:String;
  public final text:String;
  public final x:Float;
  public final y:Float;
  public final width:Float;
  public final height:Float;

  public final anchorX:Float;
  public final anchorY:Float;
  public final leader:Bool;

  public function contains(u:Float, v:Float):Bool
    return Math.abs(x - u) <= width / 2 && Math.abs(y - v) <= height / 2;

  public static function layout(plan:Plan, level:Storey, left:Float, top:Float, scale:Float,
      size:Float = 11, paper:Bool = false):Array<OpeningTag> {
    final tags:Array<OpeningTag> = [];
    function place(o:materia.bim.core.Opening, cx:Float, cy:Float, nx:Float, ny:Float, depth:Float):Void {
      final text = plan.openingTag(o.id);
      if (text == "" || (!paper && !plan.marks.moved(o.id) && o.width * scale < 2.5 * size)) return;
      final width = (0.7 * text.codePointCount() + 0.85) * size;
      final height = 1.55 * size;
      final half = (Math.abs(nx) * width + Math.abs(ny) * height) / 2;
      final gap = size * (paper ? 0.2 : 0.45);
      final offset = (depth / 2 + o.sillProjection) * scale + half + gap;
      if (plan.marks.moved(o.id)) {
        tags.push(OpeningTag(o.id, text, cx + plan.marks.x(o.id) * scale, cy - plan.marks.y(o.id) * scale, width,
          height, cx, cy, true));
        return;
      }
      // Prefer the side opposite the swing. Stagger close neighbours.
      for (lane in 0...3) {
        final distance = offset + lane * (2 * half + gap);
        final x = cx + nx * distance;
        final y = cy + ny * distance;
        if (tags.exists(t -> Math.abs(t.x - x) < (t.width + width) / 2 + gap && Math.abs(t.y - y) < height + gap))
          continue;
        tags.push(OpeningTag(o.id, text, x, y, width, height, cx, cy, false));
        break;
      }
    }
    for (w in level.walls) {
      for (o in w.openings) {
        final symbol = PlanDrawing.symbol(w, o, plan);
        place(o, left + (symbol.x + (w.vertical ? 0 : o.width / 2)) * scale,
          top - (symbol.y + (w.vertical ? o.width / 2 : 0)) * scale,
          w.vertical ? -symbol.side : 0, w.vertical ? 0 : -symbol.side, w.assembly.thickness);
      }
    }
    for (room in level.polygons) {
      for (part in room.parts) {
        for (o in part.openings) {
          final mid = part.point(o.along + o.width / 2, 0);
          final side = plan.door(o.id)?.swing == "out" ? o.inside : -o.inside;
          place(o, left + mid.x * scale, top - mid.y * scale, -side * part.uy(), -side * part.ux(), part.depth);
        }
      }
    }
    return tags;
  }
}
