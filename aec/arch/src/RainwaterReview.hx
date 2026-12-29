package materia.arch;

import materia.arch.ServiceLayout.ServiceSegment;
import std.text.StringBuilder;

/** The storm a gutter and its drains are checked against. */
struct RainwaterBasis {
  /** Millimetres per hour, from the rainfall rules of the country. */
  public final intensity:Float;
  /** The part of its depth that a gutter may fill to. */
  public final fill:Float;
  /** Manning–Strickler coefficient for the buried drains. */
  public final strickler:Float = 80;
  public final pipeWall:Float = 3.2;
  /** Trial soil depth over a buried drain with no vehicle traffic. */
  public final cover:Float = 300;
}

/** Advisory sizes and clearances from the eaves to the last chamber. Gutters
    follow EN 12056-3 for level rectangular eaves gutters, downpipes its
    Wyly-Eaton limit at one third full. No outfall or soakaway is assessed. */
class RainwaterReview {
  static final HEADER = "type,id,catchment_m2,flow_ls,capacity_ls,used_pct,length_mm,fall_mm_per_m,"
    + "x_mm,y_mm,z_mm,raft_gap_mm,cover_mm,trench_margin_mm,status\n";
  /** Coordinates sit on a whole-millimetre grid, so a drop can miss the pipe axis by half of one. */
  static inline final ALIGN = 1.0;

  /** Design capacity in l/s of a level channel, `length` from its outlet to the farther stop end. */
  public static function gutterCapacity(width:Float, depth:Float, length:Float):Float {
    final area = width * depth;
    final ratio = length / depth;
    final shape = Math.pow(depth / width, 0.25);
    final run = if (ratio <= 50) 1.0 else if (ratio <= 200) 1 - 0.2 * (ratio - 50) / 150 else Math.max(0,
      0.8 - 0.2 * (ratio - 200) / 300);
    return 0.9 * run * 3.48e-5 * shape * Math.pow(area, 1.25);
  }

  public static function downpipeCapacity(bore:Float):Float return 5.0e-5 * Math.pow(bore, 2.667);

  /** Full-bore flow in l/s. `fall` is in mm per m. */
  public static function drainCapacity(bore:Float, fall:Float, strickler:Float):Float {
    final d = bore / 1000;
    return strickler * Math.PI * d * d / 4 * Math.pow(d / 4, 2 / 3) * Math.sqrt(fall / 1000) * 1000;
  }

  static function toSegment(x:Float, y:Float, s:ServiceSegment):Float {
    final dx = s.b.x - s.a.x;
    final dy = s.b.y - s.a.y;
    final square = dx * dx + dy * dy;
    final t = square == 0 ? 0.0 : Math.max(0, Math.min(1, ((x - s.a.x) * dx + (y - s.a.y) * dy) / square));
    return Math.sqrt(Math.pow(x - s.a.x - t * dx, 2) + Math.pow(y - s.a.y - t * dy, 2));
  }

  /** Clear plan distance from a drain to the raft and its edge courses, or a negative number where they overlap. */
  static function raftGap(plan:Plan, s:ServiceSegment, edging:Float):Null<Float> {
    final raft = plan.building.raft;
    if (raft == null || raft.polygon != null) return null;
    var gap = Math.POSITIVE_INFINITY;
    for (box in raft.parts) {
      // Clip the axis to the rectangle first. Two apart shapes are nearest at a corner or an end.
      var from = 0.0;
      var to = 1.0;
      for (side in [
        {at: s.a.x, step: s.b.x - s.a.x, low: box.west * 1.0, high: box.east * 1.0},
        {at: s.a.y, step: s.b.y - s.a.y, low: box.south * 1.0, high: box.north * 1.0}
      ]) {
        if (side.step == 0) {
          if (side.at < side.low || side.at > side.high) to = -1;
          continue;
        }
        final p = (side.low - side.at) / side.step;
        final q = (side.high - side.at) / side.step;
        from = Math.max(from, Math.min(p, q));
        to = Math.min(to, Math.max(p, q));
      }
      if (from <= to) return -s.diameter / 2;
      for (x in [box.west, box.east]) {
        for (y in [box.south, box.north]) gap = Math.min(gap, toSegment(x, y, s));
      }
      for (p in [s.a, s.b]) gap = Math.min(gap, toBox(p.x, p.y, box));
    }
    return gap - s.diameter / 2 - edging;
  }

  static function toBox(px:Float, py:Float, box:materia.bim.core.PadFooting.ConcreteBox):Float {
    final x = Math.max(0, Math.max(box.west - px, px - box.east));
    final y = Math.max(0, Math.max(box.south - py, py - box.north));
    return Math.sqrt(x * x + y * y);
  }

  /** Least distance to the raft beyond the depth of the pipe below its base.
      A negative margin puts the trench inside a 45 degree line from the raft. */
  static function trenchMargin(plan:Plan, s:ServiceSegment):Null<Float> {
    final raft = plan.building.raft;
    if (raft == null || raft.polygon != null) return null;
    final steps = Math.ceil(s.length() / 50);
    var margin = Math.POSITIVE_INFINITY;
    for (i in 0...steps + 1) {
      final t = i / steps;
      final x = s.a.x + (s.b.x - s.a.x) * t;
      final y = s.a.y + (s.b.y - s.a.y) * t;
      final below = raft.bottom - (s.a.z + (s.b.z - s.a.z) * t) + s.diameter / 2;
      for (box in raft.parts) margin = Math.min(margin, toBox(x, y, box) - s.diameter / 2 - Math.max(0, below));
    }
    return margin;
  }

  static function raftEdging(plan:Plan):Float {
    final seen:Map<String, Float> = [];
    for (p in plan.building.raftEdge) {
      for (c in p.layers()) seen.set(c.layer.id, p.depth);
    }
    var total = 0.0;
    for (depth in seen) total += depth;
    return total;
  }

  static function show(n:Null<Float>):String return n == null ? "" : '${n.roundTo(3)}';

  public static function csv(plan:Plan, rain:RainwaterBasis):Result<String, String> {
    final out = StringBuilder();
    out.append(HEADER);
    function row(type:String, id:String, area:Null<Float>, flow:Float, capacity:Float, length:Float,
        fall:Null<Float>, x:Float, y:Float, z:Float, gap:Null<Float>, cover:Null<Float>, margin:Null<Float>,
        ok:Bool):Void {
      final numbers = [area, flow, capacity, 100 * flow / capacity, length, fall, x, y, z, gap, cover,
        margin].map(show);
      out.append('$type,$id,${numbers.join(",")},${ok ? "OK" : "REVIEW"}\n');
    }
    final segments = (try ServiceLayout.resolve(plan)).filter(s -> s.system == "rain");
    final arriving:Map<String, Float> = [];
    for (roof in plan.building.roofs) {
      final drainage = roof.spec.trim?.drainage;
      if (drainage == null) continue;
      if (drainage.round || drainage.scupperEdge != "" || (switch roof.spec.form {
        case "gable" | "mono": false;
        default: true;
      })) {
        return Err('Rainwater review needs rectangular gutters on a gable or mono-pitch roof #${roof.spec.id}');
      }
      final width = drainage.width - 2 * drainage.gutter.thickness;
      final depth = (drainage.depth - drainage.gutter.thickness) * rain.fill;
      final bore = drainage.size - 2 * drainage.pipe.thickness;
      for (part in roof.trim) {
        for (i in 0...part.runs.length) {
          final run = part.runs[i];
          final id = '${roof.spec.id}/${i + 1}';
          final foot = run.discharge?.foot;
          final outlet = run.outlet;
          if (foot == null || outlet == null) return Err('Gutter $id has no downpipe');
          var area = 0.0;
          for (face in roof.surface.faces) {
            final ring = [for (v in face) roof.surface.vertices[v]];
            var low = ring[0];
            var sum = 0.0;
            for (p in ring) {
              if (p.z < low.z) low = p;
            }
            final edge = run.horizontal ? low.y : low.x;
            // The other eave is a whole roof slope away.
            if (part.runs.exists(r -> r.horizontal == run.horizontal
              && Math.abs(r.centre - edge) < Math.abs(run.centre - edge))) {
              continue;
            }
            var last = ring[ring.length - 1];
            for (p in ring) {
              sum += last.x * p.y - p.x * last.y;
              last = p;
            }
            area += Math.abs(sum) / 2 + (run.end - run.start) * (Math.abs(run.centre - edge) + drainage.width / 2);
          }
          area /= 1e6;
          final flow = area * rain.intensity / 3600;
          final length = Math.max(outlet - run.start, run.end - outlet);
          final carries = gutterCapacity(width, depth, length);
          row("gutter", id, area, flow, carries, length, 0, run.horizontal ? outlet : run.centre,
            run.horizontal ? run.centre : outlet, foot.z, null, null, null, flow <= carries);
          final drop = segments.find(s -> s.vertical() && Math.abs(s.a.x - foot.x) <= ALIGN
            && Math.abs(s.a.y - foot.y) <= ALIGN && s.a.z <= foot.z);
          if (drop != null) arriving.set(drop.a.id, (arriving.get(drop.a.id) ?? 0) + flow);
          final limit = downpipeCapacity(bore);
          row("downpipe", id, null, flow, limit, 0, null, foot.x, foot.y, foot.z, null, null, null,
            drop != null && flow <= limit);
        }
      }
    }
    final raft = plan.building.raft;
    final edging = raftEdging(plan);
    // Runs always descend, so every inflow is known before the segment leaving it.
    final order = segments.copy();
    order.sort((p, q) -> std.Comparison.compare(q.a.z, p.a.z));
    for (i in 0...order.length) {
      final s = order[i];
      if (order.count(o -> o.a.id == s.a.id) > 1) return Err('Rain run #${s.id} splits at #${s.a.id}');
      final flow = arriving.get(s.a.id) ?? 0.0;
      arriving.set(s.b.id, (arriving.get(s.b.id) ?? 0) + flow);
      final bore = s.diameter - 2 * rain.pipeWall;
      final gap = raftGap(plan, s, edging);
      final reach = Math.sqrt(Math.pow(s.b.x - s.a.x, 2) + Math.pow(s.b.y - s.a.y, 2));
      final fall = s.vertical() ? null : 1000 * (s.a.z - s.b.z) / reach;
      // Without a survey the finished ground is level at the raft exposure.
      final cover = fall == null || raft == null || plan.building.terrain != null ? null
        : raft.top - raft.spec.exposure - Math.max(s.a.z, s.b.z) - s.diameter / 2;
      final margin = trenchMargin(plan, s);
      final carries = fall == null ? downpipeCapacity(bore) : drainCapacity(bore, fall, rain.strickler);
      final ok = flow > 0 && flow <= carries && s.diameter >= 100 && (gap == null || gap > 0)
        && (fall == null || (fall >= 5 && fall <= 40)) && (cover == null || cover >= rain.cover)
        && (margin == null || margin >= 0);
      row(s.vertical() ? "gully" : "drain", '${s.id}/${s.index}', null, flow, carries, s.length(), fall, s.b.x, s.b.y,
        s.b.z, gap, cover, margin, ok);
    }
    return Ok(out.toString());
  }
}
