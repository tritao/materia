package materia.bim.ui;

import haxeon.ui.Rect;
import materia.arch.Plan;
import materia.arch.StairEdit;
import materia.bim.core.Stair;
import materia.bim.ui.FloorPlanEdit.PlanFrame;

/** World-axis grips anchored to the frozen bottom riser. */
struct StairGrip {
  public final stair:Stair;
  public final field:String;
  public final rect:Rect;
  public final horizontal:Bool;
  public final origin:Int;
  public final factor:Int;
  public final initial:Int;

  public static function list(plan:Plan, frame:PlanFrame, selected:String):Array<StairGrip> {
    final s = plan.building.stairs.find(item -> selected.startsWith("hxon:")
      && ArchitectureGeometry.sourceId(selected) == item.spec.id && item.spec.base == frame.level.id);
    return s == null ? [] : handles(s, frame);
  }

  static function handles(s:Stair, frame:PlanFrame):Array<StairGrip> {
    final grips:Array<StairGrip> = [];
    final f = s.strips[0];
    final w = s.spec.width;
    final centre = f.vertical ? s.spec.x : s.spec.y;
    function add(field:String, distance:Float, offset:Int, along:Bool, factor:Int, initial:Int):Void {
      final horizontal = along != f.vertical;
      final a = f.at(distance);
      final b = centre + offset;
      final x = frame.x(f.vertical ? b : a);
      final y = frame.y(f.vertical ? a : b);
      final dx = horizontal ? 7 : 10;
      final dy = horizontal ? 10 : 7;
      grips.push(StairGrip(s, field, Rect(x - dx, y - dy, 2 * dx, 2 * dy), horizontal,
        Math.round(along ? a : b), factor, initial));
    }
    add("run", f.run, 0, true, f.sign, f.run);
    add("width", f.run / 2, Math.ceil(w / 2), false, 2, w);
    add("risers", f.run / 2, -Math.ceil(w / 2), true, f.sign, s.count);
    if (s.strips.length > 1) {
      final d = s.strips[1].run;
      if (s.spec.winders == 0) add("landingDepth", f.run + d, 0, true, f.sign, d);
      final side = (s.spec.layout.endsWith("left") ? 1 : -1) * (f.vertical ? -f.sign : f.sign);
      add("layout", f.run + d - w / 2, side * Math.ceil(w / 2), false, side, Math.ceil(w / 2));
    }
    return grips;
  }

  public static function pick(plan:Plan, frame:PlanFrame, selected:String, x:Float, y:Float):Null<StairGrip> {
    for (g in list(plan, frame, selected)) {
      final r = g.rect;
      if (x >= r.x - 3 && x <= r.x + r.width + 3 && y >= r.y - 3 && y <= r.y + r.height + 3) return g;
    }
    return null;
  }

  public function change(base:Plan, delta:Float):Result<Plan, String> {
    final id = stair.spec.id;
    if (field == "layout") {
      final size = initial + factor * delta;
      if (size >= 0) return Ok(base);
      return StairEdit.flipTurn(base, id);
    }
    if (field == "risers") {
      final target = initial + Math.round(factor * delta / 100.0);
      if (target == initial) return Ok(base);
      return StairEdit.setRisers(base, id, target);
    }
    final size = initial + factor * delta;
    if (size <= 0 || size > 2147483647.0) return Err("Choose a positive dimension");
    final mm = Math.round(size);
    return switch field {
      case "run": StairEdit.setRun(base, id, mm);
      case "width": StairEdit.setWidth(base, id, mm);
      case "landingDepth": StairEdit.setLandingDepth(base, id, mm);
      default: Err("Missing stair field");
    };
  }

  public function liveStair(?preview:Plan):Stair {
    if (preview == null) return stair;
    return preview.building.stairs.find(item -> item.spec.id == stair.spec.id) ?? stair;
  }

  public function caption(delta:Float, ?preview:Plan):String {
    final live = liveStair(preview);
    final metrics = StairEdit.metrics(live);
    if (field == "layout") {
      return delta == 0 ? 'Drag across centre to flip turn · ${metrics.summary}'
        : 'Turn ${live.spec.layout} · ${metrics.summary}';
    }
    if (field == "risers") {
      final count = preview != null ? live.count : (initial + Math.round(factor * delta / 100.0));
      return 'Risers $count · ${metrics.summary}';
    }
    final name = if (field == "landingDepth") "Landing" else if (field == "width") "Width" else "Run";
    return '$name ${Math.round(initial + factor * delta)} mm · ${metrics.summary}';
  }
}
