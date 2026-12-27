package bimkit.ui;

import archkit.Plan;
import bimkit.core.Stair;
import bimkit.ui.FloorPlanEdit.PlanFrame;
import haxeon.ui.Rect;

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
    final size = initial + factor * delta;
    if (field == "layout" && size >= 0) return Ok(base);
    if (field != "layout" && (size <= 0 || size > 2147483647.0)) return Err("Choose a positive dimension");
    final s = stair.spec;
    final block = base.binding.document.byId(s.id);
    if (block == null) return Err("Missing stair");
    final target = block.field(field);
    if (target == null && field == "landingDepth") {
      final at = block.fields[block.fields.length - 1].end;
      final bytes = std.bytes.Bytes.ofString(base.binding.document.source);
      return Plan.load(bytes.getString(0, at) + ' landingDepth = ${Math.round(size)}mm' + bytes.getString(at,
        bytes.length - at), base.framing);
    }
    if (target == null) return Err("Missing stair field");
    switch target.expression {
      case Decimal(_, _), Text(_):
      default: return Err("Edit the stair formula in Source");
    }
    if (field == "layout") {
      final first = s.layout.indexAfter(s.layout.startIndex());
      final second = s.layout.indexAfter(first);
      final value = s.layout.slice(s.layout.startIndex(), second) + (s.layout.endsWith("left") ? "right" : "left");
      return base.edited(try base.binding.edit([{field: target, value: Text(value)}]));
    }
    return base.setLength(s.id, field, Math.round(size));
  }

  public function caption(delta:Float):String {
    if (field == "layout") return "Drag across the centre to reverse the turn";
    final name = if (field == "landingDepth") "Landing" else if (field == "width") "Width" else "Run";
    return name + " " + (initial + factor * delta) + " mm";
  }
}
