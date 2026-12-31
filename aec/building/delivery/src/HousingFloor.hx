package materia.building.delivery;

import materia.arch.Plan;
import materia.framing.RoomCourse;
import materia.framing.WallBoardLayout;
import materia.framing.WallBoardLayout.WallBoardBlank;

/** Net room outlines and skirting runs before ordering allowance. */
class HousingFloor {
  public static function csv(plan:Plan):String {
    final rows = ["part,layer,thickness_mm,area_m2,length_mm,outline_mm"];
    for (item in RoomCourse.resolve(plan.building)) {
      final layer = item.course.layer.id;
      if (layer != "aa6" && layer != "aa8") continue;
      final outline = [for (v in item.part.path) v.x + " " + v.y].join(";");
      rows.push('${item.id()},$layer,${item.thickness()},${item.area()/1e6},${item.length()},"$outline"');
    }
    return rows.join("\n") + "\n";
  }

  /** Estimate stock for one rectangular insulation product. Each part keeps its
      room coordinates while offcuts can be shared across identical courses. */
  public static function cuts(plan:Plan):Result<String, String> {
    final parts = RoomCourse.resolve(plan.building).filter(i -> i.course.layer.id == "aa3");
    if (parts.length == 0) return Err("Missing floor insulation aa3");
    final rows =
      ["axis,batch,group_id,sheet,part,room_x_mm,room_y_mm,sheet_x_mm,sheet_y_mm,width_mm,height_mm,thickness_mm"];
    for (axis in ["X", "Y"]) {
      final all:Array<WallBoardBlank> = [];
      function emit(blanks:Array<WallBoardBlank>, batch:String, group:String):Result<Bool, String> {
        final layout = try WallBoardLayout.mixed(blanks, 1200, 600, 600, 3);
        for (c in layout.cuts) {
          final p = c.blank;
          rows.push('$axis,$batch,$group,${c.sheet+1},${p.mark},${c.x},${c.y},${p.width},${p.height},${parts[0].thickness()}');
        }
        return Ok(true);
      }
      for (item in parts) {
        final path = item.part.path;
        if (path.length != 4 || item.thickness() != parts[0].thickness()
          || item.course.layer.material != parts[0].course.layer.material) {
          return Err("Expected rectangular rooms with one floor insulation specification");
        }
        var x0 = 1.0 * path[0].x;
        var y0 = 1.0 * path[0].y;
        var x1 = x0;
        var y1 = y0;
        for (v in path) {
          x0 = Math.min(x0, v.x);
          y0 = Math.min(y0, v.y);
          x1 = Math.max(x1, v.x);
          y1 = Math.max(y1, v.y);
        }
        if (Math.abs((x1 - x0) * (y1 - y0) - item.area()) > 1e-4) return Err("Non-rectangular floor " + item.id());
        final blanks:Array<WallBoardBlank> = [];
        final dx = axis == "X" ? 1200 : 600;
        final dy = axis == "X" ? 600 : 1200;
        for (i in 0...Math.ceil((x1 - x0) / dx)) {
          for (j in 0...Math.ceil((y1 - y0) / dy)) {
            final x = x0 + i * dx;
            final y = y0 + j * dy;
            final w = Math.min(x1 - x, dx);
            final h = Math.min(y1 - y, dy);
            final p = WallBoardBlank('${item.id()},$x,$y', axis == "X" ? w : h, axis == "X" ? h : w, w * h);
            blanks.push(p);
            all.push(p);
          }
        }
        _ = try emit(blanks, "separate", item.id());
      }
      _ = try emit(all, "pooled", "all");
    }
    return Ok(rows.join("\n") + "\n");
  }
}
