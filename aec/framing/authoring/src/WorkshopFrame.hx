package materia.framing.authoring;

import materia.arch.BuildingSheetInput.ViewportInput;
import materia.arch.Plan;
import materia.arch.QuantityExport;
import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceSegment;
import materia.arch.ServiceLayout;
import materia.drawing.Sheet.Viewport;
import materia.drawing.Sheet;
import materia.framing.ServiceFrameSteel;

/** Where a pipe in a frame ends at a fitting, or leaves the frame and is joined on site. */
struct FrameEnd {
  public final tag:String;
  public final kind:String;
  public final run:ServiceSegment;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  /** The other frame for a pipe between two frames. */
  public final to:String;
}

/** Contents and elevation of one service frame, taken from the routes that cross it. */
class WorkshopFrame {

  static inline final TABLE = 112.0;

  public final pipes:Array<{run:ServiceSegment, a:ServicePoint, b:ServicePoint}> = [];
  public final ends:Array<FrameEnd> = [];

  public function new(plan:Plan, public final steel:ServiceFrameSteel) {
    final box = steel.spec;
    final wet = ServiceLayout.segments(plan).filter(s -> s.system == "cold" || s.system == "hot");
    final uses:Map<String, Int> = [];
    for (s in wet) {
      for (p in [s.a, s.b]) uses.set(p.id, (uses.get(p.id) ?? 0) + 1);
    }
    var taps = 0;
    var joints = 0;
    for (s in wet) {
      if (s.a.level == box.level) {
        final range = inside(s, box);
        if (range == null) continue;
        final a = along(s, range.from);
        final b = along(s, range.to);
        pipes.push({run: s, a: a, b: b});
        for (end in [
          {t: range.from, limit: 0.0, p: s.a, at: a, far: s.a},
          {t: range.to, limit: 1.0, p: s.b, at: b,
            far: s.b}
        ]) {
          if (end.t != end.limit) {
            final peer = plan.building.serviceFrames.find(f -> f.id != box.id && f.level == box.level
              && inside(s, f) != null);
            ends.push(FrameEnd('J${++joints}', "joint", s, end.at.x, end.at.y, end.at.z, peer?.id ?? ""));
          } else if (uses.get(end.p.id) == 1)
            ends.push(FrameEnd('T${++taps}', "tap", s, end.at.x, end.at.y, end.at.z, ""));
        }
      }
    }
  }

  static function along(s:ServiceSegment, t:Float):ServicePoint
    return s.a.with(x: s.a.x + (s.b.x - s.a.x) * t, y: s.a.y + (s.b.y - s.a.y) * t, z: s.a.z + (s.b.z - s.a.z) * t);

  /** The part of a segment inside a frame, as fractions of its length. */
  static function inside(s:ServiceSegment, box:materia.bim.core.ServiceFrame):Null<{from:Float, to:Float}> {
    var from = 0.0, to = 1.0;
    for (axis in [
      {p: s.a.x, d: s.b.x - s.a.x, low: box.x * 1.0, size: box.width},
      {p: s.a.y, d: s.b.y - s.a.y, low: box.y * 1.0, size: box.depth},
      {p: s.a.z, d: s.b.z - s.a.z, low: box.elevation * 1.0, size: box.height}
    ]) {
      if (axis.d == 0) {
        if (axis.p < axis.low || axis.p > axis.low + axis.size) return null;
        continue;
      }
      final u = (axis.low - axis.p) / axis.d, v = (axis.low + axis.size - axis.p) / axis.d;
      from = Math.max(from, Math.min(u, v));
      to = Math.min(to, Math.max(u, v));
    }
    return to - from > 0.000001 ? {from: from, to: to} : null;
  }

  public function pipeMetres(system:String):Float {
    var sum = 0.0;
    for (p in pipes) {
      if (p.run.system == system) {
        sum += Math.sqrt(square(p.b.x - p.a.x) + square(p.b.y - p.a.y)
          + square(p.b.z - p.a.z)) / 1000;
      }
    }
    return sum;
  }

  static function square(v:Float):Float return v * v;

  /** Seen from the room, with every fitting and site joint listed beside it. */
  public function drawing(v:ViewportInput):Viewport {
    final s = steel.spec;
    final run = s.run() * 1.0;
    // Looking at a north or west face, the plan axis runs from right to left.
    final flip = s.face == North || s.face == West;
    function u(x:Float, y:Float):Float {
      final d = s.alongX() ? x - s.x : y - s.y;
      return flip ? run - d : d;
    }
    final view = Viewport(v.header.id ?? "", v.header.labels[0], v.x.amount, v.y.amount, v.scale,
      {left: 0, bottom: -150, right: run, top: s.height + 40.0}, {extraRight: TABLE});
    for (p in steel.parts) {
      final box = ServiceFrameSteel.box(p);
      final z = box.low[2] - s.elevation;
      final a = u(box.low[0], box.low[1]);
      final b = u(box.low[0] + box.size[0], box.low[1] + box.size[1]);
      view.rect(Math.min(a, b), z, Math.max(a, b), z + box.size[2], p.role == "post" ? "#9fb4c0" : "#c4d1d9");
    }
    for (p in pipes) {
      view.marks.push(Line(view.px(u(p.a.x, p.a.y)), view.py(p.a.z - s.elevation),
        view.px(u(p.b.x, p.b.y)), view.py(p.b.z - s.elevation), p.run.ink(), 0.7));
    }
    for (e in ends) {
      final x = view.px(u(e.x, e.y));
      final y = view.py(e.z - s.elevation);
      view.marks.push(Box(x - 2.4, y - 1.7, 4.8, 3.4, "#ffffff", 0.18));
      view.label(x, y, e.tag, 2.1, 4.6, e.run.ink());
    }
    final base = view.py(-110);
    for (x in [0.0, run]) view.marks.push(Line(view.px(x), base - 1.5, view.px(x), base + 1.5, Sheet.dark, 0.18));
    view.marks.push(Line(view.px(0), base, view.px(run), base, Sheet.dark, 0.13));
    view.label(view.px(run / 2), base - 2, '${s.run()}', 2.6, run / v.scale);
    final left = view.px(run) + 8;
    final columns = [5.0, 27, 55, 78, 96];
    function row(y:Float, cells:Array<String>, ink:String):Void
      for (i => text in cells)
        view.label(left + columns[i], y, text, 2.3, if (i == 1) 26 else if (i == 2) 28 else 19, ink);
    row(6, ["", "Pipe", "End", "From left", "Height"], Sheet.accent);
    for (i => e in ends) {
      row(10.5 + i * 4.2, [
        e.tag,
        '${e.run.system} ${e.run.diameter}',
        if (e.kind == "tap") "fitting" else if (e.to != "") "to next frame" else "site joint",
        '${Math.round(u(e.x, e.y))}',
        '${Math.round(e.z - s.elevation)}'
      ], Sheet.dark);
    }
    view.label(left + 50, 14 + ends.length * 4.2,
      '${s.profile} posts and rails, ${s.height} high, ${s.reach()} deep, ${Math.round(steel.kg())} kg steel', 2.4, 100,
      Sheet.accent);
    return view;
  }

  public static function csv(plan:Plan):String {
    final rows = ["frame,name,item,part,detail,length_mm,kg,x_mm,y_mm,z_mm"];
    final text = QuantityExport.field;
    function n(v:Float):Float return v.roundTo(2);
    for (steel in ServiceFrameSteel.resolve(plan.building)) {
      final frame = WorkshopFrame(plan, steel);
      final s = steel.spec;
      final name = text(s.id) + "," + text(s.label);
      for (p in steel.parts) {
        final low = ServiceFrameSteel.box(p).low;
        rows.push('$name,steel,${text(p.label)},${text(p.section.profile)},${n(p.length)},${n(p.kg())},${n(low[0])},${n(low[1])},${n(low[2])}');
      }
      for (system in ["cold", "hot"])
        rows.push('$name,pipe,${text(system)},"",${n(frame.pipeMetres(system) * 1000)},,,,');
      for (e in frame.ends) {
        rows.push('$name,${e.kind},${text(e.tag)},'
          + '${text(e.run.label + ", " + e.run.system + " " + e.run.diameter + (e.to == "" ? "" : ", to " + e.to))},,,'
          + '${n(e.x)},${n(e.y)},${n(e.z)}');
      }
    }
    return rows.join("\r\n") + "\r\n";
  }
}
